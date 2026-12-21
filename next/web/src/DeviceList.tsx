import { useEffect, useMemo, useRef, useState } from 'react';
import { localTime, type Row, type State } from './api';

const height = 34;
type Column = 'order' | 'asset' | 'serial' | 'status' | 'who' | 'type' | 'building' | 'tagged';
const allColumns: { id: Column; text: string }[] = [
  { id: 'asset', text: 'Asset ID' }, { id: 'serial', text: 'Serial' }, { id: 'status', text: 'Status' }, { id: 'who', text: 'Issued to' },
  { id: 'type', text: 'Type' }, { id: 'building', text: 'School' }, { id: 'tagged', text: 'Tagged' },
];
const statuses = ['Assigned', 'Available', 'In cart', 'On loan', 'Loaner', 'Not collected', 'Broken', 'In repair', 'Missing', 'Stolen', 'Lost', 'Check import', 'Decommissioned'];
const free = (r: Row) => r.key[0] === 'a';
const byOrder = (a: Row, b: Row) => (a.order ?? Infinity) - (b.order ?? Infinity) || a.asset.localeCompare(b.asset, 'en', { numeric: true });
const compare = (a: string, b: string) => (a === '') !== (b === '') ? (a === '' ? 1 : -1) : a.localeCompare(b, 'en', { numeric: true, sensitivity: 'base' });

/** The views to pick from: what each is called, and what is in it. */
const views: Record<string, (r: Row) => boolean> = {
  'All devices': (r) => !free(r),
  ...Object.fromEntries(statuses.map((s) => [s, (r: Row) => r.status === s])),
  Exception: (r) => r.flag,
  'Needs a label': (r) => r.label,
  'Asset IDs left': free,
};

export function DeviceList({ rows, state, open, onOpen, focusScan }: { rows: Row[]; state: State; open: string | null; onOpen: (key: string) => void; focusScan: () => void }) {
  const [view, setView] = useState('All devices');
  const [find, setFind] = useState('');
  const [sort, setSort] = useState<{ by: Column; down: boolean }>({ by: 'order', down: false });
  const [top, setTop] = useState(0);
  const [tall, setTall] = useState(400);
  const frame = useRef<HTMLDivElement>(null);
  const tagging = state.mode === 'Tag';

  // Tagging works down the list of asset IDs, so that is what it shows.
  useEffect(() => { setView(tagging ? 'Asset IDs left' : 'All devices'); setFind(''); }, [tagging]);

  const counts = useMemo(() => {
    const n: Record<string, number> = {};
    for (const name of Object.keys(views)) n[name] = 0;
    for (const r of rows) {
      if (free(r)) n['Asset IDs left']++; else { n['All devices']++; n[r.status] = (n[r.status] ?? 0) + 1; }
      if (r.flag) n.Exception++;
      if (r.label) n['Needs a label']++;
    }
    return n;
  }, [rows]);

  const shown = useMemo(() => {
    const q = find.trim().toLowerCase();
    const list = rows.filter((r) => views[view](r) && (!q || `${r.asset}\n${r.serial}\n${r.who}\n${r.status}`.toLowerCase().includes(q)));
    const { by, down } = sort;
    list.sort(by === 'order' ? byOrder : (a, b) => compare(a[by] as string, b[by] as string) || byOrder(a, b));
    return down ? list.reverse() : list;
  }, [rows, view, find, sort]);

  useEffect(() => {
    const el = frame.current!;
    const watch = new ResizeObserver(() => setTall(el.clientHeight));
    watch.observe(el);
    return () => watch.disconnect();
  }, []);

  // The device just scanned comes into view.
  const banner = state.banner.id, select = state.select;
  useEffect(() => {
    const i = shown.findIndex((r) => r.key === select), el = frame.current;
    if (i < 0 || !el) return;
    const y = i * height, room = el.clientHeight - height * 2;
    if (y < el.scrollTop || y > el.scrollTop + room) el.scrollTop = Math.max(0, y - room / 2);
    // Only for a new scan: not while somebody searches or sorts.
  }, [banner, select]);

  // No schools in the records: no column for them.
  const schools = useMemo(() => rows.some((r) => r.building), [rows]);
  const columns = allColumns.filter((c) => schools || c.id !== 'building');
  const from = Math.max(0, Math.floor(top / height) - 8), to = Math.min(shown.length, Math.ceil((top + tall) / height) + 8);
  const next = tagging ? `a${state.nextId}` : state.mode === 'HandOut' ? state.nextFree?.key : undefined;
  const chips = Object.keys(views).filter((v) => counts[v] > 0 || v === 'All devices' || v === view);

  return (
    <section className="list" aria-label="Devices">
      <div className="tools">
        <input
          type="search" placeholder="Find an asset ID, serial or name" aria-label="Find in the list" value={find} onChange={(e) => { setFind(e.target.value); frame.current!.scrollTop = 0; }}
          onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); focusScan(); } else if (e.key === 'Escape') { e.preventDefault(); setFind(''); focusScan(); } }}
        />
        <div className="chips">
          {chips.map((v) => <button key={v} aria-pressed={v === view} onClick={() => { setView(v); frame.current!.scrollTop = 0; focusScan(); }}>{statuses.includes(v) && <i className={dot(v)} />}{v}<b>{counts[v].toLocaleString('en')}</b></button>)}
        </div>
        <p className={state.idsLow ? 'low' : ''}>{state.nextId ? <>Next ID <span className="tag">{state.nextId}</span></> : 'No asset IDs left'}{state.idsLow && state.nextId && `, only ${state.idsLeft} left`}</p>
      </div>
      <div className="frame" ref={frame} onScroll={(e) => setTop(e.currentTarget.scrollTop)}>
        <table>
          <thead><tr>{columns.map((c) => (
            <th key={c.id} className={c.id} aria-sort={sort.by === c.id ? (sort.down ? 'descending' : 'ascending') : undefined}>
              <button onClick={() => { setSort(sort.by !== c.id ? { by: c.id, down: false } : sort.down ? { by: 'order', down: false } : { by: c.id, down: true }); focusScan(); }}>{c.text}</button>
            </th>
          ))}</tr></thead>
          <tbody>
            {from > 0 && <tr style={{ height: from * height }} aria-hidden="true"><td colSpan={columns.length} /></tr>}
            {shown.slice(from, to).map((r) => (
              <tr key={r.key} className={[tint(r), r.key === next ? 'next' : '', r.key === select ? 'selected' : '', r.key === open ? 'open' : ''].join(' ')} onClick={() => { if (!free(r)) onOpen(r.key); }}>
                <td className="asset tag">{free(r) ? r.asset : <button onClick={() => onOpen(r.key)}>{r.asset}</button>}</td>
                <td className="serial tag">{r.serial}</td>
                <td className="status"><i className={dot(r.status)} />{r.status}{r.label && <em>No label</em>}{r.key === next && <em>Next</em>}</td>
                <td className="who" title={r.who}>{r.who}</td>
                <td className="type">{r.type}</td>{schools && <td className="building">{r.building}</td>}<td className="tagged">{r.tagged && localTime(r.tagged, true)}</td>
              </tr>
            ))}
            {to < shown.length && <tr style={{ height: (shown.length - to) * height }} aria-hidden="true"><td colSpan={columns.length} /></tr>}
          </tbody>
        </table>
        {shown.length === 0 && <p className="none">{find ? <>Nothing matches "{find}" in {view}. <button onClick={() => { setFind(''); focusScan(); }}>Clear the search</button></> : 'Nothing here.'}</p>}
      </div>
    </section>
  );
}

/** ATS's marks: green with somebody, yellow ready, red not collected, black out of service. */
export function dot(status: string): string {
  return `dot ${({ Assigned: 'green', 'On loan': 'green', Available: 'yellow', Loaner: 'yellow', 'In cart': 'violet', 'Check import': 'violet', 'Not collected': 'red', Missing: 'red', Stolen: 'red', Lost: 'red', Broken: 'black', 'In repair': 'black', Decommissioned: 'black' } as Record<string, string>)[status] ?? 'grey'}`;
}

function tint(r: Row): string {
  if (r.flag) return 'flag';
  return ({ Broken: 'amber', 'In repair': 'amber', Stolen: 'amber', Lost: 'amber', Missing: 'amber', 'Not collected': 'teal', 'Check import': 'lavender', Decommissioned: 'retired' } as Record<string, string>)[r.status] ?? '';
}
