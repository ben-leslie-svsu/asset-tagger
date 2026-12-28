import { useState } from 'react';
import { localTime, oldConnect, oldDo, oldStation } from './api';
import { useLatest } from './Lists';
import { Hint } from './Hint';

/** Settings, The old station: hand-outs and check-ins done here go to the old ATS through its shared Google Sheet. */
export function OldStationSettings({ stamp }: { stamp: number }) {
  const [round, setRound] = useState(0);
  const o = useLatest(oldStation, [stamp, round]);
  const [said, setSaid] = useState<{ text: string; bad: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState<'' | 'connect' | 'disconnect'>('');
  const [form, setForm] = useState({ link: '', words: '', test: false });
  if (!o) return null;
  const run = (p: Promise<{ text?: string; error?: string }>, after?: () => void) => {
    setBusy(true); setSaid(null);
    p.then((r) => { setSaid({ text: r.error ?? r.text ?? '', bad: !!r.error }); if (!r.error) { after?.(); setOpen(''); } setRound((n) => n + 1); })
      .catch((e: unknown) => setSaid({ text: String(e), bad: true })).finally(() => setBusy(false));
  };
  if (o.office) return <p>A front office doesn't send to the old station: IT's station does.</p>;
  return (
    <section aria-label="The old station" className="desks">
      <p>
        While both versions are in use, each hand-out and check-in done here goes to the old ATS, so its records keep up. It goes through the old station's shared Google Sheet, which the old station reads every few minutes.
        <Hint>ATS-Next writes the same record lines the old station would have written itself (issues, device-places and return-reasons), encrypted with the Sheet's passphrase, as one more station. The old station adds them to its files the way it adds a front office's. Only what is done here goes, from when this is connected. Loans, repairs and other changes don't go yet. Nothing comes back from the old station this way.</Hint>
      </p>
      {said && <p className={said.bad ? 'refused' : 'told'} role={said.bad ? 'alert' : 'status'}>{said.text}</p>}
      {!o.sheetsAllowed && !o.on && <p className="refused">Allow Google Sheets on this computer first: Settings, Connections.</p>}
      {o.on ? <>
        <dl className="facts">
          <dt>Sheet</dt><dd><a href={`https://docs.google.com/spreadsheets/d/${o.sheet}`} target="_blank" rel="noreferrer">the old station's shared Sheet</a></dd>
          <dt>Sends as</dt><dd>{o.name}</dd>
          <dt>Connected</dt><dd>{o.since ? localTime(o.since) : ''}</dd>
          <dt>Waiting to go</dt><dd>{o.waiting === 0 ? 'nothing' : `${o.waiting} ${o.waiting === 1 ? 'row' : 'rows'}`}</dd>
          <dt>Sent</dt><dd>{o.sent} {o.sent === 1 ? 'row' : 'rows'}{o.sentAt && `, last at ${localTime(o.sentAt)}`}</dd>
        </dl>
        {o.problem && <p className={o.offline ? 'told' : 'refused'} role="alert">{o.problem}</p>}
        <div className="pick">
          <button disabled={busy} onClick={() => run(oldDo('send'))}>Send now</button>
          <button disabled={busy} className="risky" onClick={() => setOpen(open === 'disconnect' ? '' : 'disconnect')}>Disconnect...</button>
        </div>
        {open === 'disconnect' && <div className="ask-inline">
          <p>Hand-outs and check-ins done here stop going to the old station.{o.waiting > 0 && ` ${o.waiting} ${o.waiting === 1 ? 'row that hasn\'t gone yet is' : 'rows that haven\'t gone yet are'} dropped: enter those at the old station by hand.`}</p>
          <button disabled={busy} onClick={() => setOpen('')}>Keep sending</button> <button disabled={busy} className="risky" onClick={() => run(oldDo('disconnect'))}>Disconnect</button>
        </div>}
      </> : <>
        <div className="pick">
          <button disabled={busy || !o.sheetsAllowed} onClick={() => setOpen(open === 'connect' ? '' : 'connect')}>Connect to the old station's Sheet...</button>
        </div>
        {open === 'connect' && <form className="ask-inline" onSubmit={(e) => { e.preventDefault(); run(oldConnect(form.link, form.words, form.test), () => setForm({ link: '', words: '', test: false })); }}>
          <p>The link and passphrase are the old station's: Setup, Station settings, Office and sharing. {o.account && `The Sheet has to be shared with ${o.account} as an editor.`}</p>
          <label>Sheet link <input placeholder="https://docs.google.com/spreadsheets/d/..." value={form.link} onChange={(e) => setForm({ ...form, link: e.target.value })} /></label>
          <label>Passphrase <input type="password" autoComplete="off" value={form.words} onChange={(e) => setForm({ ...form, words: e.target.value })} /></label>
          {o.practice && <>
            <p className="refused">This is a practice copy: its hand-outs are made up, and must never reach the real old station.</p>
            <label className="check"><input type="checkbox" checked={form.test} onChange={(e) => setForm({ ...form, test: e.target.checked })} /> This is a test Sheet, not the old station's real one</label>
          </>}
          <button type="button" disabled={busy} onClick={() => setOpen('')}>Cancel</button> <button className="main" disabled={busy || !form.link.trim() || form.words.length < 12 || (o.practice && !form.test)}>Connect</button>
        </form>}
      </>}
    </section>
  );
}
