import { useState } from 'react';
import { deskDo, deskJoin, deskStart, desks, localTime, type DeskPill } from './api';
import { useLatest } from './Lists';
import { Hint } from './Hint';

/** When it was, short: the time today, else the date and time. */
const when = (iso: string) => { if (!iso) return ''; const t = localTime(iso); return t.slice(0, 10) === localTime(new Date().toISOString()).slice(0, 10) ? t.slice(11) : t; };

/** The header's word on how this desk stands with the other tech desks. */
export function deskPill(d: DeskPill): { kind: 'ok' | 'wait' | 'bad'; text: string; about: string } {
  const waiting = d.waiting ? `${d.waiting} waiting` : '', last = d.synced ? `last synced ${when(d.synced)}` : 'not synced yet';
  const others = d.count > 1 ? ` with ${d.count - 1} other ${d.count === 2 ? 'desk' : 'desks'}` : '';
  if (d.notUsed) return { kind: 'bad', text: `${d.notUsed} not used`, about: 'Something done here was not used: another desk got there first. Settings, Tech desks says what.' };
  if (d.problem) return { kind: d.offline ? 'wait' : 'bad', text: [d.offline ? 'Desks offline' : 'Desks not syncing', waiting].filter(Boolean).join(', '), about: d.problem };
  return { kind: d.waiting ? 'wait' : 'ok', text: d.waiting ? `Desks: ${waiting}` : 'Desks in step', about: `In step${others}, ${last}.` };
}

/** Settings, Tech desks: start a group, join one, see what wasn't used, leave. */
export function DeskSettings({ stamp }: { stamp: number }) {
  const [round, setRound] = useState(0);
  const d = useLatest(desks, [stamp, round]);
  const [said, setSaid] = useState<{ text: string; bad: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState<'' | 'start' | 'join' | 'leave'>('');
  const [start, setStart] = useState({ name: 'Tech desks', share: '', words: '' });
  const [join, setJoin] = useState({ link: '', words: '', sure: false });
  if (!d) return null;
  const run = (p: Promise<{ text?: string; error?: string }>, after?: () => void) => {
    setBusy(true); setSaid(null);
    p.then((r) => { setSaid({ text: r.error ?? r.text ?? '', bad: !!r.error }); if (!r.error) { after?.(); setOpen(''); } setRound((n) => n + 1); })
      .catch((e: unknown) => setSaid({ text: String(e), bad: true })).finally(() => setBusy(false));
  };
  if (d.office) return <p>A front office can't be a tech desk.</p>;
  const ready = d.google && d.drive;
  return (
    <section aria-label="Tech desks" className="desks">
      <p>
        Two or more back-office computers keep one set of records. No computer has to stay on: they share through a folder in the ATS-Next drive, every minute or so.
        <Hint>Each desk sends up what it did, encrypted with the group's passphrase, and does what the others did, in the order it reached the folder. When two desks change the same thing, the first to reach the folder wins, and the other desk is told what wasn't used. Settings stay each desk's own. Only the desk that did something tells Google, Jamf and SolarWinds.</Hint>
      </p>
      {said && <p className={said.bad ? 'refused' : 'told'} role={said.bad ? 'alert' : 'status'}>{said.text}</p>}
      {d.practice && <p>This copy (made-up records, or started without links) can't be a tech desk.</p>}
      {!d.practice && !ready && <p className="refused">Sign in to Google in Connections first, and tick Drive on Google's page.</p>}
      {d.on ? <>
        <dl className="facts">
          <dt>Group folder</dt><dd><a href={`https://drive.google.com/drive/folders/${d.folder}`} target="_blank" rel="noreferrer">Open in Drive</a></dd>
          <dt>Last synced</dt><dd>{d.syncedAt ? when(d.syncedAt) : 'not yet'}{d.desks > 1 && `, ${d.desks} desks`}</dd>
          <dt>Waiting to go up</dt><dd>{d.waiting === 0 ? 'nothing' : `${d.waiting} ${d.waiting === 1 ? 'change' : 'changes'}`}</dd>
          {d.sheets > 0 && <><dt>Front office Sheets</dt><dd>{d.turns === 0 ? 'another desk has them' : d.turns === d.sheets ? `this desk has ${d.sheets === 1 ? 'it' : `all ${d.sheets}`}` : `this desk has ${d.turns} of ${d.sheets}`}
            <Hint>One desk at a time keeps each school's Sheet up to date. When that desk is off for 10 minutes, another desk that is on takes its turn, and the front office gets IT's records afresh.</Hint></dd></>}
        </dl>
        {d.sheets > 0 && !d.sheetsAllowed && <p className="told">This desk can't take a turn with the front office Sheets until Google Sheets is allowed here: Settings, Connections, Allow Google Sheets.</p>}
        {d.problem && <p className={d.offline ? 'told' : 'refused'} role="alert">{d.problem}</p>}
        {d.notUsed.length > 0 && <div className="not-used" role="alert">
          <h3>Not used: another desk got there first</h3>
          <ul>{d.notUsed.map((n) => <li key={n.id}><b>{n.what}</b> <small>{when(n.at)}, {n.by}</small><br />{n.why}</li>)}</ul>
          <p>Look at the device or student now, and do it again if it is still needed.</p>
          <div><button disabled={busy} onClick={() => run(deskDo('seen'))}>Got it</button></div>
        </div>}
        <div className="pick">
          <button disabled={busy} onClick={() => run(deskDo('sync'))}>Sync now</button>
          <button disabled={busy} className="risky" onClick={() => setOpen(open === 'leave' ? '' : 'leave')}>Leave the group...</button>
        </div>
        {open === 'leave' && <div className="ask-inline">
          <p>This desk stops sharing. Its records stay as they are now, and the other desks carry on without it.{d.waiting > 0 && ` ${d.waiting} ${d.waiting === 1 ? 'change' : 'changes'} done here haven't gone up yet and never will.`}</p>
          <button disabled={busy} onClick={() => setOpen('')}>Keep sharing</button> <button disabled={busy} className="risky" onClick={() => run(deskDo('leave'))}>Leave</button>
        </div>}
      </> : !d.practice && <>
        <div className="pick">
          <button disabled={busy || !ready} onClick={() => setOpen(open === 'start' ? '' : 'start')}>Start a group with this desk...</button>
          <button disabled={busy || !ready} onClick={() => setOpen(open === 'join' ? '' : 'join')}>Join a group...</button>
        </div>
        {open === 'start' && <form className="ask-inline" onSubmit={(e) => { e.preventDefault(); run(deskStart(start.name, start.share, start.words), () => setStart({ ...start, words: '' })); }}>
          <p>This desk's records become the group's. A folder with limited access is made in the ATS-Next drive.</p>
          <label>Folder name <input value={start.name} onChange={(e) => setStart({ ...start, name: e.target.value })} /></label>
          <label>Share with <input placeholder="other techs' Google accounts, separated by commas" value={start.share} onChange={(e) => setStart({ ...start, share: e.target.value })} /></label>
          <label>Passphrase <input type="password" autoComplete="new-password" placeholder="a few words, at least 8 characters" value={start.words} onChange={(e) => setStart({ ...start, words: e.target.value })} /></label>
          <p><small>Every desk types the same passphrase. It isn't kept anywhere: write it down somewhere safe.</small></p>
          <button type="button" disabled={busy} onClick={() => setOpen('')}>Cancel</button> <button className="main" disabled={busy || start.words.trim().length < 8 || !start.name.trim()}>Start the group</button>
        </form>}
        {open === 'join' && <form className="ask-inline" onSubmit={(e) => { e.preventDefault(); run(deskJoin(join.link, join.words), () => setJoin({ link: '', words: '', sure: false })); }}>
          <p>This desk's records are replaced by the group's. A backup is made first, under Records, Backups.</p>
          <label>Folder link <input placeholder="https://drive.google.com/drive/folders/..." value={join.link} onChange={(e) => setJoin({ ...join, link: e.target.value })} /></label>
          <label>Passphrase <input type="password" autoComplete="off" value={join.words} onChange={(e) => setJoin({ ...join, words: e.target.value })} /></label>
          <label className="check"><input type="checkbox" checked={join.sure} onChange={(e) => setJoin({ ...join, sure: e.target.checked })} /> Replace this desk's records with the group's</label>
          <button type="button" disabled={busy} onClick={() => setOpen('')}>Cancel</button> <button className="main" disabled={busy || !join.sure || !join.link.trim() || join.words.trim().length < 8}>Join</button>
        </form>}
      </>}
    </section>
  );
}
