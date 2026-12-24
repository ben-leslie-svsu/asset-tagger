import { useEffect, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Ticket } from './Ticket';
import { detail, jamfGroup, jamfSetup, localTime, outside, outsideLinked, person, problem, type Action, type Detail, type JamfSetup, type OutsideAnswer, type PersonDetail, type Repair, type Row } from './api';
import type { Send } from './App';
import { dot } from './DeviceList';
import { Hint } from './Hint';

interface Props { id: string; stamp: number; locked: boolean; send: Send; onOpen: (key: string) => void; onClose: () => void }

function useDetail<T>(id: string, stamp: number, read: (id: string) => Promise<T>): T | null {
  const [now, setNow] = useState<{ id: string; is: T } | null>(null);
  useEffect(() => {
    let current = true;
    read(id.slice(1)).then((is) => { if (current) setNow({ id, is }); }).catch(problem);
    return () => { current = false; };
  }, [id, stamp]);
  return now?.id === id ? now.is : null;
}

/** A window over the list, in the middle. The list around it can still be clicked, and a scan goes on as usual. */
function Frame({ title, sub, mono, wide, quick, onClose, children }: { title: string; sub: string; mono?: boolean; wide?: boolean; quick?: ReactNode; onClose: () => void; children: ReactNode }) {
  return (
    <div className="popout">
      <aside className={`panel${wide ? ' wide' : ''}`} aria-label={`${title} ${sub}`}>
        <div className="head"><div><h2 className={mono ? 'tag' : ''}>{title}</h2><p className="tag">{sub}</p></div><button onClick={onClose} aria-label="Close this panel" title="Close (Esc)">Close</button></div>
        {children}
        {quick && <div className="quick">{quick}</div>}
      </aside>
    </div>
  );
}

/** How many windows of a device's own are open: Esc closes the window, and not the device under it (App). */
let windows = 0;
export const windowOpen = () => windows > 0;
/** Sent on the page when a window opens or closes (the scan bar rests while one is open). */
export const windowsChanged = 'ats-windows';
/** Something else over the lists that the scan bar rests for, like the right-click menu. */
export const windowUp = (up: boolean) => { windows += up ? 1 : -1; window.dispatchEvent(new Event(windowsChanged)); };

/** A list of a device's in a window of its own, over everything: its history, or who signed in to it. */
export function Window({ title, onClose, children, foot, wide }: { title: string; onClose: () => void; children: ReactNode; foot?: ReactNode; wide?: boolean }) {
  const close = useRef<HTMLButtonElement>(null);
  const shut = useRef(onClose); shut.current = onClose;
  useEffect(() => {
    windows++; window.dispatchEvent(new Event(windowsChanged)); close.current?.focus();
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape' && !document.querySelector('[aria-modal="true"]')) { e.preventDefault(); shut.current(); } };   // a question over the window answers Esc itself
    window.addEventListener('keydown', esc, true);
    return () => { windows--; window.dispatchEvent(new Event(windowsChanged)); window.removeEventListener('keydown', esc, true); };
  }, []);
  return createPortal(
    <div className="veil window" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div className={`dialog list-window${wide ? ' wide' : ''}`} role="dialog" aria-label={title}>
        <div className="head"><h2>{title}</h2><button ref={close} onClick={onClose} title="Close (Esc)">Close</button></div>
        <div className="body">{children}</div>
        {foot && <div className="window-foot">{foot}</div>}
      </div>
    </div>,
    document.body,
  );
}

/** Whether ATS was started with the station's sign-ins. */
function useLinked() {
  const [linked, setLinked] = useState(false);
  useEffect(() => { let on = true; void outsideLinked().then((l) => on && setLinked(l)); return () => { on = false; }; }, []);
  return linked;
}

function Actions({ of, actions, locked, send }: { of: string; actions: Action[]; locked: boolean; send: Send }) {
  const [more, setMore] = useState(false);
  useEffect(() => setMore(false), [of]);
  const button = (a: Action) => <button key={a.name} className={a.main ? 'main' : a.danger ? 'risky' : ''} disabled={locked} onClick={() => { void (a.name === 'print' ? send('label', { id: Number(of.replace(/^d/, '')) }) : send('do', { key: of, action: a.name })); document.getElementById('scan')?.focus(); }}>{a.text}</button>;
  const first = actions.filter((a) => !a.more && !a.danger), rest = actions.filter((a) => a.more && !a.danger), danger = actions.filter((a) => a.danger);
  return (
    <div className="buttons">
      {first.map(button)}
      {more && rest.map(button)}
      {rest.length > 0 && <button aria-expanded={more} onClick={() => setMore(!more)}>{more ? 'Less' : 'More'}</button>}
      {danger.length > 0 && <div className="danger" role="group" aria-label="Danger area"><h4>Danger area <Hint>Hard to take back. Check the device first.</Hint></h4>{danger.map(button)}</div>}
    </div>
  );
}

const About = ({ r }: { r: Repair }) => <><b>{r.problem}</b>{r.ticket && <>, ticket <Ticket number={r.ticket} /></>}{r.warranty && ', warranty'}</>;

/** One device: what it is now, what can be done with it, and everything that happened to it. */
export function DevicePanel({ id, stamp, locked, send, onOpen, onClose }: Props) {
  const d = useDetail<Detail>(id, stamp, detail);
  const linked = useLinked();
  const [history, setHistory] = useState(false);
  if (!d) return <div className="popout"><aside className="panel" /></div>;
  return (
    <Frame title={d.row.asset || 'No asset tag'} sub={d.row.serial} mono wide={linked} onClose={onClose} quick={<Actions of={id} actions={d.actions} locked={locked} send={send} />}>
      <div className="cols">
      <section>
      <p className="now"><i className={dot(d.row.status)} />{d.row.status}</p>
      {d.holder && <p>{d.holder.loan ? 'Lent to' : 'With'} <button className="link" onClick={() => onOpen(d.holder!.key)}>{d.holder.name}</button> <span className="tag">{d.holder.id}</span><br /><small>since {localTime(d.holder.since)}{d.holder.loan && (d.holder.due.startsWith('OVERDUE') ? <>, <strong className="overdue">{d.holder.due}</strong></> : `, ${d.holder.due}`)}</small></p>}
      {d.missing && <p className="flagged">Missing since {localTime(d.missing)}. Any scan finds it.</p>}
      {d.repair ? (
        <p><About r={d.repair} />{d.repair.who && <><br />For {d.repair.who}{d.repair.loaner && <>, loaner <span className="tag">{d.repair.loaner}</span></>}</>}<br /><small>sent {localTime(d.repair.opened, true)}, {!d.repair.days ? 'today' : d.repair.days === 1 ? '1 day ago' : `${d.repair.days} days ago`}{d.repair.state === 'Ready' && '. Repaired, and kept for them'}</small></p>
      ) : d.condition && <p>{d.condition}{d.conditionAt && <><br /><small>since {localTime(d.conditionAt)}</small></>}</p>}
      {d.flag && <p className="flagged">{d.flag}</p>}
      {d.label && <p className="needs">No label printed yet. Labels aren't in the new version yet.</p>}
      <dl>
        <dt>Type</dt><dd>{d.row.type}{d.loaner && ', loaner'}</dd>
        {d.row.building && <><dt>School</dt><dd>{d.row.building}</dd></>}
        {d.cart && <><dt>Cart</dt><dd>{d.cart}</dd></>}
        {d.row.tagged && <><dt>Tagged</dt><dd>{localTime(d.row.tagged)}</dd></>}
      </dl>
      {d.maintenance.length > 0 && <>
        <h3>Maintenance</h3>
        <ol>{d.maintenance.map((m) => (
          <li key={m.key}><span>{m.type}</span>{m.note && <q>{m.note}</q>}
            <small>{localTime(m.at)}{m.by && `, ${m.by}`} {m.ticket && <Ticket number={m.ticket} before="Ticket #" />}<button className="link" disabled={locked} onClick={() => void send('do', { key: m.key, action: 'ticket' })}>{m.ticket ? 'Change' : 'Add a ticket #'}</button></small></li>
        ))}</ol>
      </>}
      <p className="opens">
        <button onClick={() => setHistory(true)}>History ({d.timeline.length})</button>
        {d.timeline[0] && <small>Last: {d.timeline[0].text}, {localTime(d.timeline[0].at)}</small>}
      </p>
      {history && (
        <Window title={`History of ${d.row.asset || d.row.serial}`} onClose={() => setHistory(false)}>
          <ol>
            {d.timeline.map((t, i) => <li key={i} className={t.undone ? 'undone' : ''}><span>{t.text}{t.undone && <em> (undone)</em>}</span>{t.note && <q>{t.note}</q>}<small>{localTime(t.at)}{t.by && `, ${t.by}`}</small></li>)}
            {d.timeline.length === 0 && <li>Nothing recorded yet.</li>}
          </ol>
        </Window>
      )}
      </section>
      {linked && <section className="theirs"><Outside key={d.id} id={d.id} name={d.row.asset || d.row.serial} send={send} /></section>}
      </div>
    </Frame>
  );
}

/** Google, Jamf and SolarWinds, looked up when asked: they are read, and nothing is ever sent to them from here. */
function Outside({ id, name, send }: { id: number; name: string; send: Send }) {
  const [answers, setAnswers] = useState<OutsideAnswer[] | null>(null);
  const [settled, setSettled] = useState('');
  const [users, setUsers] = useState<string[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [setup, setSetup] = useState<JamfSetup | null>(null);
  const showSetup = () => { setBusy(true); jamfSetup(id).then(setSetup).catch(problem).finally(() => setBusy(false)); };
  const [pick, setPick] = useState('');
  const [said, setSaid] = useState('');
  const group = (g: string, add: boolean) => {
    setBusy(true); setSaid('');
    jamfGroup(id, g, add).then((r) => { setSaid(r.error ?? `${r.plan}. ${r.note}`); setPick(''); return jamfSetup(id).then(setSetup); }).catch(problem).finally(() => setBusy(false));
  };
  // A held device that SolarWinds has at a school being worked at is moved and no longer held: the screen is told.
  const look = () => { setBusy(true); outside(id).then((r) => { setAnswers(r.answers); if (r.settled) { setSettled(r.settled); void send('news'); } }).catch(problem).finally(() => setBusy(false)); };
  // Looked up as it opens: it only reads.
  useEffect(look, [id]);
  const differs = (f: { theirs: string; ours: string }) => f.ours !== '' && f.theirs.trim().toLowerCase() !== f.ours.trim().toLowerCase();
  return (
    <>
      <h3>In Google, Jamf and SolarWinds <small>(read-only)</small></h3>
      {settled && <p className="ok" role="status">{settled}</p>}
      <p><button className="link" disabled={busy} onClick={look}>{busy ? 'Looking...' : answers ? 'Look again' : 'Look it up'}</button></p>
      {answers?.map((a) => (
        <div key={a.system} className="outside">
          <p><b>{a.system}</b>: {a.state === 'found' ? a.note : <span className={a.state === 'not found' ? '' : 'flagged'}>{a.note}</span>}</p>
          {a.fields.length > 0 && <dl>{a.fields.map((f) => (
            <div key={f.name} className={differs(f) ? 'differs' : ''}><dt>{f.name}</dt><dd>{f.theirs || <em>blank</em>}{differs(f) && <small> (ATS has {f.ours})</small>}</dd></div>
          ))}</dl>}
          {a.system === 'Google' && a.state === 'found' && (a.recent?.length
            ? <p className="opens"><button onClick={() => setUsers(a.recent!)}>Recent users ({a.recent.length})</button><small>Last: {a.recent[0]}</small></p>
            : <p><small>Google has no recent sign-ins for it.</small></p>)}
          {a.flags && a.flags.length > 0 && <ul className="flagged" aria-label={`${a.system} warnings`}>{a.flags.map((f) => <li key={f}>{f}</li>)}</ul>}
          {a.system === 'Jamf' && a.state === 'found' && <p className="opens"><button disabled={busy} onClick={showSetup}>Profiles, apps and groups</button></p>}
        </div>
      ))}
      {setup && (
        <Window title={`In Jamf on ${name}`} onClose={() => setSetup(null)}>
          <p><small>What Jamf has on it now: profiles, apps, groups{setup.rows.some((r) => r.what === 'Policy') ? ' and policies' : ''}. Read-only, and not kept in ATS.</small></p>
          {!setup.found ? <p>Jamf has no iPad or Mac with its serial.</p> : setup.rows.length === 0 ? <p>Nothing listed.</p> : (
            <table className="sends">
              <thead><tr><th>What</th><th>Name</th><th>Detail</th></tr></thead>
              <tbody>{setup.rows.map((r, i) => <tr key={i}><td>{r.what}</td><td>{r.name}</td><td>{r.detail}</td></tr>)}</tbody>
            </table>)}
          {setup.missed.length > 0 && <p className="flagged">Couldn't read: {setup.missed.join('; ')}.</p>}
          {setup.found && setup.groups.length > 0 && (
            <>
              <h3>Static groups</h3>
              <p><small>Adding it to one of Jamf's static groups gives it the profiles and policies Jamf has set for that group; taking it off takes them away. ATS never makes or changes a group itself, or touches smart groups.
                {setup.locked && ' Changing groups is locked in a practice copy: nothing is sent, and Records, Updates to Jamf shows what would have been.'}</small></p>
              <ul className="groups">{setup.groups.filter((g) => g.member).map((g) => (
                <li key={g.id}>{g.name} <button className="link" disabled={busy} onClick={() => group(g.id, false)}>Take off</button></li>))}
              </ul>
              <p>
                <select aria-label="Static group" value={pick} onChange={(e) => setPick(e.target.value)}>
                  <option value="">Choose a group...</option>
                  {setup.groups.filter((g) => !g.member).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
                </select>{' '}
                <button disabled={busy || pick === ''} onClick={() => group(pick, true)}>Add to group</button>
              </p>
              {said && <p role="status">{said}</p>}
            </>)}
        </Window>
      )}
      {users && (
        <Window title={`Recent users of ${name}`} onClose={() => setUsers(null)}>
          <p><small>Who signed in to it lately, newest first, as Google has it. Read-only, and not kept in ATS.</small></p>
          <ol className="recent">{users.map((u, i) => <li key={i}>{u}</li>)}</ol>
        </Window>
      )}
    </>
  );
}

/** One student or staff member: what they have, and every device they have had. */
export function PersonPanel({ id, stamp, locked, send, onOpen, onClose }: Props) {
  const p = useDetail<PersonDetail>(id, stamp, person);
  // Two at first, what they have now first; See more shows the rest until the window opens again.
  const [all, setAll] = useState(false);
  useEffect(() => setAll(false), [id]);
  if (!p) return <div className="popout"><aside className="panel" /></div>;
  const { row } = p;
  const had = [...p.had.filter((h) => !h.to), ...p.had.filter((h) => h.to)], shown = all ? had : had.slice(0, 2);
  return (
    <Frame title={row.name || row.id} sub={row.id} onClose={onClose} quick={<Actions of={id} actions={p.actions} locked={locked} send={send} />}>
      <p className="now"><i className={dot(row.status)} />{row.status}</p>
      {row.noDevice && <p>{row.noDevice}</p>}
      {!p.active && <p className="flagged">No longer on the student or staff list.</p>}
      <dl>
        <dt>Grade</dt><dd>{row.staff ? 'Staff' : row.grade || 'Not set'}</dd>
        {row.homeroom && <><dt>Room</dt><dd>{row.homeroom}</dd></>}
        {row.building && <><dt>School</dt><dd>{row.building}</dd></>}
      </dl>
      <h3>Devices</h3>
      <ol>
        {shown.map((h, i) => (
          <li key={i}><span><button className="link tag" onClick={() => onOpen(h.key)}>{h.asset || h.serial}</button>{h.loan && ' (loaner)'}{!h.to && <em> has it now</em>}</span>
            <small>{h.to ? `${localTime(h.from)} to ${localTime(h.to)}` : `since ${localTime(h.from)}`}</small>{h.to && h.why && <q>Returned: {h.why}</q>}</li>
        ))}
        {p.had.length === 0 && <li>No device so far.</li>}
      </ol>
      {had.length > 2 && <button className="link more" aria-expanded={all} onClick={() => setAll(!all)}>{all ? 'See fewer' : `See ${had.length - 2} more`}</button>}
      {p.repairs.length > 0 && <><h3>Repairs</h3><ol>{p.repairs.map((r) => <li key={r.id}><span><button className="link tag" onClick={() => onOpen(r.key)}>{r.asset}</button> <About r={r} /></span><small>{localTime(r.opened, true)}, {r.state.toLowerCase()}</small></li>)}</ol></>}
    </Frame>
  );
}

/** A device the old list only half knows. */
/** A barcode ATS didn't know, held from the desk until it is checked in SolarWinds and ATS knows it. */
export function HeldPanel({ row, locked, send, onClose }: { row: Row; locked: boolean; send: Send; onClose: () => void }) {
  return (
    <Frame title={row.asset} sub="Unknown barcode" mono onClose={onClose} quick={<Actions of={row.key} actions={[{ name: 'letgo', text: 'Not a device: let it go', main: false, more: false, danger: false }]} locked={locked} send={send} />}>
      <p className="now"><i className={dot(row.status)} />Held</p>
      <p>{row.who}.</p>
      <p>Look it up in SolarWinds. Once ATS knows it (tagged here, or brought in from the records), the hold clears by itself. If it was a mistyped scan, let it go.</p>
    </Frame>
  );
}

export function OldPanel({ row, locked, send, onClose }: { row: Row; locked: boolean; send: Send; onClose: () => void }) {
  return (
    <Frame title={row.asset || 'No asset ID known'} sub={row.serial || 'No serial known'} mono onClose={onClose} quick={<Actions of={row.key} actions={[{ name: 'remove', text: 'Take it off the old list...', main: false, more: false }]} locked={locked} send={send} />}>
      <p className="now"><i className={dot(row.status)} />On old list</p>
      {row.who && <p>The old list has it with <b>{row.who}</b>.</p>}
      <p>{row.asset ? 'Its serial isn\'t recorded. In Tag new devices, scan this label and then the serial number on the device.' : 'Its asset ID isn\'t recorded. In Tag new devices, scan its serial: if it has a label already, link it there, and if not it gets the next asset ID.'}</p>
    </Frame>
  );
}
