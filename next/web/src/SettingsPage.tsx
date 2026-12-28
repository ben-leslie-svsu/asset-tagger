import { useEffect, useRef, useState, useId, type ReactNode } from 'react';
import { bringOver, outsideStatus, connectGoogle, connectJamf, connectSolarWinds, connectionDo, connections, labelPrinters, labelTemplates, localTime, pickTemplate, schools, type Link, settings, type Everything, type LabelPrinters, type LabelTemplate, type Setting, type State } from './api';
import { WorkOptions } from './ScanBar';
import type { Send } from './App';
import { useLatest } from './Lists';
import { SharingSettings } from './Sharing';
import { LayoutSettings, type Layout } from './Layouts';
import { Window } from './Panels';
import { Hint } from './Hint';
import { DeskSettings } from './Desks';
import { OldStationSettings } from './OldStation';

interface Props { stamp: number; state: State; all: Everything; send: Send; allow: () => void; layout: Layout; setLayout: (l: Layout) => void; want?: { part?: string; n: number } }

/** What can be changed about how ATS works. Nothing is saved until Save, and then all of it or none. */
export function SettingsPage(props: Props) {
  return props.state.office ? <OfficeSettings {...props} /> : <AllSettings {...props} />;
}

/** The front office changes nothing about how ATS works. */
function OfficeSettings({ stamp, state, send, allow }: Props) {
  return (
    <div className="settings"><div>
      <section aria-label="Front office">
        <h2>Front office</h2>
        <p>This computer is the front office desk{state.here && ` of ${state.here}`}: it lends loaners and takes them back, sends broken devices for repair, and shows what is marked missing. IT does the rest.</p>
        <p>{state.officePin ? 'Changing it back to a tech desk takes the PIN.' : 'There is no PIN: anyone can change it back to a tech desk.'}</p>
        <div><button onClick={() => void send('do', { key: 'f0', action: 'change' })}>Change it back...</button></div>
      </section>
      <SharingSettings stamp={stamp} state={state} send={send} allow={allow} />
      <section>
        <h2>Backups</h2>
        <p>All the records are copied when ATS starts and stops, and every few minutes when something has changed.</p>
        {state.backupProblem && <p className="refused" role="alert">The last backup could not be made: {state.backupProblem}</p>}
        <div><button onClick={() => void send('backup')}>Back up now</button></div>
      </section>
    </div></div>
  );
}

/**
 * The parts of Settings, named and ordered as the original ATS's Station settings tabs (General, Hand out and check in, Google,
 * Reports, Loaners, Repairs, Office and sharing), then Labels, Jamf and SolarWinds, which the original has under Setup. Groups:
 * the server's setting groups shown in it, in order; only and skip pick single settings out of a group.
 */
interface Part { id: string; title: string; about: string; find: string; groups: string[]; only?: string[]; skip?: string[] }
const parts: Part[] = [
  { id: 'general', title: 'General', about: 'Which school this station is at, the screen layout and scanning options, the schools, sign-in and backups.', find: 'school here layout screen scanning options schools ou grade jamf building sign in google account backup copy restore', groups: ['station', 'schools', 'signin', 'backups'] },
  { id: 'checkout', title: 'Hand out and check in', about: 'Check-in reasons, how long a scanned student waits, the same-student alarm, Jamf on check-in.', find: 'check out check in reason alarm', groups: ['checkout'] },
  { id: 'google', title: 'Google', about: "ATS-Next's own Google sign-in: Chromebooks' asset ID and user, and Drive for Add a school.", find: 'google sign-in sign in connect drive workspace admin', groups: [] },
  { id: 'reports', title: 'Reports', about: 'When an audit is due, when a device is suspected missing, when the school year starts.', find: 'audit missing year', groups: ['audits'] },
  { id: 'loaners', title: 'Loaners', about: 'When day loans are due back.', find: 'loaner loan day', groups: ['repairs'], only: ['LoanerDueTime'] },
  { id: 'repairs', title: 'Repairs', about: 'The repair words, maintenance kinds, repeat repairs, the helpdesk link.', find: 'repair maintenance helpdesk ticket', groups: ['repairs'], skip: ['LoanerDueTime'] },
  { id: 'sharing', title: 'Office and sharing', about: "Front office desks and their Google Sheets, tech desks that keep one set of records, and the old station.", find: 'front office desk pin sheet sheets share desks sync computers drive group folder old station ats shared log powershell', groups: [] },
  { id: 'labels', title: 'Labels', about: 'The Brother templates and printer, the student label, typed serials, the asset ID warning.', find: 'tag brother print printer label student name', groups: ['labels'] },
  { id: 'jamf', title: 'Jamf', about: "ATS-Next's own Jamf sign-in: iPads' and Macs' username, building, room and groups.", find: 'jamf ipad mac sign-in sign in', groups: [] },
  { id: 'solarwinds', title: 'SolarWinds', about: "ATS-Next's own SolarWinds sign-in: assets' status, site and Service Date.", find: 'solarwinds sign-in sign in', groups: [] },
];
/** A heading for a group's settings when a part shows more than one group. */
const groupTitle: Record<string, string> = { schools: 'Schools', signin: 'Sign-in', backups: 'Backups' };
const inPart = (p: Part, s: Setting) => p.groups.includes(s.group) && (!p.only || p.only.includes(s.key)) && !p.skip?.includes(s.key);
/** The part of Settings that has a setting or a section, for the menu bar (Setup, Labels...). */
export const settingsParts = parts.map((p) => ({ id: p.id, title: p.title }));

/** The last menu bar request done here. */
let askedPart = 0;

function AllSettings(props: Props) {
  const { stamp, state, want } = props;
  const all = useLatest(settings, [stamp]);
  const list = useLatest(schools, [stamp]);
  const [links, setLinks] = useState<{ google?: boolean; jamf?: boolean; solarWinds?: boolean } | null>(null);
  useEffect(() => { outsideStatus().then(setLinks).catch(() => setLinks({})); }, []);
  const [open, setOpen] = useState<string | null>(null);
  const [find, setFind] = useState('');
  // The menu bar asked for one part (Setup, Labels...): opened once, not again when Settings is come back to.
  useEffect(() => { if (want && want.n > askedPart) { askedPart = want.n; if (want.part) setOpen(want.part); } }, [want]);
  if (!all) return null;
  const v = (key: string) => all.find((s) => s.key === key)?.value ?? '';
  const count = (key: string) => v(key).split('\n').filter(Boolean).length;
  const yes = (key: string) => v(key) === 'true';
  const linked = (name: string, on?: boolean) => `${name} ${on ? 'linked' : 'not linked'}`;
  const now: Record<string, { text: string; attention?: boolean }> = {
    general: state.backupProblem ? { text: 'The last backup could not be made', attention: true }
      : { text: [state.here ? `At ${state.here}` : 'No school chosen', list ? `${list.length} ${list.length === 1 ? 'school' : 'schools'}` : '', state.signIn.email ? `signed in as ${state.signIn.email}` : 'nobody signed in', `backed up every ${v('BackupEveryMinutes')} minutes`].filter(Boolean).join(', ') },
    checkout: { text: `${count('CheckInReasons')} reasons, same-student alarm ${v('DupWindowMinutes') === '0' ? 'off' : `within ${v('DupWindowMinutes')} minutes`}` },
    google: { text: links ? linked('Google', links.google) : '' },
    reports: { text: `Audit due after ${v('AuditEveryDays')} days, missing after ${v('MissingDays')} days` },
    loaners: { text: `Day loans due at ${v('LoanerDueTime')}` },
    repairs: { text: `${count('MaintenanceReasonWords')} repair words, ${count('MaintenanceTypes')} maintenance kinds` },
    sharing: state.desks && (state.desks.notUsed || state.desks.problem) ? { text: state.desks.notUsed ? `Tech desks: ${state.desks.notUsed} not used` : 'Tech desks not syncing', attention: true }
      : { text: [state.shares.length ? `${state.shares.length} front office ${state.shares.length === 1 ? 'Sheet' : 'Sheets'}` : 'No front office Sheets', state.desks ? 'in a group of tech desks' : ''].filter(Boolean).join(', ') },
    labels: { text: v('LabelTemplate') ? `Labels from ${v('LabelTemplate').split(/[\\/]/).pop()}${yes('LabelAfterTag') ? ', printed when tagged' : ''}` : 'No label template' },
    jamf: { text: links ? linked('Jamf', links.jamf) : '' },
    solarwinds: { text: links ? linked('SolarWinds', links.solarWinds) : '' },
  };
  const f = find.trim().toLowerCase();
  const shown = parts.filter((p) => !f || `${p.title} ${p.about} ${p.find} ${all.filter((s) => inPart(p, s)).map((s) => `${s.text} ${s.about} ${s.box}`).join(' ')}`.toLowerCase().includes(f));
  const part = parts.find((p) => p.id === open);
  return (
    <div className="settings"><div className="settings-menu">
      <input className="settings-find" aria-label="Find a setting" placeholder="Find a setting: backup, alarm, Jamf..." value={find} onChange={(e) => setFind(e.target.value)} />
      <ul aria-label="Settings">{shown.map((p) => (
        <li key={p.id}>
          <button className={now[p.id]?.attention ? 'attention' : ''} title={p.about} onClick={() => setOpen(p.id)}>
            <b>{p.title}</b>{now[p.id]?.text && <small>{now[p.id].text}</small>}
          </button>
        </li>))}
        {shown.length === 0 && <li><p>No setting has "{find.trim()}".</p></li>}
      </ul>
      {part && <PartWindow {...props} part={part} settings={all.filter((s) => inPart(part, s))} find={f} close={() => setOpen(null)} />}
    </div></div>
  );
}

/** Whether an open Settings window has changes not saved; if so it asks about them (App holds F2-F4 then). */
let guard: () => boolean = () => false;
export const unsavedSettings = () => guard();

/** What the records keep for what was typed: the server trims, cleans lists, and writes numbers and times its own way. */
function same(s: Setting, kept: string, typed: string) {
  const t = typed.trim();
  if (s.kind === 'lines') return kept === cleanLines(typed);
  if (s.kind === 'number') return /^\d+$/.test(t) && String(Number(t)) === kept;
  if (s.kind === 'time') { const m = /^(\d{1,2}):(\d{2})$/.exec(t); return !!m && `${m[1].padStart(2, '0')}:${m[2]}` === kept; }
  if (s.kind === 'check') return kept === (t === 'true' ? 'true' : 'false');
  return kept === t;
}

/** One part of Settings in a window of its own: nothing is saved until Save. */
function PartWindow({ part, settings: list, find, close, stamp, state, all: everything, send, allow, layout, setLayout }: Props & { part: Part; settings: Setting[]; find: string; close: () => void }) {
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [leaving, setLeaving] = useState(false);
  const [problem, setProblem] = useState('');
  const changed = list.filter((s) => (edits[s.key] ?? s.value) !== s.value);
  const set = (key: string, value: string) => { setEdits((e) => ({ ...e, [key]: value })); setProblem(''); };
  const save = async () => {
    const body = Object.fromEntries(changed.map((s) => [s.key, edits[s.key]]));
    try {
      await send('settings', body);
      const after = await settings();
      // Saved when the records now have it; otherwise the reason is in the banner.
      if (changed.every((s) => same(s, after.find((x) => x.key === s.key)?.value ?? '', body[s.key]))) close();
      else setProblem('Nothing was saved. Check what is highlighted at the top of the screen, fix it here, and save again.');
    } catch { setProblem('ATS did not answer, so it is not known whether this was saved. Close the window and open it again to see.'); }
  };
  const n = (k: number) => `${k} ${k === 1 ? 'setting' : 'settings'}`;
  // Closing with changes asks; asked already, Esc or Close again keeps the question up (Close without saving is its own button).
  const shut = () => { if (changed.length) setLeaving(true); else close(); };
  const count = useRef(0); count.current = changed.length;
  useEffect(() => { guard = () => { if (count.current) { setLeaving(true); return true; } return false; }; return () => { guard = () => false; }; }, []);
  const one = (s: Setting) => <One key={s.key} setting={s} value={edits[s.key] ?? s.value} set={(x) => set(s.key, x)} lit={!!find && `${s.text} ${s.about}`.toLowerCase().includes(find)} reasons={s.key === 'MaintenanceReasonWords' ? (edits.CheckInReasons ?? '') : undefined} />;
  const foot = list.length === 0 ? <button onClick={close}>Done</button> : leaving
    ? <><span>{n(changed.length)} changed and not saved. Close anyway?</span><button onClick={() => setLeaving(false)}>Keep changing</button><button onClick={close}>Close without saving</button><button className="main" onClick={() => void save()}>Save</button></>
    : <><span>{changed.length ? `${n(changed.length)} changed` : 'Nothing changed'}</span><button onClick={shut}>Cancel</button><button className="main" disabled={!changed.length} onClick={() => void save()}>Save</button></>;
  return (
    <Window title={part.title} onClose={shut} foot={foot}>
      <div className="part">
        {problem && <p className="refused" role="alert">{problem}</p>}
        {part.id === 'google' && <Linked only="google" />}
        {part.id === 'jamf' && <Linked only="jamf" />}
        {part.id === 'solarwinds' && <Linked only="solarwinds" />}
        {part.id === 'sharing' && <>
          <section aria-label="Front office">
            <h3>Front office desk</h3>
            <p>For the computer at a school's front office: it only lends loaners and takes them back, sends broken devices for repair, and shows what is marked missing. Connect the school's Google Sheet first (below). This happens at once, in a question of its own.</p>
            <div><button onClick={() => void send('do', { key: 'f0', action: 'change' })}>Make this the front office desk...</button></div>
          </section>
          <SharingSettings stamp={stamp} state={state} send={send} allow={allow} />
          <h3>Tech desks</h3>
          <DeskSettings stamp={stamp} />
          <h3>The old station</h3>
          <OldStationSettings stamp={stamp} />
        </>}
        {(part.groups.length ? part.groups : ['']).map((g) => {
          const mine = list.filter((s) => s.group === g);
          const boxes = [...new Set(mine.map((s) => s.box))];
          return (
            <div key={g || '-'} className="part-group">
              {part.groups.length > 1 && groupTitle[g] && <h3>{groupTitle[g]}</h3>}
              {g === 'station' && <><LayoutSettings layout={layout} set={setLayout} /><WorkOptions state={state} all={everything} send={send} /></>}
              {g === 'schools' && <Schools stamp={stamp} send={send} />}
              {g === 'signin' && <p>{state.signIn.email ? `Signed in as ${state.signIn.email}.` : state.signIn.ready ? 'Nobody is signed in: use Sign in at the top right.' : 'Signing in is not set up on this computer: there is no Google client file beside the records.'}</p>}
              {boxes.map((b) => {
                const these = mine.filter((s) => s.box === b);
                if (b === 'Advanced') return <details key={b} open={these.some((s) => !!find && `${s.text} ${s.about}`.toLowerCase().includes(find))}><summary>Advanced: the template's object names</summary>{these.map(one)}</details>;
                return b ? <fieldset key={b}><legend>{b}</legend>{these.map(one)}</fieldset> : <div key="-">{these.map(one)}</div>;
              })}
              {g === 'labels' && <><TemplateObjects template={edits.LabelTemplate ?? list.find((s) => s.key === 'LabelTemplate')?.value ?? ''} /><LabelTools send={send} saved={!changed.length} /></>}
              {g === 'backups' && <section>
                {state.backupProblem && <p className="refused" role="alert">The last backup could not be made: {state.backupProblem}</p>}
                <p>The copies are listed, and put back, under Records, Backups.</p>
                <div><button onClick={() => void send('backup')}>Back up now</button></div>
              </section>}
            </div>
          );
        })}
      </div>
    </Window>
  );
}

const cleanLines = (text: string) => { const seen = new Set<string>(); return text.split('\n').map((l) => l.trim()).filter((l) => l && !seen.has(l.toLowerCase()) && seen.add(l.toLowerCase())).join('\n'); };

/** Connections: ATS-Next's own sign-ins to Google, Jamf and SolarWinds. A secret is typed once and never shown again. */
function Linked({ only }: { only: 'google' | 'jamf' | 'solarwinds' }) {
  const [round, setRound] = useState(0);
  const o = useLatest(connections, [round]);
  const [said, setSaid] = useState<{ text: string; bad: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState<'' | 'jamf' | 'solarwinds'>('');
  const [jamf, setJamf] = useState({ url: '', clientId: '', secret: '', writeClientId: '', writeSecret: '' });
  const [sw, setSw] = useState({ api: 'https://api.samanage.com', token: '' });
  if (!o || o.office) return null;
  const run = (p: Promise<{ text?: string; error?: string; url?: string }>, after?: () => void) => {
    setBusy(true); setSaid(null);
    p.then((r) => { if (r.url) { window.location.assign(r.url); return; } setSaid({ text: r.error ?? r.text ?? '', bad: !!r.error }); if (!r.error) after?.(); setRound((n) => n + 1); })
      .catch((e: unknown) => setSaid({ text: String(e), bad: true })).finally(() => setBusy(false));
  };
  const box = (name: string, system: 'google' | 'jamf' | 'solarwinds', l: Link | undefined, what: string, signIn: () => void) => system !== only ? null : (
    <li key={name}>
      <b>{name}</b> <span className={l?.linked ? 'pill' : 'pill off'}>{l?.linked ? 'linked' : 'not linked'}</span>
      <small>{l?.linked ? `${l.who}${l.at ? `, since ${localTime(l.at)}` : ''}. ` : ''}{what} {l?.locked ? 'Sending is locked in a practice copy: ATS only reads.' : 'Sending is on.'}</small>
      {!o.practice && <span className="pick">
        <button disabled={busy} onClick={signIn}>{l?.linked ? 'Sign in again...' : 'Sign in...'}</button>
        {l?.linked && <button disabled={busy} onClick={() => run(connectionDo(system, 'test'))}>Test</button>}
        {l?.linked && <button disabled={busy} onClick={() => run(connectionDo(system, 'out'))}>Sign out</button>}
      </span>}
    </li>
  );
  const none = !o.google?.linked && !o.jamf?.linked && !o.solarWinds?.linked;
  return (
    <section aria-label={`${only === 'google' ? 'Google' : only === 'jamf' ? 'Jamf' : 'SolarWinds'} sign-in`}>
      {o.practice && <p><small>This copy has made-up records or was started without links, so it keeps no sign-ins.</small></p>}
      <ul className="linked">
        {box('Google', 'google', o.google, "Chromebooks' asset ID and user, and Drive for Add a school. Sign in as the Workspace admin account.", () => run(connectGoogle()))}
        {box('Jamf', 'jamf', o.jamf, `iPads' and Macs' username, building, room, groups.${o.jamf?.linked ? (o.jamfUpdate ? ' Update client kept.' : ' No update client.') : ''}`, () => setOpen(open === 'jamf' ? '' : 'jamf'))}
        {box('SolarWinds', 'solarwinds', o.solarWinds, "Assets' status, site and Service Date.", () => setOpen(open === 'solarwinds' ? '' : 'solarwinds'))}
      </ul>
      {open === 'jamf' && <form className="connect" aria-label="Jamf sign-in" onSubmit={(e) => { e.preventDefault(); run(connectJamf(jamf), () => { setOpen(''); setJamf({ ...jamf, secret: '', writeSecret: '' }); }); }}>
        <label>Jamf address <input value={jamf.url} placeholder="https://yourschool.jamfcloud.com" onChange={(e) => setJamf({ ...jamf, url: e.target.value })} /></label>
        <label>Read-only client ID <input value={jamf.clientId} onChange={(e) => setJamf({ ...jamf, clientId: e.target.value })} /></label>
        <label>Its secret <input type="password" autoComplete="off" value={jamf.secret} onChange={(e) => setJamf({ ...jamf, secret: e.target.value })} /></label>
        <label>Update client ID (optional) <input value={jamf.writeClientId} onChange={(e) => setJamf({ ...jamf, writeClientId: e.target.value })} /></label>
        <label>Its secret <input type="password" autoComplete="off" value={jamf.writeSecret} onChange={(e) => setJamf({ ...jamf, writeSecret: e.target.value })} /></label>
        <small>Jamf Pro, API roles and clients. The read-only client needs Read on mobile devices, computers, buildings and groups; the update client, Update on them. The secrets are kept encrypted for this Windows user on this PC and never shown again.</small>
        <span className="pick"><button className="main" disabled={busy}>Save and test</button><button type="button" onClick={() => setOpen('')}>Cancel</button></span>
      </form>}
      {open === 'solarwinds' && <form className="connect" aria-label="SolarWinds sign-in" onSubmit={(e) => { e.preventDefault(); run(connectSolarWinds(sw), () => { setOpen(''); setSw({ ...sw, token: '' }); }); }}>
        <label>API address <input value={sw.api} onChange={(e) => setSw({ ...sw, api: e.target.value })} /></label>
        <label>API token <input type="password" autoComplete="off" value={sw.token} onChange={(e) => setSw({ ...sw, token: e.target.value })} /></label>
        <small>SolarWinds Service Desk, Setup, Users, your user, Generate JSON Web Token. Kept encrypted for this Windows user on this PC and never shown again.</small>
        <span className="pick"><button className="main" disabled={busy}>Save and test</button><button type="button" onClick={() => setOpen('')}>Cancel</button></span>
      </form>}
      {!o.practice && none && o.old && <p><button disabled={busy} onClick={() => run(bringOver())}>Bring over the old station's sign-ins</button> <small>Copies them once, so nothing is typed again.</small></p>}
      {said && <p role="status" className={said.bad ? 'refused' : ''}>{said.text}</p>}
      {o.google && !o.googleClient && !o.practice && <p><small>Google sign-in needs the Google client file (client_secret...json) beside the database.</small></p>}
    </section>
  );
}

/** Each is changed in a question of its own, and saved at once. */
function Schools({ stamp, send }: { stamp: number; send: Send }) {
  const all = useLatest(schools, [stamp]) ?? [];
  const act = (id: number, action: string) => void send('do', { key: `h${id}`, action });
  return (
    <section className="schools" aria-label="Schools">
      <p>The schools devices, carts and staff can be at. A change here is saved at once.</p>
      {all.length > 0 && <ul>{all.map((s) => (
        <li key={s.id}>
          <div><b>{s.name}</b><small>{[s.ou || 'No OU', s.grades ? `${s.grades} ${s.grades === 1 ? 'grade has its' : 'grades have their'} own` : '', `${s.devices.toLocaleString('en')} ${s.devices === 1 ? 'device' : 'devices'}`].filter(Boolean).join(', ')}</small></div>
          <button aria-label={`Change ${s.name}`} onClick={() => act(s.id, 'edit')}>Change...</button><button aria-label={`Take ${s.name} off the list`} onClick={() => act(s.id, 'remove')}>Remove...</button>
        </li>
      ))}</ul>}
      <div><button onClick={() => act(0, 'edit')}>Add a school...</button></div>
    </section>
  );
}

function One({ setting: s, value, set, lit, reasons }: { setting: Setting; value: string; set: (v: string) => void; lit?: boolean; reasons?: string }) {
  const usual = s.usual === value ? '' : s.kind === 'check' ? `Usual: ${s.usual === 'true' ? 'on' : 'off'}.` : s.kind === 'lines' ? '' : `Usual: ${s.usual || 'empty'}${s.unit && s.usual ? ` ${s.unit}` : ''}.`;
  const about = [s.about, s.kind === 'number' ? `${s.min} to ${s.max.toLocaleString('en')}.` : ''].filter(Boolean).join(' ');
  const hint = about && <Hint>{about}</Hint>;
  const id = useId();   // the label's own control: the hint's button inside it is not it
  const [browsing, setBrowsing] = useState(false);
  const cls = `setting${lit ? ' lit' : ''}`;
  if (s.kind === 'check') return <div className={cls}><label className="tick"><input type="checkbox" name={s.key} checked={value === 'true'} onChange={(e) => set(String(e.target.checked))} />{s.text}{hint}</label>{usual && <small>{usual}</small>}</div>;
  if (s.kind === 'lines') return <div className={cls}><ListEdit setting={s} value={value} set={set} />{reasons !== undefined && <Catches words={value} />}</div>;
  const template = s.key === 'LabelTemplate' || s.key === 'NameLabelTemplate';
  if (s.key === 'LabelPrinter') return <PrinterPick setting={s} value={value} set={set} cls={cls} hint={hint} usual={usual} />;
  const field = (
    <label className={`${cls} field ${s.kind}`} htmlFor={id}><span>{s.text}{hint}</span>
      <span className="with-unit">
        <input id={id} name={s.key} value={value} list={/^Label.*Object$/.test(s.key) ? 'label-objects' : undefined} inputMode={s.kind === 'number' ? 'numeric' : undefined} maxLength={400} autoComplete="off" spellCheck={false} onChange={(e) => set(e.target.value)} />
        {s.unit && <em>{s.unit}</em>}
        {template && <button type="button" aria-label={`Browse for the ${s.text.toLowerCase()}`} aria-expanded={browsing} onClick={() => setBrowsing(!browsing)}>Browse...</button>}
      </span>
      {usual && <small>{usual}</small>}
    </label>
  );
  return template ? <div className="with-browse">{field}{browsing && <Templates now={value} names={s.key === 'NameLabelTemplate'} pick={(p) => { set(p); setBrowsing(false); }} />}</div> : field;
}

const nameObjects = ['StudentName', 'StudentID', 'StudentIDBarcode'];

/** The Brother templates ATS can find by a short name, to pick one instead of typing its path. */
function Templates({ now, names, pick }: { now: string; names: boolean; pick: (path: string) => void }) {
  const [all, setAll] = useState<LabelTemplate[] | string | null>(null);
  const [asking, setAsking] = useState('');
  useEffect(() => { labelTemplates().then(setAll).catch((e: unknown) => setAll(String(e))); }, []);
  const choose = async () => {
    setAsking('The Windows file picker is open. Pick the .lbx file there.');
    try { const r = await pickTemplate(); if (r.error) setAsking(r.error); else { setAsking(''); if (r.path) pick(r.path); } }
    catch (e) { setAsking(String(e)); }
  };
  const other = (
    <div className="templates-other">
      <button type="button" onClick={() => void choose()} disabled={asking.startsWith('The Windows')}>Choose a file...</button>
      <small>{asking || 'Any .lbx file, in the Windows file picker.'}</small>
    </div>
  );
  if (all === null) return <p className="templates">Looking for templates...</p>;
  if (typeof all === 'string') return <div className="templates"><p className="refused" role="alert">{all}</p>{other}</div>;
  if (all.length === 0) return <div className="templates"><p>No Brother templates (.lbx) were found in a templates folder beside the database or in Documents\asset-tagger.</p>{other}</div>;
  const fitting = (t: LabelTemplate) => (names ? t.objects.some((o) => nameObjects.includes(o)) : t.objects.length > 0 && !t.objects.some((o) => nameObjects.includes(o)));
  const sorted = [...all.filter(fitting), ...all.filter((t) => !fitting(t))];   // the ones made for this label first
  return (
    <div className="templates">
    <ul className="templates" aria-label="Label templates">{sorted.map((t) => {
      const fits = fitting(t);
      const size = t.tape ? `${t.tape} mm tape, ${t.length} mm long` : "couldn't be read";
      return (
        <li key={t.path}>
          <button type="button" className={t.path.toLowerCase() === now.trim().replace(/^[\\/]+/, '').toLowerCase() ? 'on' : ''} onClick={() => pick(t.path)}>
            <b>{t.name}</b><small>{size}{t.objects.length > 0 && `. Fills in ${t.objects.join(', ')}`}{!fits && t.tape > 0 && (names ? '. Not a name label' : t.objects.length ? '. A name label' : '. It has nothing to fill in')}</small>
            <small className="where">{t.path} in {t.folder}</small>
          </button>
        </li>
      );
    })}</ul>
    {other}
    </div>
  );
}

/** The label printer: the printers Brother's software sees, or the template's own. A name no longer there stays listed so it isn't lost by opening the window. */
function PrinterPick({ setting: s, value, set, cls, hint, usual }: { setting: Setting; value: string; set: (v: string) => void; cls: string; hint: ReactNode; usual: string }) {
  const id = useId();
  const [found, setFound] = useState<LabelPrinters | null>(null);
  const look = () => { setFound(null); labelPrinters().then(setFound).catch((e: unknown) => setFound({ ok: false, error: String(e) })); };
  useEffect(look, []);
  const names = found?.ok ? found.printers ?? [] : [];
  const gone = value !== '' && !names.some((p) => p.name === value);
  return (
    <label className={`${cls} field text`} htmlFor={id}><span>{s.text}{hint}</span>
      <span className="with-unit">
        <select id={id} name={s.key} value={value} onChange={(e) => set(e.target.value)}>
          <option value="">The printer the template was made for</option>
          {names.map((p) => <option key={p.name} value={p.name}>{p.name}{p.online ? '' : ' (off or not connected)'}</option>)}
          {gone && <option value={value}>{value}{found ? ' (not found now)' : ''}</option>}
        </select>
        <button type="button" onClick={look} disabled={found === null}>Refresh</button>
      </span>
      {found === null ? <small>Asking Brother's software for its printers...</small> : !found.ok ? <small className="refused">{found.error}</small> : names.length === 0 ? <small>No Brother printers are set up on this computer.</small> : usual && <small>{usual}</small>}
    </label>
  );
}

/** Suggestions for the Advanced object names: the objects in the asset label template being set. */
function TemplateObjects({ template }: { template: string }) {
  const [all, setAll] = useState<LabelTemplate[]>([]);
  useEffect(() => { labelTemplates().then(setAll).catch(() => setAll([])); }, []);
  const want = template.trim().replace(/^[\\/]+/, '').toLowerCase();
  const t = all.find((x) => x.path.toLowerCase() === want);
  return <datalist id="label-objects">{(t?.objects ?? []).map((o) => <option key={o} value={o} />)}</datalist>;
}

/** A list setting, edited as a list: change an item in place, move it, take it off, add one. A repeat is refused as it is typed. */
function ListEdit({ setting: s, value, set }: { setting: Setting; value: string; set: (v: string) => void }) {
  const [blank, setBlank] = useState(false);   // the only line, emptied to be typed again
  const items = value === '' ? (blank ? [''] : []) : value.split('\n');   // a line emptied to be typed again stays until Save, which drops empty lines
  const [add, setAdd] = useState('');
  const put = (next: string[]) => { setBlank(next.length === 1 && next[0] === ''); set(next.join('\n')); };
  const twice = (text: string, except = -1) => text.trim() !== '' && items.some((x, i) => i !== except && x.trim().toLowerCase() === text.trim().toLowerCase());
  const adding = add.trim() !== '' && twice(add);
  const doAdd = () => { if (add.trim() && !adding) { put([...items, add.trim()]); setAdd(''); } };
  return (
    <fieldset className="list-edit" aria-label={s.text}>
      <legend>{s.text} <small>({items.filter((x) => x.trim()).length})</small>{s.about && <Hint>{s.about}</Hint>}</legend>
      <ol>{items.map((x, i) => (
        <li key={i} className={twice(x, i) ? 'twice' : ''}>
          <input aria-label={`${s.text} ${i + 1}`} value={x} spellCheck={false} maxLength={200} onChange={(e) => put(items.map((y, k) => (k === i ? e.target.value : y)))} />
          <button className="link" aria-label={`Move ${x} up`} disabled={i === 0} onClick={() => put(items.map((y, k) => (k === i - 1 ? items[i] : k === i ? items[i - 1] : y)))}>Up</button>
          <button className="link" aria-label={`Move ${x} down`} disabled={i === items.length - 1} onClick={() => put(items.map((y, k) => (k === i + 1 ? items[i] : k === i ? items[i + 1] : y)))}>Down</button>
          <button className="link" aria-label={`Take ${x} off`} onClick={() => put(items.filter((_, k) => k !== i))}>Remove</button>
          {twice(x, i) && <small className="refused">Already in the list: only one is kept.</small>}
        </li>))}
      </ol>
      <div className="list-add">
        <input aria-label={`Add to ${s.text}`} placeholder="Add one..." value={add} spellCheck={false} maxLength={200} onChange={(e) => setAdd(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); doAdd(); } }} />
        <button disabled={!add.trim() || adding} onClick={doAdd}>Add</button>
        {s.usual && value !== s.usual && <button className="link" onClick={() => set(s.usual)}>Put back the usual list</button>}
      </div>
      {adding && <small className="refused">That is in the list already.</small>}
    </fieldset>
  );
}

/** Which check-in reasons the repair words catch, so a missing word is seen. */
function Catches({ words }: { words: string }) {
  const all = useLatest(settings, []);
  const reasons = (all?.find((s) => s.key === 'CheckInReasons')?.value ?? '').split('\n').filter(Boolean);
  const w = words.split('\n').map((x) => x.trim().toLowerCase()).filter(Boolean);
  const caught = reasons.filter((r) => w.some((x) => r.toLowerCase().includes(x)));
  const not = reasons.filter((r) => !caught.includes(r));
  return <p className="catches"><small>{caught.length ? `Catches these check-in reasons: ${caught.join(', ')}.` : 'Catches none of the check-in reasons.'}{not.length > 0 && ` Not: ${not.join(', ')}.`}</small></p>;
}

/** Which printers Brother's software can see, and one made-up label to check the template and printer. */
function LabelTools({ send, saved }: { send: Send; saved: boolean }) {
  return (
    <div className="label-tools">
      <div><button onClick={() => void send('label', { id: 0 })} disabled={!saved} title={saved ? '' : 'Save the label settings first'}>Print a test label</button></div>
      <p>The test label has asset ID 00000 and serial TESTLABEL. Throw it away.</p>
    </div>
  );
}
