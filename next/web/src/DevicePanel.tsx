import { useEffect, useState } from 'react';
import { detail, localTime, type Detail } from './api';
import type { Send } from './App';
import { dot } from './DeviceList';

/** One device: what it is now, what can be done with it, and everything that happened to it. */
export function DevicePanel({ id, stamp, locked, send, onClose }: { id: string; stamp: number; locked: boolean; send: Send; onClose: () => void }) {
  const [d, setD] = useState<Detail | null>(null);
  useEffect(() => {
    let current = true;
    detail(id.slice(1)).then((x) => { if (current) setD(x); }).catch(() => {});
    return () => { current = false; };
  }, [id, stamp]);
  if (!d || `d${d.id}` !== id) return <aside className="panel" />;
  return (
    <aside className="panel" aria-label={`Device ${d.row.asset || d.row.serial}`}>
      <div className="head">
        <div><h2 className="tag">{d.row.asset || 'No asset tag'}</h2><p className="tag">{d.row.serial}</p></div>
        <button onClick={onClose} aria-label="Close this device">Close</button>
      </div>
      <p className="now"><i className={dot(d.row.status)} />{d.row.status}</p>
      {d.holder && <p>{d.holder.loan ? 'Lent to' : 'With'} <b>{d.holder.name}</b> <span className="tag">{d.holder.id}</span><br /><small>since {localTime(d.holder.since)}{d.holder.loan && `, ${d.holder.due}`}</small></p>}
      {d.condition && <p>{d.condition}{d.conditionAt && <><br /><small>since {localTime(d.conditionAt)}</small></>}</p>}
      {d.flag && <p className="flagged">{d.flag}</p>}
      {d.label && <p className="needs">No label printed yet. Labels aren't in the new version yet.</p>}
      <div className="buttons">
        {d.actions.map((a) => <button key={a.name} className={a.main ? 'main' : ''} disabled={locked} onClick={() => { void send('do', { device: d.id, action: a.name }); document.getElementById('scan')?.focus(); }}>{a.text}</button>)}
      </div>
      <dl>
        <dt>Type</dt><dd>{d.row.type}{d.loaner && ', loaner'}</dd>
        {d.row.building && <><dt>School</dt><dd>{d.row.building}</dd></>}
        {d.cart && <><dt>Cart</dt><dd>{d.cart}</dd></>}
        {d.row.tagged && <><dt>Tagged</dt><dd>{localTime(d.row.tagged)}</dd></>}
      </dl>
      <h3>History</h3>
      <ol>
        {d.timeline.map((t, i) => <li key={i} className={t.undone ? 'undone' : ''}><span>{t.text}{t.undone && <em> (undone)</em>}</span>{t.note && <q>{t.note}</q>}<small>{localTime(t.at)}{t.by && `, ${t.by}`}</small></li>)}
        {d.timeline.length === 0 && <li>Nothing recorded yet.</li>}
      </ol>
    </aside>
  );
}
