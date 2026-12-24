import { useEffect, useState, type ReactNode } from 'react';
import { step } from './AdminLog';
import { adminLog, localTime, type LogRow, type Mode, type State } from './api';

/**
 * Three ways to lay out the same ATS, picked by each tech in Settings (kept on this computer, for whoever is signed in):
 * Lists, today's screen with the list in the middle; Desk, the scan and what it waits for in the middle; Jobs, a home
 * screen of jobs, each opening on its own.
 */
export type Layout = 'lists' | 'desk' | 'jobs';
export const layouts: { id: Layout; name: string; about: string; good: string }[] = [
  { id: 'lists', name: 'Lists', about: 'The device list fills the screen, with Check out, Check in and Manage across the top.', good: 'Good when you work from the list: filtering, sorting, and checking many devices at once.' },
  { id: 'desk', name: 'Desk', about: 'The scan fills the screen: what just happened, what ATS waits for next, the last few steps, and what is waiting on the desk.', good: 'Good at a busy desk with a scanner: you always see what the next scan is for.' },
  { id: 'jobs', name: 'Jobs', about: 'A home screen of jobs (hand out, check in, repairs, collection day, audit...). Each opens on a screen of its own, and Jobs goes back.', good: 'Good for jobs done now and then: nothing on screen but the job.' },
];

const key = (who: string) => `ats.layout.${who || 'this computer'}`;
/** Each tech's own, on this computer. */
export function useLayout(who: string): [Layout, (l: Layout) => void] {
  const read = () => (layouts.some((l) => l.id === localStorage.getItem(key(who))) ? (localStorage.getItem(key(who)) as Layout) : 'lists');
  const [layout, set] = useState<Layout>(read);
  useEffect(() => set(read()), [who]);   // eslint-disable-line react-hooks/exhaustive-deps
  return [layout, (l) => { localStorage.setItem(key(who), l); set(l); }];
}

const tilesKey = (who: string, list: string) => `ats.tiles.${who || 'this computer'}.${list}`;
/** In Jobs, whether a job's list is tiles (the default) or rows: each tech's own, per list, on this computer. */
export function useTiles(who: string, list: string): { on: boolean; set: (on: boolean) => void } {
  const [, redraw] = useState(0);
  return { on: localStorage.getItem(tilesKey(who, list)) !== 'rows', set: (on) => { localStorage.setItem(tilesKey(who, list), on ? 'tiles' : 'rows'); redraw((n) => n + 1); } };
}

export function LayoutSettings({ layout, set }: { layout: Layout; set: (l: Layout) => void }) {
  return (
    <section className="layouts" aria-label="Screen layout">
      <h2>Screen layout</h2>
      <p>The same ATS, laid out three ways. Pick the one that suits how you work. It is yours: it changes for whoever signs in, on this computer.</p>
      <div className="cards">
        {layouts.map((l) => (
          <label key={l.id} className={layout === l.id ? 'on' : ''}>
            <input type="radio" name="layout" checked={layout === l.id} onChange={() => set(l.id)} />
            <b>{l.name}</b><span>{l.about}</span><small>{l.good}</small>
          </label>
        ))}
      </div>
    </section>
  );
}

// ------------------------------------------------------------ Desk

/** What the desk waits for, in steps, from what it is holding. */
function steps(state: State): { text: string; at: 'done' | 'now' | 'later' }[] {
  const h = state.hold, asking = !!state.ask;
  if (state.mode === 'CheckIn') {
    return h?.kind === 'device' ? [{ text: `Device: ${h.name}`, at: 'done' }, { text: asking ? 'Answer the question' : 'Scan it again, or the next device', at: 'now' }, { text: 'Checked in', at: 'later' }]
      : [{ text: 'Scan a device to check it in', at: asking ? 'done' : 'now' }, { text: asking ? 'Answer the question' : 'Why it came back, if asked', at: asking ? 'now' : 'later' }, { text: 'Checked in', at: 'later' }];
  }
  if (state.mode === 'Auto' && h?.kind === 'device') {
    return returning(state) ? [{ text: `Device: ${h.name}`, at: 'done' }, { text: 'Who is returning it', at: 'now' }, { text: 'Checked in', at: 'later' }]
      : [{ text: `Device: ${h.name}`, at: 'done' }, { text: 'A student card hands it out', at: 'now' }, { text: 'Handed out', at: 'later' }];
  }
  if (state.mode === 'Auto' && !h) return [{ text: 'A card or a device', at: 'now' }, { text: 'ATS works out the job', at: 'later' }, { text: 'Done', at: 'later' }];
  if (h?.kind === 'person') return [{ text: `Student: ${h.name}`, at: 'done' }, { text: `Device for ${h.name.split(' ')[0]}`, at: 'now' }, { text: 'Handed out', at: 'later' }];
  if (h?.kind === 'device' || h?.kind === 'loaner') return [{ text: `Device: ${h.name}`, at: 'done' }, { text: 'Student card or name', at: 'now' }, { text: 'Handed out', at: 'later' }];
  return [{ text: 'Student card, or a device', at: 'now' }, { text: 'Then the other one', at: 'later' }, { text: 'Handed out', at: 'later' }];
}

const returning = (state: State) => state.banner.main.startsWith('RETURNING');

function nextScan(state: State): string {
  const h = state.hold;
  if (state.lock) return 'Stop: answer the warning first';
  if (state.ask) return 'Answer the question on screen';
  if (state.mode === 'CheckIn') return 'Scan a device to check it in';
  if (state.mode === 'Auto' && h?.kind === 'device') return returning(state) ? `Scan the card of whoever is returning ${h.name}` : `Scan a student's card to hand out ${h.name}, or scan something else`;
  if (h?.kind === 'person') return `Now scan a device for ${h.name.split(' ')[0]}`;
  if (h?.kind === 'device' || h?.kind === 'loaner') return `Now scan the student's card for ${h.name}`;
  return 'Scan a student card or a device';
}

/** The middle of the Desk layout: the last scan, what comes next, and what is waiting. The banner goes in it. */
export function DeskView({ state, stamp, banner, setMode, manage, undo }: { state: State; stamp: number; banner: ReactNode; setMode: (m: Mode) => void; manage: (tab: 'Loaners' | 'Repairs' | 'Admin log' | 'Front office') => void; undo: (id: string) => void }) {
  const [done, setDone] = useState<LogRow[]>([]);
  // Only the last few: the screen asks for six, not the whole log.
  useEffect(() => { let on = true; void adminLog('', undefined, 6).then((r) => on && setDone(r)).catch(() => {}); return () => { on = false; }; }, [stamp]);
  const clashes = state.shares.reduce((n, s) => n + s.clashes, 0);
  return (
    <div className="deskview">
      <div className="desknow">
        <div className="what" role="group" aria-label="What scans do">
          <button aria-pressed={state.mode === 'Auto'} onClick={() => setMode('Auto')} title="ATS works out the job from each scan">Desk <kbd>Esc</kbd></button>
          <button aria-pressed={state.mode === 'HandOut'} onClick={() => setMode('HandOut')} title="Every scan is a hand-out: for bulk runs">Hand out only <kbd>F2</kbd></button>
          <button aria-pressed={state.mode === 'CheckIn'} onClick={() => setMode('CheckIn')} title="Every scan is a check-in: for bulk runs (Bulk return is in Options)">Check in only <kbd>F3</kbd></button>
        </div>
        <p className="next" role="status">{nextScan(state)}</p>
        <ol className="strip" aria-label="Steps">{steps(state).map((s, i) => <li key={i} className={s.at === 'now' ? 'here' : s.at}><span>{s.at === 'done' ? '✓' : i + 1}</span>{s.text}</li>)}</ol>
        {banner}
      </div>
      <aside className="side">
        <h3>Just done</h3>
        <ul className="feed">
          {done.map((r, i) => <li key={r.seq} className={r.undone ? 'undone' : ''}><time>{localTime(r.at).slice(-8).trim()}</time><span>{r.asset && <b className="tag">{r.asset}</b>} {r.note || step(r.action)}{r.person && `, ${r.person}`}</span>{i < 5 && r.canUndo && <button className="u" disabled={!!state.lock || !!state.ask} title="Undo this step. Refused if something since changed the same device or person." onClick={() => undo(r.id)}>Undo</button>}</li>)}
          {done.length === 0 && <li>Nothing yet today.</li>}
        </ul>
        <h3>Waiting on the desk</h3>
        {state.late > 0 && <button className="card late" onClick={() => manage('Loaners')}><b>{state.late} overdue {state.late === 1 ? 'loaner' : 'loaners'}</b><span>Open the Loaners list</span></button>}
        {state.repairs > 0 && <button className="card" onClick={() => manage('Repairs')}><b>{state.repairs} in repair</b><span>Open the Repairs list</span></button>}
        {clashes > 0 && <button className="card late" onClick={() => manage('Front office')}><b>{clashes} to decide</b><span>The front office and IT both changed a device</span></button>}
        {state.late + state.repairs + clashes === 0 && <p className="none">Nothing waiting.</p>}
        <h3>Keys</h3>
        <div className="keys"><span><kbd>F2</kbd> hand out only (bulk)</span><span><kbd>F3</kbd> check in only (bulk)</span><span><kbd>F4</kbd> lists and the rest</span><span><kbd>Esc</kbd> cancel, then back to Desk</span><span><kbd>Ctrl+Z</kbd> undo the last; Undo on a step above undoes that one</span></div>
      </aside>
    </div>
  );
}

// ------------------------------------------------------------ Jobs

export interface Job { id: string; name: string; mode: Mode; tab: string; about: (s: State) => ReactNode; colour: string; key?: string }
export const jobs: Job[] = [
  { id: 'out', name: 'Hand out', mode: 'HandOut', tab: 'Devices', colour: 'var(--cobalt)', key: 'F2', about: () => 'Scan a student card and a device' },
  { id: 'in', name: 'Check in', mode: 'CheckIn', tab: 'Devices', colour: 'var(--violet)', key: 'F3', about: () => 'Returns, swaps and leavers' },
  { id: 'repairs', name: 'Repairs', mode: 'Look', tab: 'Repairs', colour: 'var(--red)', about: (s) => s.repairs ? <><b>{s.repairs}</b> in repair</> : 'Nothing in repair' },
  { id: 'loaners', name: 'Loaners', mode: 'Look', tab: 'Loaners', colour: 'var(--amber)', about: (s) => s.late ? <><b>{s.late}</b> overdue</> : 'None overdue' },
  { id: 'collect', name: 'Collection day', mode: 'Collect', tab: 'Collections', colour: '#9a3d6b', about: (s) => s.collection ? 'One is under way: carry on' : 'Collect from grades or homerooms' },
  { id: 'audit', name: 'Audit a room or cart', mode: 'Audit', tab: 'Audits', colour: '#4a5563', about: (s) => s.audit ? 'One is under way: carry on' : 'Scan what is there, see what is missing' },
  { id: 'tag', name: 'New devices', mode: 'Tag', tab: 'Devices', colour: 'var(--green)', about: (s) => s.nextId ? <>Next ID <b>{s.nextId}</b></> : 'Tag, label and add to the list' },
  { id: 'carts', name: 'Carts', mode: 'Look', tab: 'Carts', colour: 'var(--teal)', about: () => 'Fill, count and label carts' },
  { id: 'people', name: 'People', mode: 'Look', tab: 'People', colour: '#3d4f66', about: () => 'Who has what, who needs a device' },
  { id: 'recycle', name: 'Recycle', mode: 'Recycle', tab: 'Recycling', colour: '#566a1e', about: () => 'Scan a pile to decommission' },
  { id: 'batch', name: 'Batch', mode: 'Batch', tab: 'Batch', colour: '#3d4f66', about: () => 'One change for a whole list' },
];
export const jobLinks = ['Reports', 'Records', 'Admin log', 'Settings'];

export function JobsHome({ state, start, link }: { state: State; start: (j: Job) => void; link: (tab: string) => void }) {
  return (
    <div className="jobshome">
      <div className="tiles">
        {jobs.map((j) => (
          <button key={j.id} className="tile" style={{ ['--t' as string]: j.colour }} onClick={() => start(j)}>
            <b>{j.name}</b><span>{j.about(state)}</span>{j.key && <kbd>{j.key}</kbd>}
          </button>
        ))}
      </div>
      <p className="links">Scan anything above to look it up. Also: {jobLinks.map((t, i) => <span key={t}>{i > 0 && ' · '}<button className="link" onClick={() => link(t)}>{t}</button></span>)}</p>
    </div>
  );
}
