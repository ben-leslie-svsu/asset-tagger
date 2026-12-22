import { useEffect, useState } from 'react';
import { settings, type Setting, type State } from './api';
import type { Send } from './App';
import { useLatest } from './Lists';

/** What can be changed about how ATS works. Nothing is saved until Save, and then all of it or none. */
export function SettingsPage({ stamp, state, send }: { stamp: number; state: State; send: Send }) {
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
        {[...new Set(all.map((s) => s.group))].map((g) => (
          <section key={g}>
            <h2>{g}</h2>
            {g === 'Sign-in' && <p>{state.signIn.email ? `Signed in as ${state.signIn.email}.` : state.signIn.ready ? 'Nobody is signed in.' : 'Sign-in is not set up on this computer: there is no Google client file (client_secret...json) beside the database. Until there is, what is done is recorded under the computer\'s user name.'}</p>}
            {all.filter((s) => s.group === g).map((s) => <One key={s.key} setting={s} value={edits[s.key] ?? s.value} set={(v) => set(s.key, v)} />)}
          </section>
        ))}
      </div></div>
      <div className="foot">
        <span>{changed.length ? `${changed.length} not saved yet` : 'Everything is saved. Settings for Google, Jamf, SolarWinds, email and labels come with those parts.'}</span>
        <button disabled={!changed.length} onClick={() => setEdits({})}>Put back</button>
        <button className="main" disabled={!changed.length} onClick={() => void send('settings', Object.fromEntries(changed.map((s) => [s.key, edits[s.key]])))}>Save settings</button>
      </div>
    </>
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
