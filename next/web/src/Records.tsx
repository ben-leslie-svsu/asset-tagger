import { useEffect, useRef, useState } from 'react';
import { backups, localTime, sends, planList, problem, readList, type ListFile, type ListPlan } from './api';
import type { Send } from './App';
import { useLatest } from './Lists';

const kinds = [
  { kind: 'students', text: 'Students', about: 'An export from the student system. It has to be the whole list: a student who is not in it comes off the list.' },
  { kind: 'staff', text: 'Staff', about: 'Staff by email address, so devices can be handed out to them too.' },
  { kind: 'assets', text: 'Asset IDs', about: 'The numbers new devices get, from a file.' },
  { kind: 'devices', text: 'Existing devices', about: 'Devices that have their labels already: an older list, or an export from Google Admin, Jamf or another system. Rows that are here already are left as they are, so the same file can be brought in again.' },
  { kind: 'sequence', text: 'Make asset IDs', about: 'A run of numbers, for example LSV-00100 to LSV-00599.' },
] as const;
const replaces: Record<string, string> = { staff: 'Take staff who are not in the file off the list', assets: 'Take unused asset IDs that are not in the file off the list', sequence: 'Take the unused asset IDs there are now off the list' };

/** Lists to bring in, and the backups. */
export function Records({ stamp, problem, types, send }: { stamp: number; problem: string; types: string[]; send: Send }) {
  const [kind, setKind] = useState<(typeof kinds)[number]['kind']>('students');
  const [round, setRound] = useState(0);
  const copies = useLatest(backups, [stamp]);
  const about = kinds.find((k) => k.kind === kind)!;
  return (
    <div className="records">
      <section>
        <h2>Bring in a list</h2>
        <div className="chips">{kinds.map((k) => <button key={k.kind} aria-pressed={k.kind === kind} onClick={() => setKind(k.kind)}>{k.text}</button>)}</div>
        <p>{about.about}</p>
        {kind === 'devices' && <div className="pick"><button onClick={() => void send('do', { key: 'i0', action: 'add' })}>Add one device...</button><button onClick={() => void send('do', { key: 'i0', action: 'several' })}>Add several by scanning...</button><button onClick={() => void send('do', { key: 'i0', action: 'undo' })}>Undo the last import...</button></div>}
        <Import key={`${kind}${round}`} kind={kind} types={types} send={send} done={() => setRound((n) => n + 1)} />
      </section>
      <section>
        <h2>Backups</h2>
        <p>All the records are copied when ATS starts and stops, every few minutes when something has changed, and before a list is brought in.</p>
        {problem && <p className="refused" role="alert">The last backup could not be made: {problem}</p>}
        <div><button onClick={() => void send('backup')}>Back up now</button></div>
        {copies && copies.length === 0 && <p>There are none yet.</p>}
        <ul>{(copies ?? []).map((b) => <li key={b.name}><span>{b.at}</span><small>{b.mb} MB</small><button onClick={() => void send('restore', { name: b.name })}>Put back...</button></li>)}</ul>
      </section>
      <Outward to="Google" stamp={stamp} />
      <Outward to="SolarWinds" stamp={stamp} />
      <Outward to="Jamf" stamp={stamp} />
    </div>
  );
}

const states: Record<string, string> = { waiting: 'Waiting', locked: 'Would send (locked)', sent: 'Sent', matched: 'Already matched', skipped: 'Not sent' };
const about = {
  Google: "Each hand-out sets the Chromebook's asset ID and user (the student ID) in Google; each check-in clears the user.",
  Jamf: "Each hand-out, check-in and cart move of an iPad or Mac sets, in Jamf, its username (the student ID, or cleared), the school's building (on a check-in only with that setting on), the cart slot as the room, and the asset tag and PO number when Jamf has none.",
  SolarWinds: "Each time a device is tagged, handed out or checked in, its asset in SolarWinds gets the status (Operational, Spare...), its school as the site, and today as the Service Date. Never anything about a student.",
};

/** What an outside system is told about each device: while sending is locked, what it would have been. */
function Outward({ to, stamp }: { to: 'Google' | 'SolarWinds' | 'Jamf'; stamp: number }) {
  const [tick, setTick] = useState(0);
  useEffect(() => { const t = setInterval(() => setTick((n) => n + 1), 10000); return () => clearInterval(t); }, []);
  const all = useLatest(() => sends(to), [stamp, tick, to]);
  if (!all) return null;
  return (
    <section aria-label={`Updates to ${to}`}>
      <h2>Updates to {to}</h2>
      <p>
        {about[to]} Only what differs is sent.{' '}
        {all.unlocked ? 'Sending is on.' : `Sending is locked in this version: nothing is sent, and this list shows what would have been. The current ATS still updates ${to}.`}
        {!all.linked && ` This computer isn't signed in to ${to} (the station's sign-in), so nothing is looked up yet.`}
      </p>
      {all.rows.length === 0 ? <p>Nothing yet.</p> : (
        <table className="sends">
          <thead><tr><th>When</th><th>Asset ID</th><th>Serial</th><th>For</th><th>What</th><th>State</th></tr></thead>
          <tbody>{all.rows.map((g) => (
            <tr key={g.id}>
              <td>{localTime(g.at)}</td><td>{g.asset}</td><td>{g.serial}</td><td>{g.kind === 'HandOut' ? 'Hand-out' : g.kind === 'CheckIn' ? 'Check-in' : g.kind === 'Cart' ? 'Cart move' : g.kind}</td>
              <td>{g.plan.split('\n').filter(Boolean).map((l) => <div key={l}>{l}</div>)}</td>
              <td>{states[g.state] ?? g.state}{g.note && <small> {g.note}</small>}</td>
            </tr>))}
          </tbody>
        </table>)}
    </section>
  );
}

function Import({ kind, types, send, done }: { kind: string; types: string[]; send: Send; done: () => void }) {
  const [file, setFile] = useState<(ListFile & { name: string }) | null>(null);
  const [values, setValues] = useState<Record<string, string>>(kind === 'sequence' ? { prefix: '', start: '1', digits: '5', count: '100' } : {});
  const [replace, setReplace] = useState(false);
  const [plan, setPlan] = useState<ListPlan | null>(null);
  const [busy, setBusy] = useState(false);
  const pick = useRef<HTMLInputElement>(null);
  const ready = kind === 'sequence' || (file && !file.error);
  const set = (name: string, value: string) => setValues((v) => ({ ...v, [name]: value }));

  // What it would do is worked out again after every change.
  useEffect(() => {
    setPlan(null);
    if (!ready) return;
    let current = true;
    const t = setTimeout(() => { planList({ kind, values, replace }).then((p) => { if (current) setPlan(p); }).catch(problem); }, 150);
    return () => { current = false; clearTimeout(t); };
  }, [values, replace, file]);

  const read = async (f: File) => {
    setBusy(true);
    try { const got = await readList(kind, f); setValues(got.guess ?? {}); setFile({ ...got, name: f.name }); } catch { /* the page says that ATS isn't there */ }
    setBusy(false);
  };
  return (
    <div className="import">
      {kind !== 'sequence' && (
        <div className="pick">
          <button className={file ? '' : 'main'} disabled={busy} onClick={() => pick.current!.click()}>{file ? 'Choose another file' : 'Choose a file...'}</button>
          <input ref={pick} type="file" hidden accept=".csv,.txt,.tsv,.xlsx,.xlsm" onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ''; if (f) void read(f); }} />
          <span>{busy ? 'Reading it...' : file ? `${file.name}${file.error ? '' : `, ${file.rows.toLocaleString('en')} rows`}` : 'CSV, text or Excel (.xlsx). It stays on this computer.'}</span>
        </div>
      )}
      {file?.error && <p className="refused" role="alert">{file.error}</p>}
      {ready && file && (
        <>
          <div className="columns">{file.asks.map((a) => (
            <label key={a.name} className="field">{a.text}{a.required ? '' : ' (optional)'}
              <select value={values[a.name] ?? ''} onChange={(e) => set(a.name, e.target.value)}><option value="">Not in the file</option>{file.columns.map((c) => <option key={c}>{c}</option>)}</select>
              <small>{file.sample.map((r) => r[file.columns.indexOf(values[a.name])]).filter(Boolean).join(', ') || ' '}</small>
            </label>
          ))}
          {kind === 'devices' && !values.type && types.length > 1 && <label className="field">They are all<select value={values.each ?? types[0]} onChange={(e) => set('each', e.target.value)}>{types.map((t) => <option key={t}>{t}</option>)}</select><small>When the file has no type</small></label>}</div>
        </>
      )}
      {kind === 'sequence' && <div className="columns">{[['prefix', 'Starts with'], ['start', 'First number'], ['digits', 'Digits'], ['count', 'How many']].map(([n, text]) => <label key={n} className="field">{text}<input value={values[n]} inputMode={n === 'prefix' ? undefined : 'numeric'} maxLength={20} autoComplete="off" spellCheck={false} onChange={(e) => set(n, e.target.value)} /></label>)}</div>}
      {ready && replaces[kind] && <label className="tick"><input type="checkbox" checked={replace} onChange={(e) => setReplace(e.target.checked)} />{replaces[kind]}</label>}
      {plan?.error && <p className="refused" role="alert">{plan.error}</p>}
      {plan && !plan.error && (
        <div className={`plan ${plan.warn ? 'warn' : ''}`}>
          <p><b>{plan.text}</b></p>
          {plan.notes.length > 0 && <ul>{plan.notes.map((n) => <li key={n}>{n}</li>)}</ul>}
          {plan.details.map((d) => <Rows key={d.title} {...d} />)}
          <p>Nothing is changed yet. A backup is made first.</p>
          <button className="main" disabled={!plan.count} onClick={() => void send('list/apply', { kind, values, replace, shown: plan.text }).then(done)}>{kind === 'sequence' ? 'Add these asset IDs' : 'Import this list'}</button>
        </div>
      )}
    </div>
  );
}

/** Rows to look at, all of them, to fix in the sheet. */
function Rows({ title, lines }: { title: string; lines: string[] }) {
  const [copied, setCopied] = useState(false);
  return (
    <details className="rows" open={lines.length <= 6}>
      <summary>{title} ({lines.length.toLocaleString('en')})</summary>
      <ul>{lines.slice(0, 500).map((l) => <li key={l}>{l}</li>)}{lines.length > 500 && <li>And {(lines.length - 500).toLocaleString('en')} more. Copying takes all of them.</li>}</ul>
      <button onClick={() => { void navigator.clipboard.writeText(lines.join('\r\n')).then(() => setCopied(true), () => {}); }}>{copied ? 'Copied' : 'Copy these'}</button>
    </details>
  );
}
