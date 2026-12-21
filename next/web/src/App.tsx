import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { act, open, ping, Unreachable, type Everything, type Mode, type Reply, type Row, type State } from './api';
import { Ask } from './Ask';
import { Banner } from './Banner';
import { DeviceList } from './DeviceList';
import { DevicePanel } from './DevicePanel';
import { ScanBar } from './ScanBar';

const modes: { mode: Mode; text: string; key: string }[] = [
  { mode: 'HandOut', text: 'Hand out', key: 'F2' },
  { mode: 'CheckIn', text: 'Check in', key: 'F3' },
  { mode: 'Tag', text: 'Tag new devices', key: '' },
];

export type Send = (path: string, body?: unknown) => Promise<void>;

export function App() {
  const [all, setAll] = useState<Everything | null>(null);
  const [state, setState] = useState<State | null>(null);
  const [rows, setRows] = useState<Map<string, Row>>(new Map());
  const [away, setAway] = useState<'elsewhere' | 'off' | null>(null);
  const [panel, setPanel] = useState<string | null>(null);
  const scanBox = useRef<HTMLInputElement>(null);
  const queue = useRef<Promise<void>>(Promise.resolve());

  const start = useCallback(async () => {
    try {
      const e = await open();
      setAll(e); setState(e.state); setRows(new Map(e.rows.map((r) => [r.key, r]))); setAway(null);
    } catch (e) { setAway(e instanceof Unreachable ? e.why : 'off'); }
  }, []);
  useEffect(() => { void start(); }, [start]);

  const take = useCallback((r: Reply) => {
    setState(r.state);
    if (r.rows.length || r.gone.length) setRows((old) => {
      const next = new Map(old);
      for (const k of r.gone) next.delete(k);
      for (const row of r.rows) next.set(row.key, row);
      return next;
    });
  }, []);

  // One at a time and in order, so a quick second scan waits for the first.
  const send = useCallback<Send>((path, body) => {
    queue.current = queue.current.then(async () => {
      try { take(await act(path, body)); } catch (e) { setAway(e instanceof Unreachable ? e.why : 'off'); }
    });
    return queue.current;
  }, [take]);

  // Another window may have taken over, or the program may have been closed.
  useEffect(() => {
    if (away === 'elsewhere' || !all) return;
    const t = setInterval(() => { ping().catch((e) => setAway(e instanceof Unreachable ? e.why : 'off')); }, 3000);
    return () => clearInterval(t);
  }, [away, all]);

  const asking = !!state?.ask, blocked = asking || !!away;
  const focusScan = useCallback(() => scanBox.current?.focus({ preventScroll: true }), []);
  useEffect(() => { if (!blocked) focusScan(); }, [blocked, state?.banner.id, focusScan]);

  useEffect(() => {
    if (blocked) return;
    const down = (e: KeyboardEvent) => {
      const at = document.activeElement;
      const writing = at instanceof HTMLInputElement && at.type !== 'checkbox' || at instanceof HTMLSelectElement;
      if (e.key === 'F2' || e.key === 'F3') { e.preventDefault(); void send('mode', { mode: e.key === 'F2' ? 'HandOut' : 'CheckIn' }); focusScan(); return; }
      if (e.key.toLowerCase() === 'z' && (e.ctrlKey || e.metaKey) && !e.shiftKey && (!writing || (at === scanBox.current && !scanBox.current?.value))) { e.preventDefault(); void send('undo'); return; }
      // A scan goes to the scan box wherever the cursor was left, unless somebody is writing in another box.
      if (!writing && (e.key.length === 1 || e.key === 'Enter') && !e.ctrlKey && !e.metaKey && !e.altKey) focusScan();
    };
    window.addEventListener('keydown', down, true);
    return () => window.removeEventListener('keydown', down, true);
  }, [blocked, focusScan, send]);

  const list = useMemo(() => [...rows.values()], [rows]);

  if (!state || !all) return away ? <Away why={away} retry={start} /> : <p className="loading">Opening the records...</p>;
  return (
    <div className={`app mode-${state.mode}`}>
      {state.practice && (
        <div className="practice" role="note">
          <strong>PRACTICE</strong>
          <span>{state.demo ? 'Made-up records. ' : ''}Nothing done here counts, and nothing is sent to Google, Jamf or SolarWinds. Use the current ATS for real devices.</span>
        </div>
      )}
      <header>
        <nav aria-label="Scan mode">
          {modes.map((m) => (
            <button key={m.mode} className={`mode ${m.mode}`} aria-pressed={state.mode === m.mode} disabled={!!state.lock} onClick={() => { void send('mode', { mode: m.mode }); focusScan(); }}>
              {m.text}{m.key && <kbd>{m.key}</kbd>}
            </button>
          ))}
        </nav>
        <button className="undo" disabled={!state.undo || !!state.lock} onClick={() => { void send('undo'); focusScan(); }} title={state.undo ? `Undo: ${state.undo}` : 'Nothing to undo'}>
          Undo last{state.undo && <span>{state.undo}</span>}
        </button>
        <div className="operator">{state.operator}<small>{state.station}</small></div>
      </header>
      <ScanBar state={state} all={all} box={scanBox} send={send} blocked={blocked} />
      <Banner state={state} volume={all.alarmVolume} send={send} />
      <main>
        <DeviceList rows={list} state={state} open={panel} onOpen={(k) => { setPanel(k); focusScan(); }} focusScan={focusScan} />
        {panel && <DevicePanel id={panel} stamp={state.banner.id} locked={!!state.lock} send={send} onClose={() => { setPanel(null); focusScan(); }} />}
      </main>
      {state.ask && !away && <Ask key={state.ask.id} ask={state.ask} gapMs={all.typedGapMs} send={send} />}
      {away && <Away why={away} retry={start} />}
    </div>
  );
}

function Away({ why, retry }: { why: 'elsewhere' | 'off'; retry: () => Promise<void> }) {
  return (
    <div className="veil">
      <div className="dialog" role="alertdialog" aria-labelledby="away">
        <h2 id="away">{why === 'elsewhere' ? 'ATS is open in another window' : 'ATS is not running'}</h2>
        <p>{why === 'elsewhere' ? 'One window works at a time, so scans can\'t be split between two. Scans here do nothing until you switch back.' : 'Start ATS again on this PC, then try again. If you had just scanned something, check it in the list: it may not have been saved.'}</p>
        <div className="answers"><button className="main" onClick={() => void retry()}>{why === 'elsewhere' ? 'Use ATS here' : 'Try again'}</button></div>
      </div>
    </div>
  );
}
