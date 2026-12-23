import { useState } from 'react';
import { clashes, connections, localTime, makeSchoolSheet, schools, type Share, type State } from './api';
import type { Send } from './App';
import { useLatest } from './Lists';

/** How the sharing goes, in a few words, for the desk itself. */
export function howItGoes(s: Share): { kind: 'ok' | 'wait' | 'bad'; text: string; about: string } {
  const at = s.synced ? localTime(s.synced).slice(localTime(s.synced).slice(0, 10) === localTime(new Date().toISOString()).slice(0, 10) ? 11 : 0) : '';
  const last = at ? `last synced ${at}` : 'not synced yet', waiting = s.waiting ? `${s.waiting} ${s.waiting === 1 ? 'change' : 'changes'} waiting` : '';
  if (s.replaced) return { kind: 'bad', text: 'Not shared any more', about: 'Another computer is this school\'s front office now. Nothing done here reaches IT.' };
  if (s.problem) return { kind: 'bad', text: ['Not shared', waiting, last].filter(Boolean).join(', '), about: s.problem };
  if (s.offline) return { kind: 'wait', text: ['Working offline', waiting, last].filter(Boolean).join(', '), about: 'Google can\'t be reached now. Keep working: it all goes when it can.' };
  if (!s.known) return { kind: 'wait', text: 'Waiting for the other side', about: 'Nothing has come from the other computer yet. ATS has to be running there, with the same Sheet.' };
  return { kind: 'ok', text: s.waiting ? waiting : 'Up to date', about: last };
}

export function SharingSettings({ stamp, state, send, allow }: { stamp: number; state: State; send: Send; allow: () => void }) {
  const act = (id: number, action: string) => void send('do', { key: `g${id}`, action });
  const all = useLatest(schools, [stamp]) ?? [];
  const links = useLatest(connections, [stamp]);
  const canMake = !state.office && !!links?.google?.linked && !!links.googleDrive;
  const [making, setMaking] = useState<{ id: number; folder: string; share: string } | null>(null);
  const [made, setMade] = useState<{ text: string; bad: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const make = () => {
    if (!making) return;
    setBusy(true); setMade(null);
    makeSchoolSheet(making.id, making.folder, making.share).then((r) => { setMade({ text: r.error ?? r.text ?? '', bad: !!r.error }); if (!r.error) setMaking(null); })
      .catch((e: unknown) => setMade({ text: String(e), bad: true })).finally(() => setBusy(false));
  };
  // At IT, every school: connected or not. A Sheet of a school that left the list is still shown.
  const rows = state.office ? [] : [...all.map((s) => ({ s, share: state.shares.find((x) => x.school === s.name) })), ...state.shares.filter((x) => !all.some((s) => s.name === x.school)).map((share) => ({ s: undefined, share }))];
  return (
    <section className="schools" aria-label="Google Sheet">
      <h2>{state.office ? 'Sharing with IT' : 'Sharing with front offices'}</h2>
      <p>{state.office ? 'What is done here goes to IT through a Google Sheet, and what IT does comes back. Without internet this desk keeps working, and catches up later.' : 'A front office has records of its own. A Google Sheet for each school carries what is new between here and there, and what is in it is encrypted.'}</p>
      {state.practice && <p>In practice this needs a Sheet of its own. The one the current ATS uses is refused.</p>}
      {!state.office && <ul>{rows.map(({ s, share }) => {
        const how = share && howItGoes(share), name = s?.name ?? share?.school ?? '';
        return (
          <li key={share ? `g${share.id}` : `h${s!.id}`}>
            <div><b>{name}</b>{share && <a href={share.link} target="_blank" rel="noreferrer">Open the Sheet</a>}
              <small className={how ? how.kind : s?.ou ? '' : 'bad'}>{how ? `${how.text}. ${how.about}${/[.]$/.test(how.about) ? '' : '.'}` : s?.ou ? 'No front office connected.' : 'No OU: its front office would get no students. Change the school under Schools, and give it its OU.'}</small></div>
            {share ? <button aria-label={`Disconnect ${name}...`} onClick={() => act(share.id, 'leave')}>Disconnect...</button>
              : <>{canMake && s && <button aria-label={`Make the folder and Sheet of ${name}...`} onClick={() => setMaking({ id: s.id, folder: name, share: '' })}>Make its folder and Sheet...</button>}
                {state.sheets && <button aria-label={`Connect the front office of ${name}...`} onClick={() => act(s!.id, 'connect')}>Connect a front office...</button>}</>}
            {making && s && making.id === s.id && <form className="connect" aria-label={`Folder and Sheet of ${name}`} onSubmit={(e) => { e.preventDefault(); make(); }}>
              <small>ATS makes a folder with limited access in the ATS-Next shared drive, and an empty Sheet "ATS-Next {making.folder || '...'}" in it. One that is there already is used. Then it connects them, and the setup card follows.</small>
              <label>Folder name <input value={making.folder} onChange={(e) => setMaking({ ...making, folder: e.target.value })} /></label>
              <label>Front office's Google account (optional) <input value={making.share} placeholder="Shared the folder, to edit" onChange={(e) => setMaking({ ...making, share: e.target.value })} /></label>
              <span className="pick"><button className="primary" disabled={busy || !making.folder.trim()}>{busy ? 'Making...' : 'Make them'}</button><button type="button" onClick={() => setMaking(null)}>Cancel</button></span>
            </form>}
          </li>
        );
      })}</ul>}
      {made && <p role="status" className={made.bad ? 'refused' : ''}>{made.text}</p>}
      {!state.office && all.length === 0 && <p>There is no school in the list yet. A front office is for one school: add it under Schools first, with its OU.</p>}
      {state.office && state.shares.length > 0 && <ul>{state.shares.map((s) => {
        const how = howItGoes(s);
        return (
          <li key={s.id}>
            <div><b>{s.school || 'IT'}</b> <a href={s.link} target="_blank" rel="noreferrer">Open the Sheet</a><small className={how.kind}>{how.text}. {how.about}{/[.]$/.test(how.about) ? '' : '.'}</small></div>
            <button onClick={() => act(s.id, 'leave')}>Disconnect...</button>
          </li>
        );
      })}</ul>}
      <p>{!state.signIn.ready ? 'This is not set up on this computer: there is no Google client file (client_secret...json) beside the database.' : state.sheets ? `ATS uses ${state.sheets} for it.` : 'First Google has to allow it, once on this computer. Use an account that can open the Sheet.'}</p>
      <div className="row">
        {state.signIn.ready && <button onClick={allow}>{state.sheets ? 'Use another account...' : 'Allow Google Sheets...'}</button>}
        {state.sheets && state.office && state.shares.length === 0 && <button onClick={() => act(0, 'connect')}>Connect to IT...</button>}
        {state.shares.length > 0 && <button onClick={() => act(0, 'sync')}>Sync now</button>}
      </div>
    </section>
  );
}

/** What each front office did that doesn't fit with what was done here. ATS never picks one by itself. */
export function FrontOffice({ stamp, state, send }: { stamp: number; state: State; send: Send }) {
  const all = useLatest(clashes, [stamp]);
  if (!all) return null;
  return (
    <div className="clashes">
      <ul className="sides">{state.shares.map((s) => { const how = howItGoes(s); return <li key={s.id} className={`sync ${how.kind}`}><i /><b>{s.school}</b> {how.text}<small>{how.about}</small></li>; })}</ul>
      {all.length === 0 ? <p className="none">Nothing to decide. When the front office and IT both do something to the same device before they sync, it is asked here.</p>
        : <><h2>To decide</h2><p>Both of you did something with the same device before the records were in step. Nothing was changed here. Ask the front office where the device is, then pick what counts.</p></>}
      {all.map((c) => (
        <article key={c.key} aria-label={c.what}>
          <dl><dt>{c.school}, {localTime(c.at)}, {c.by}</dt><dd>{c.what}</dd><dt>Here</dt><dd>{c.why}</dd></dl>
          {c.behind > 0 && <p>{c.behind === 1 ? '1 thing' : `${c.behind} things`} done there after this {c.behind === 1 ? 'waits' : 'wait'} for it.</p>}
          <div className="row"><button onClick={() => void send('do', { key: c.key, action: 'theirs' })}>Use the front office's...</button><button onClick={() => void send('do', { key: c.key, action: 'keep' })}>Keep what is here...</button></div>
        </article>
      ))}
    </div>
  );
}
