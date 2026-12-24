import { useEffect, useMemo, useState } from 'react';
import { adhocDelete, adhocRun, adhocSave, copyRefresh, localTime, problem, type AdhocFilter, type AdhocInfo, type AdhocSpec, type ReportTable } from './api';
import { ReportResult } from './Reports';

const opText: Record<string, string> = {
  is: 'is', isnt: "isn't", has: 'has', hasnt: "doesn't have", empty: 'is empty', filled: "isn't empty",
  before: 'is before or less than', after: 'is after or more than', older: 'is more than … days ago', newer: 'is within the last … days',
};
const noValue = ['empty', 'filled'];
const start: AdhocSpec = { from: 'ats', columns: ['ats.asset', 'ats.serial', 'ats.type', 'ats.status', 'ats.holder', 'ats.school'], filters: [] };

/** Ad hoc report: pick what it starts from, its columns and filters. ATS beside the saved copies of Jamf, Google and SolarWinds. */
export function Adhoc({ info, saved, everywhere, onSaved, stamp, open, onOpen, focusScan, toBatch }: {
  info: AdhocInfo; saved: AdhocInfo['saved'][number] | null; everywhere: boolean; onSaved: (id: number) => void;
  stamp: number; open: string | null; onOpen: (key: string) => void; focusScan: () => void; toBatch: (keys: string[]) => void;
}) {
  const [spec, setSpec] = useState<AdhocSpec>(saved?.spec ?? start);
  const [name, setName] = useState(saved?.name ?? '');
  const [table, setTable] = useState<ReportTable | null>(null);
  const [said, setSaid] = useState('');
  const [busy, setBusy] = useState('');
  const [round, setRound] = useState(0);
  const field = useMemo(() => new Map(info.fields.map((f) => [f.key, f])), [info]);
  const sourceOf = (key: string) => info.sources.find((s) => s.key === key);
  // Each change runs it again, a moment after the last.
  useEffect(() => {
    let current = true;
    const t = setTimeout(() => adhocRun(spec, everywhere, saved?.name ?? '').then((r) => { if (!current) return; if (r.error) { setSaid(r.error); setTable(null); } else { setSaid(''); setTable(r); } }).catch(problem), 250);
    return () => { current = false; clearTimeout(t); };
  }, [spec, everywhere, stamp, round]);
  const set = (change: Partial<AdhocSpec>) => setSpec((s) => ({ ...s, ...change }));
  const setFilter = (i: number, change: Partial<AdhocFilter>) => set({ filters: spec.filters.map((f, n) => (n === i ? { ...f, ...change } : f)) });
  const used = [...new Set([spec.from, ...[...spec.columns, ...spec.filters.map((f) => f.field)].map((k) => field.get(k)?.source ?? 'ats')])].filter((s) => s !== 'ats');
  const refresh = (source: string) => { setBusy(source); setSaid(''); copyRefresh(source).then((r) => { setSaid(r.error ?? r.text ?? ''); setRound((n) => n + 1); }).catch(problem).finally(() => setBusy('')); };
  const save = () => adhocSave(name, spec).then((r) => { setSaid(r.error ?? r.text ?? ''); if (r.id) onSaved(r.id); }).catch(problem);
  const remove = () => { if (saved && window.confirm(`Delete the saved report "${saved.name}"? The records aren't touched.`)) adhocDelete(saved.id).then(() => onSaved(0)).catch(problem); };
  const options = (pick: (key: string) => boolean) => info.sources.map((s) => (
    <optgroup key={s.key} label={s.text}>{info.fields.filter((f) => f.source === s.key && pick(f.key)).map((f) => <option key={f.key} value={f.key}>{f.text}</option>)}</optgroup>
  ));
  return (
    <div className="report adhoc">
      <div className="tools"><div><h2>{saved?.name ?? 'New ad hoc report'}</h2><p>Each row is a device from the list it starts from. The others are matched to it by serial (SolarWinds by asset ID when the serial isn't there). Jamf, Google and SolarWinds come from saved copies: refresh them to read them again. It changes nothing.</p></div></div>
      <div className="tools">
        <label className="field side">Start from<select value={spec.from} onChange={(e) => set({ from: e.target.value })}>{info.sources.map((s) => <option key={s.key} value={s.key}>{s.key === 'ats' ? 'ATS devices' : `${s.text} copy`}</option>)}</select></label>
        <label className="field side">Add a column<select value="" onChange={(e) => { if (e.target.value) set({ columns: [...spec.columns, e.target.value] }); }}><option value="">Pick one…</option>{options((k) => !spec.columns.includes(k))}</select></label>
      </div>
      <div className="tools adhoc-columns" aria-label="Columns">
        {spec.columns.map((k, i) => (
          <span key={k} className="adhoc-chip">
            {i > 0 && <button aria-label={`Move ${field.get(k)?.text} earlier`} onClick={() => set({ columns: spec.columns.map((c, n) => (n === i - 1 ? k : n === i ? spec.columns[i - 1] : c)) })}>‹</button>}
            {field.get(k)?.text ?? k}
            <button aria-label={`Remove ${field.get(k)?.text}`} onClick={() => set({ columns: spec.columns.filter((c) => c !== k) })}>×</button>
          </span>
        ))}
      </div>
      <div className="adhoc-filters">
        {spec.filters.map((f, i) => (
          <div key={i} className="tools">
            <span>{i === 0 ? 'Only where' : 'and'}</span>
            <select aria-label={`Filter ${i + 1} column`} value={f.field} onChange={(e) => setFilter(i, { field: e.target.value })}>{options(() => true)}</select>
            <select aria-label={`Filter ${i + 1} test`} value={f.op} onChange={(e) => setFilter(i, { op: e.target.value })}>{info.ops.map((o) => <option key={o} value={o}>{opText[o] ?? o}</option>)}</select>
            {!noValue.includes(f.op) && <input aria-label={`Filter ${i + 1} value`} value={f.value} placeholder={f.op === 'older' || f.op === 'newer' ? 'days' : field.get(f.field)?.kind === 'time' || field.get(f.field)?.kind === 'date' ? 'yyyy-mm-dd' : ''} onChange={(e) => setFilter(i, { value: e.target.value })} />}
            <button aria-label={`Remove filter ${i + 1}`} onClick={() => set({ filters: spec.filters.filter((_, n) => n !== i) })}>×</button>
          </div>
        ))}
        <div className="tools"><button onClick={() => set({ filters: [...spec.filters, { field: spec.columns[0] ?? 'ats.asset', op: 'is', value: '' }] })}>Add a filter</button></div>
      </div>
      {used.length > 0 && (
        <div className="tools">
          {used.map((k) => { const s = sourceOf(k); return s && (
            <span key={k}>{s.text} copy: {s.at ? `read ${localTime(s.at)}` : 'never read'} <button disabled={!!busy || !s.linked} title={s.linked ? '' : `Sign in to ${s.text} in Settings, Connections`} onClick={() => refresh(k)}>{busy === k ? 'Reading…' : `Refresh from ${s.text}`}</button></span>
          ); })}
        </div>
      )}
      <div className="tools">
        <label className="field side">Name<input value={name} maxLength={80} onChange={(e) => setName(e.target.value)} /></label>
        <button disabled={!name.trim()} onClick={save}>{saved && name.trim().toLowerCase() === saved.name.toLowerCase() ? 'Save changes' : 'Save as a report'}</button>
        {saved && <button className="danger" onClick={remove}>Delete saved report</button>}
        {said && <p role="status">{said}</p>}
      </div>
      {table && <ReportResult table={table} about="" {...{ stamp, open, onOpen, focusScan, toBatch }} />}
    </div>
  );
}
