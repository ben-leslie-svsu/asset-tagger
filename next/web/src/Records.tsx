import { useEffect, useRef, useState } from 'react';
import { backups, jamfAct, jamfDevices, jamfRefresh, type JamfAct, type JamfListed, localTime, sends, planList, problem, readList, type ListFile, type ListPlan } from './api';
import type { Send } from './App';
import { useLatest } from './Lists';
import { saveCsv } from './paper';
import { openRowMenu } from './RowMenu';
import { Hint } from './Hint';

const kinds = [
  { kind: 'students', text: 'Students', about: 'An export from the student system. It has to be the whole list: a student who is not in it comes off the list.' },
  { kind: 'staff', text: 'Staff', about: 'Staff by email address, so devices can be handed out to them too.' },
  { kind: 'assets', text: 'Asset IDs', about: 'The numbers new devices get, from a file.' },
  { kind: 'devices', text: 'Existing devices', about: 'Devices that have their labels already: an older list, or an export from Google Admin, Jamf or another system. Rows that are here already are left as they are, so the same file can be brought in again.' },
  { kind: 'sequence', text: 'Make asset IDs', about: 'A run of numbers, for example LSV-00100 to LSV-00599.' },
] as const;
const replaces: Record<string, string> = { staff: 'Take staff who are not in the file off the list', assets: 'Take unused asset IDs that are not in the file off the list', sequence: 'Take the unused asset IDs there are now off the list' };

/** The last menu bar request done here. */
let askedKind = 0;

/** Lists to bring in, and the backups. */
export function Records({ stamp, problem, types, send, want }: { stamp: number; problem: string; types: string[]; send: Send; want?: { kind?: string; n: number } }) {
  type Kind = (typeof kinds)[number]['kind'];
  const [kind, setKind] = useState<Kind>('students');
  // The menu bar asked for one list (File, Import asset IDs...): once.
  useEffect(() => { if (want && want.n > askedKind) { askedKind = want.n; const k = kinds.find((x) => x.kind === want.kind); if (k) setKind(k.kind); } }, [want]);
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
        <h2>Backups<Hint>All the records are copied when ATS starts and stops, every few minutes when something has changed, and before a list is brought in.</Hint></h2>
        {problem && <p className="refused" role="alert">The last backup could not be made: {problem}</p>}
        <div><button onClick={() => void send('backup')}>Back up now</button></div>
        {copies && copies.length === 0 && <p>There are none yet.</p>}
        <ul>{(copies ?? []).map((b) => <li key={b.name}><span>{b.at}</span><small>{b.mb} MB</small><button onClick={() => void send('restore', { name: b.name })}>Put back...</button></li>)}</ul>
      </section>
      <Outward to="Google" stamp={stamp} />
      <Outward to="SolarWinds" stamp={stamp} />
      <Outward to="Jamf" stamp={stamp} />
      <JamfDevices stamp={stamp} send={send} />
    </div>
  );
}

const jamfKeys = ['NotInAts', 'NoTag', 'TagUsed', 'WrongType', 'TagDiffers', 'NotInJamf', 'InAts'];

/** iPads and Macs in Jamf (the current ATS's window): a saved copy, read again from Jamf when asked, matched to ATS by serial. */
function JamfDevices({ stamp, send }: { stamp: number; send: Send }) {
  const [round, setRound] = useState(0);
  const all = useLatest(jamfDevices, [stamp, round]);
  const [busy, setBusy] = useState(false);
  const [said, setSaid] = useState('');
  const [show, setShow] = useState('look');
  const [text, setText] = useState('');
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [doing, setDoing] = useState<JamfAct['what'] | ''>('');
  const [edit, setEdit] = useState({ building: '', room: '', po: '' });
  const [retired, setRetired] = useState(() => localStorage.getItem('ats-jamf-retired') ?? 'Recycled');
  if (!all) return null;
  const refresh = () => { setBusy(true); setSaid(''); jamfRefresh().then((r) => { setSaid(r.error ?? r.text ?? ''); setRound((n) => n + 1); }).catch(problem).finally(() => setBusy(false)); };
  const t = text.trim().toLowerCase();
  const rows = all.rows.filter((r) => (show === '' || (show === 'look' ? r.key !== 'InAts' || r.flags.length > 0 : show === 'flags' ? r.flags.length > 0 : r.key === show))
    && (t === '' || [r.serial, r.name, r.jamfTag, r.asset, r.model, r.po, r.building, r.room].some((v) => v.toLowerCase().includes(t))));
  const count = (k: string) => all.rows.filter((r) => r.key === k).length;
  const csv = () => saveCsv({ title: 'iPads and Macs in Jamf', columns: ['Type', 'Serial', 'Name', 'Jamf asset tag', 'ATS asset ID', 'Status', 'Warnings', 'Model', 'OS', 'Managed', 'Last seen', 'Building', 'Room', 'PO number'],
    rows: rows.map((r) => [r.type, r.serial, r.name, r.jamfTag, r.asset, r.status, r.flags.join(' '), r.model, r.os, r.managed == null ? '' : r.managed ? 'Yes' : 'No', r.lastSeen ? localTime(r.lastSeen) : '', r.building, r.room, r.po]) });
  const shown = rows.slice(0, 500);
  const checked = all.rows.filter((r) => picked.has(r.serial));
  const pick = (serial: string, on: boolean) => setPicked((s) => { const n = new Set(s); if (on) n.add(serial); else n.delete(serial); return n; });
  const acts: { what: JamfAct['what']; text: string; fits: (r: JamfListed) => boolean; about: string }[] = [
    { what: 'add', text: 'Add checked to ATS', fits: (r) => r.key === 'NotInAts', about: 'Adds each one that is "Not in ATS: can be added" to the records, with the asset tag Jamf has and type iPad or Mac. Nobody has them yet.' },
    { what: 'type', text: 'Set type from Jamf', fits: (r) => r.key === 'WrongType', about: 'Records each one that is "In ATS as another type" as iPad or Mac, as Jamf has it.' },
    { what: 'edit', text: 'Edit checked...', fits: (r) => r.device != null && r.key !== 'NotInJamf', about: 'Sets the building, room or PO number in Jamf for the checked ones that are in ATS. A box left empty is left as it is.' },
    { what: 'tags', text: 'Fix asset tags...', fits: (r) => r.device != null && r.key !== 'NotInJamf' && r.jamfTag.toLowerCase() !== r.asset.toLowerCase(), about: "Sends ATS's asset ID to Jamf as the asset tag, for the checked ones where Jamf has another tag or none. ATS's ID is the label on the device." },
    { what: 'retire', text: 'Mark retired...', fits: (r) => r.device != null && r.key !== 'NotInJamf', about: 'In Jamf: moves each to the building for retired devices and clears its room and username. In ATS: marks it decommissioned (its records are kept). Nothing is wiped or deleted.' },
  ];
  const act = acts.find((a) => a.what === doing);
  const go = () => {
    if (!act) return;
    const serials = checked.filter(act.fits).map((r) => r.serial);
    const b: JamfAct = { what: act.what, serials };
    if (act.what === 'edit') { b.building = edit.building.trim() || null; b.room = edit.room.trim() || null; b.po = edit.po.trim() || null; }
    if (act.what === 'retire') { b.building = retired.trim(); localStorage.setItem('ats-jamf-retired', retired.trim()); }
    setBusy(true); setSaid('');
    jamfAct(b).then((r) => { setSaid(r.error ?? r.text ?? ''); if (!r.error) { setDoing(''); setPicked(new Set()); } setRound((n) => n + 1); }).catch(problem).finally(() => setBusy(false));
  };
  return (
    <section aria-label="iPads and Macs in Jamf">
      <h2>iPads and Macs in Jamf<Hint>A copy of what Jamf has, matched to ATS by serial. It is read from Jamf only when you ask (read-only), and keeps no user names or emails.</Hint></h2>
      <p>
        {all.at ? `Read ${localTime(all.at)}.` : 'Not read yet.'}{!all.linked && ' Not signed in to Jamf here (Settings, Connections).'}</p>
      <div className="pick">
        <button disabled={busy || !all.linked} onClick={refresh}>{busy ? 'Reading Jamf...' : 'Refresh from Jamf'}</button>
        {all.rows.length > 0 && <button onClick={csv}>Save as CSV</button>}
      </div>
      {said && <p role="status">{said}</p>}
      {all.at && (
        <>
          <p>
            <select aria-label="Show" value={show} onChange={(e) => setShow(e.target.value)}>
              <option value="look">Needs a look ({all.rows.filter((r) => r.key !== 'InAts' || r.flags.length > 0).length})</option>
              <option value="flags">With warnings ({all.rows.filter((r) => r.flags.length > 0).length})</option>
              {jamfKeys.map((k) => <option key={k} value={k}>{all.rows.find((r) => r.key === k)?.status ?? k} ({count(k)})</option>)}
              <option value="">All ({all.rows.length})</option>
            </select>{' '}
            <input aria-label="Find" placeholder="Serial, name, asset tag, model, PO, building..." value={text} onChange={(e) => setText(e.target.value)} />
          </p>
          <div className="pick" aria-label="Checked">
            <button onClick={() => setPicked(new Set([...picked, ...shown.map((r) => r.serial)]))}>Check all shown</button>
            <button disabled={picked.size === 0} onClick={() => { setPicked(new Set()); setDoing(''); }}>Clear checks</button>
            {acts.map((a) => <button key={a.what} disabled={busy || checked.filter(a.fits).length === 0 || ((a.what === 'edit' || a.what === 'tags' || a.what === 'retire') && !all.linked)} onClick={() => setDoing(a.what)}>{a.text}</button>)}
            <small>{picked.size} checked</small>
          </div>
          {act && (
            <div className="jamf-act" role="group" aria-label={act.text.replace('...', '')}>
              <p><b>{act.text.replace('...', '')}</b>: {act.about} {checked.filter(act.fits).length} of the {checked.length} checked {checked.filter(act.fits).length === 1 ? 'fits' : 'fit'}.</p>
              {act.what === 'edit' && <p>
                <input aria-label="Building" placeholder="Building" value={edit.building} onChange={(e) => setEdit({ ...edit, building: e.target.value })} />{' '}
                <input aria-label="Room" placeholder="Room" value={edit.room} onChange={(e) => setEdit({ ...edit, room: e.target.value })} />{' '}
                <input aria-label="PO number" placeholder="PO number" value={edit.po} onChange={(e) => setEdit({ ...edit, po: e.target.value })} /></p>}
              {act.what === 'retire' && <p><label>Jamf building for retired devices <input aria-label="Retired building" value={retired} onChange={(e) => setRetired(e.target.value)} /></label></p>}
              {(act.what === 'edit' || act.what === 'tags' || act.what === 'retire') && <p><small>Changes to Jamf go through the station's write lock: while it is locked, nothing is sent and the Jamf list shows what would have been.</small></p>}
              <div className="pick"><button className="main" disabled={busy || (act.what === 'edit' && !edit.building.trim() && !edit.room.trim() && !edit.po.trim()) || (act.what === 'retire' && !retired.trim())} onClick={go}>{busy ? 'Working...' : act.text.replace('...', '')}</button><button onClick={() => setDoing('')}>Cancel</button></div>
            </div>)}
          {rows.length === 0 ? <p>None.</p> : (
            <table className="sends">
              <thead><tr><th aria-label="Checked"></th><th>Type</th><th>Serial</th><th>Name</th><th>Jamf tag</th><th>ATS</th><th>Status</th><th>Building / room</th><th>Last seen</th></tr></thead>
              <tbody>{shown.map((r) => (
                <tr key={`${r.serial}${r.key}`} onContextMenu={(e) => { if (r.device == null) return; e.preventDefault(); openRowMenu(`d${r.device}`, e.clientX, e.clientY); }}>
                  <td><input type="checkbox" aria-label={`Check ${r.serial}`} checked={picked.has(r.serial)} onChange={(e) => pick(r.serial, e.target.checked)} /></td>
                  <td>{r.type}</td><td>{r.serial}</td><td>{r.name}</td><td>{r.jamfTag}</td>
                  <td>{r.device ? <button className="link" onClick={() => void send('do', { key: `d${r.device}`, action: 'open' })}>{r.asset}</button> : r.asset}{r.key === 'WrongType' && <small> ({r.atsType})</small>}</td>
                  <td>{r.status}{r.flags.map((f) => <div key={f} className="flagged"><small>{f}</small></div>)}</td>
                  <td>{[r.building, r.room].filter(Boolean).join(' / ')}</td><td>{r.lastSeen ? localTime(r.lastSeen) : ''}</td>
                </tr>))}
              </tbody>
            </table>)}
          {rows.length > shown.length && <p><small>The first {shown.length} of {rows.length} are shown: narrow it down, or save them all as CSV.</small></p>}
        </>)}
    </section>
  );
}

const states: Record<string, string> = { waiting: 'Waiting', locked: 'Would send (locked)', sent: 'Sent', unconfirmed: 'Sent, not seen in Jamf', matched: 'Already matched', skipped: 'Not sent' };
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
      <h2>Updates to {to}<Hint>{about[to]} Only what differs is sent.{!all.unlocked && ` In a practice copy nothing is sent: this list shows what would have been.`}</Hint></h2>
      <p>
        {all.unlocked ? 'Sending is on.' : 'Locked (practice): shows what would be sent.'}
        {!all.linked && ` Not signed in to ${to} here (Settings, Connections).`}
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
          <button className="main" disabled={!plan.count} onClick={() => void send('list/apply', { kind, values, replace, shown: plan.text }).then((read) => { if (read) done(); })}>{kind === 'sequence' ? 'Add these asset IDs' : 'Import this list'}</button>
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
