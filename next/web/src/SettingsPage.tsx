import { useEffect, useState } from 'react';
import { labelPrinters, schools, settings, type Everything, type LabelPrinters, type Setting, type State } from './api';
import { WorkOptions } from './ScanBar';
import type { Send } from './App';
import { useLatest } from './Lists';
import { SharingSettings } from './Sharing';
import { LayoutSettings, type Layout } from './Layouts';

interface Props { stamp: number; state: State; all: Everything; send: Send; allow: () => void; layout: Layout; setLayout: (l: Layout) => void }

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

function AllSettings({ stamp, state, all: everything, send, allow, layout, setLayout }: Props) {
  const all = useLatest(settings, [stamp]);
  const [edits, setEdits] = useState<Record<string, string>>({});
  // Saved, or changed by an undo: what is in the records counts.
  const saved = JSON.stringify(all?.map((s) => s.value));
  useEffect(() => setEdits({}), [saved]);
  if (!all) return null;
  const changed = all.filter((s) => (edits[s.key] ?? s.value) !== s.value);
  const set = (key: string, value: string) => setEdits((e) => ({ ...e, [key]: value }));
  return (
    <>
      <div className="settings"><div>
        <LayoutSettings layout={layout} set={setLayout} />
        <WorkOptions state={state} all={everything} send={send} />
        {[...new Set(all.map((s) => s.group))].map((g) => (
          <section key={g}>
            <h2>{g}</h2>
            {g === 'Sign-in' && <p>{state.signIn.email ? `Signed in as ${state.signIn.email}.` : state.signIn.ready ? 'Nobody is signed in.' : 'Sign-in is not set up on this computer: there is no Google client file (client_secret...json) beside the database. Until there is, what is done is recorded under the computer\'s user name.'}</p>}
            {all.filter((s) => s.group === g).map((s) => <One key={s.key} setting={s} value={edits[s.key] ?? s.value} set={(v) => set(s.key, v)} />)}
            {g === 'Labels' && <LabelTools send={send} saved={changed.every((s) => s.group !== 'Labels')} />}
          </section>
        ))}
        <Schools stamp={stamp} send={send} />
        <SharingSettings stamp={stamp} state={state} send={send} allow={allow} />
        <section aria-label="Front office">
          <h2>Front office</h2>
          <p>For the computer at a school's front office: it only lends loaners and takes them back, sends broken devices for repair, and shows what is marked missing. With Google Sheets allowed here first, the same step connects it to IT, with the 6-digit code and the setup card IT gives you.</p>
          <div><button onClick={() => void send('do', { key: 'f0', action: 'change' })}>Make this the front office desk...</button></div>
        </section>
      </div></div>
      <div className="foot">
        <span>{changed.length ? `${changed.length} not saved yet` : 'Everything is saved. Settings for Google, Jamf, SolarWinds, email and labels come with those parts.'}</span>
        <button disabled={!changed.length} onClick={() => setEdits({})}>Put back</button>
        <button className="main" disabled={!changed.length} onClick={() => void send('settings', Object.fromEntries(changed.map((s) => [s.key, edits[s.key]])))}>Save settings</button>
      </div>
    </>
  );
}

/** Each is changed in a question of its own, and saved at once. */
function Schools({ stamp, send }: { stamp: number; send: Send }) {
  const all = useLatest(schools, [stamp]) ?? [];
  const act = (id: number, action: string) => void send('do', { key: `h${id}`, action });
  return (
    <section className="schools" aria-label="Schools">
      <h2>Schools</h2>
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

function One({ setting: s, value, set }: { setting: Setting; value: string; set: (v: string) => void }) {
  const about = [s.kind === 'number' ? `${s.min} to ${s.max.toLocaleString('en')}.` : '', s.about].filter(Boolean).join(' ');
  if (s.kind === 'check') return <label className="tick"><input type="checkbox" name={s.key} checked={value === 'true'} onChange={(e) => set(String(e.target.checked))} />{s.text}</label>;
  return (
    <label className={`field ${s.kind}`}><span>{s.text}</span>
      {s.kind === 'lines' ? <textarea name={s.key} rows={Math.min(12, Math.max(3, value.split('\n').length + 1))} spellCheck={false} value={value} onChange={(e) => set(e.target.value)} />
        : <input name={s.key} value={value} inputMode={s.kind === 'number' ? 'numeric' : undefined} maxLength={400} autoComplete="off" spellCheck={false} onChange={(e) => set(e.target.value)} />}
      {about && <small>{about}</small>}
    </label>
  );
}

/** Which printers Brother's software can see, and one made-up label to check the template and printer. */
function LabelTools({ send, saved }: { send: Send; saved: boolean }) {
  const [found, setFound] = useState<LabelPrinters | 'looking' | null>(null);
  const look = () => { setFound('looking'); labelPrinters().then(setFound).catch((e: unknown) => setFound({ ok: false, error: String(e) })); };
  return (
    <div className="label-tools">
      <div>
        <button onClick={look} disabled={found === 'looking'}>Check printers</button>
        <button onClick={() => void send('label', { id: 0 })} disabled={!saved} title={saved ? '' : 'Save the label settings first'}>Print a test label</button>
      </div>
      {found === 'looking' && <p>Asking Brother's software...</p>}
      {found && found !== 'looking' && (found.ok
        ? <ul aria-label="Label printers">{(found.printers ?? []).map((p) => <li key={p.name}>{p.name}: {p.online ? 'on' : 'off or not connected'}</li>)}{found.printers?.length === 0 && <li>No Brother printers are set up on this computer.</li>}</ul>
        : <p className="refused" role="alert">{found.error}</p>)}
      <p>The test label has asset ID 00000 and serial TESTLABEL. Throw it away.</p>
    </div>
  );
}
