import { GridSheet, saveCsv, usePaper, type Grid } from './paper';
import { openRowMenu, rowMenuKey } from './RowMenu';

// Made once: localeCompare with options builds a collator on every call, which is slow over long lists.
const collator = new Intl.Collator('en', { numeric: true, sensitivity: 'base' });
import { createContext, Fragment, useContext, useEffect, useMemo, useRef, useState, useSyncExternalStore, type KeyboardEvent, type ReactNode } from 'react';

const height = 34;

/**
 * In the Jobs layout a job's list can be tiles instead of rows: one card per row, with the search and filters on top
 * as before. Each tech picks Tiles or Rows per job (Layouts.tsx keeps it). Outside Jobs there is no switch: rows.
 */
export const TilesContext = createContext<{ on: boolean; set: (on: boolean) => void } | null>(null);
/** Tiles drawn at a time; Show more adds as many again. */
const tileStep = 200;
/** What a tile leads with, in this order of the list's columns; then the first one that isn't a tick box. */
const leads = ['asset', 'name', 'code'];

/**
 * In a narrow window these columns are left out of the lists (a file and a printout still have them). Left out, not
 * hidden with CSS: a hidden column keeps its place in the table, and the rest don't widen into it.
 */
const wideOnly = ['building', 'tagged'];
/** Whether the window matches a CSS media query, kept up to date as it is resized. */
export function useMedia(query: string): boolean {
  return useSyncExternalStore((changed) => { const m = matchMedia(query); m.addEventListener('change', changed); return () => m.removeEventListener('change', changed); }, () => matchMedia(query).matches);
}
const useNarrow = () => useMedia('(max-width: 1240px)');

export interface Column<T> {
  id: string; text: string; width?: string;
  /** What it sorts by, and what it shows unless there is a cell. */
  value: (row: T) => string | number;
  cell?: (row: T) => ReactNode;
  mono?: boolean;
  /** What a file or a printout says, when it isn't the value. */
  plain?: (row: T) => string;
  /** Nothing in any row: only a file has it. */
  empty?: boolean;
}

/** Empty ones go last; IDs with numbers in them go in number order. */
const compare = (a: string | number, b: string | number) =>
  typeof a === 'number' && typeof b === 'number' ? a - b : (a === '') !== (b === '') ? (a === '' ? 1 : -1) : collator.compare(String(a), String(b));

/** A long list, of which only the rows in sight are drawn. Rows come in their own order; a heading sorts them. */
export function Table<T extends { key: string }>({ rows, columns: given, tint, select, stamp, open, onOpen, focusScan, none, title, about, toBatch, rowsOnly }: {
  title: string; about?: string; rows: T[]; columns: Column<T>[]; tint: (row: T) => string; select: string; stamp: number; open: string | null; onOpen: (row: T) => void; focusScan: () => void; none: ReactNode;
  /** For a list of devices: puts what is listed on the Batch list, in this order. */
  toBatch?: (rows: T[]) => void;
  /** Always rows, even in Jobs (a report is a table). */
  rowsOnly?: boolean;
}) {
  const choice = useContext(TilesContext), tiles = !rowsOnly && !!choice?.on;
  const [limit, setLimit] = useState(tileStep);
  const [sort, setSort] = useState<{ by: string; down: boolean } | null>(null);
  const [top, setTop] = useState(0);
  const [tall, setTall] = useState(400);
  const frame = useRef<HTMLDivElement>(null);

  const by = sort && given.find((c) => c.id === sort.by);
  const shown = useMemo(() => {
    if (!by) return rows;
    const list = rows.map((r, i) => ({ r, i, v: by.value(r) })).sort((a, b) => compare(a.v, b.v) || a.i - b.i).map((x) => x.r);
    return sort.down ? list.reverse() : list;
  }, [rows, sort?.by, sort?.down]);

  useEffect(() => {
    const el = frame.current!;
    const watch = new ResizeObserver(() => setTall(el.clientHeight));
    watch.observe(el);
    return () => watch.disconnect();
  }, []);
  // Another search or view: from the top.
  useEffect(() => { const el = frame.current!; if (tiles) { setLimit(tileStep); return; } if (el.scrollTop > rows.length * height) el.scrollTop = 0; }, [rows.length]);   // eslint-disable-line react-hooks/exhaustive-deps

  // The device just scanned comes into view. Only for a new scan: not while somebody searches or sorts.
  useEffect(() => {
    const i = shown.findIndex((r) => r.key === select), el = frame.current;
    if (i < 0 || !el) return;
    if (tiles) {
      if (i >= limit) setLimit(i + tileStep);
      requestAnimationFrame(() => el.querySelector(`[data-key="${CSS.escape(select)}"]`)?.scrollIntoView({ block: 'nearest' }));
      return;
    }
    const y = i * height, room = el.clientHeight - height * 2;
    if (y < el.scrollTop || y > el.scrollTop + room) el.scrollTop = Math.max(0, y - room / 2);
  }, [stamp, select]);

  const show = usePaper(), narrow = useNarrow(), printable = given.filter((c) => !c.empty), columns = narrow ? printable.filter((c) => !wideOnly.includes(c.id)) : printable;
  const grid = (from: Column<T>[]): Grid => ({ title, about, columns: from.map((c) => c.text), rows: shown.map((r) => from.map((c) => c.plain?.(r) ?? String(c.value(r)))) });
  const from = Math.max(0, Math.floor(top / height) - 8), to = Math.min(shown.length, Math.ceil((top + tall) / height) + 8);
  const keys = (r: T) => (e: KeyboardEvent<HTMLElement>) => {
    if (e.key === 'Enter') { e.preventDefault(); onOpen(r); return; }
    // The menu key, or Shift+F10: the same menu, under the row.
    const k = (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10')) && rowMenuKey(r);
    if (k) { e.preventDefault(); const b = e.currentTarget.getBoundingClientRect(); openRowMenu(k, b.left + 24, b.bottom); }
  };
  const menu = (r: T) => (e: React.MouseEvent) => { const k = rowMenuKey(r); if (!k) return; e.preventDefault(); openRowMenu(k, e.clientX, e.clientY); };
  const cell = (c: Column<T>, r: T) => (c.cell ? c.cell(r) : c.value(r));
  const foot = (
    <div className="foot"><span>{shown.length.toLocaleString('en')} listed</span>{choice && !rowsOnly && !tiles && <button onClick={() => { choice.set(true); focusScan(); }}>Show as tiles</button>}{toBatch && <button disabled={!shown.length} onClick={() => toBatch(shown)}>Put these in Batch</button>}<button disabled={!shown.length} onClick={() => { saveCsv(grid(given)); focusScan(); }}>Save as CSV</button><button disabled={!shown.length} onClick={() => show(<GridSheet grid={grid(printable)} />)}>Print</button></div>
  );

  if (tiles) {
    const tick = columns.find((c) => c.id === 'ticked');
    const lead = columns.find((c) => leads.includes(c.id)) ?? columns.find((c) => c !== tick) ?? columns[0];
    const status = columns.find((c) => (c.id === 'status' || c.id === 'state') && c !== lead);
    const rest = columns.filter((c) => c !== lead && c !== tick && c !== status);
    return (
      <>
      <div className="tilebar">
        <label>Sort by <select value={sort?.by ?? ''} onChange={(e) => setSort(e.target.value ? { by: e.target.value, down: sort?.down ?? false } : null)}>
          <option value="">As listed</option>{columns.filter((c) => c !== tick).map((c) => <option key={c.id} value={c.id}>{c.text}</option>)}
        </select></label>
        {sort && <button onClick={() => setSort({ ...sort, down: !sort.down })} aria-label={sort.down ? 'Sorted high to low: sort low to high' : 'Sorted low to high: sort high to low'}>{sort.down ? '▼ High to low' : '▲ Low to high'}</button>}
        <button className="asrows" onClick={() => { choice!.set(false); focusScan(); }}>Show as rows</button>
      </div>
      <div className="frame" ref={frame}>
        <div className="tilegrid" role="list" aria-label={title}>
          {shown.slice(0, limit).map((r) => (
            <div key={r.key} data-key={r.key} role="listitem" className={['rowtile', tint(r), r.key === select ? 'selected' : '', r.key === open ? 'open' : ''].join(' ')} tabIndex={0}
              onClick={() => onOpen(r)} onContextMenu={menu(r)} onKeyDown={keys(r)}>
              <div className="head"><b className={lead.mono ? 'tag' : ''}>{cell(lead, r)}</b>{tick && cell(tick, r)}</div>
              {status && String(status.value(r)) !== '' && <div className="state">{cell(status, r)}</div>}
              <dl>{rest.filter((c) => String(c.value(r)) !== '').slice(0, 5).map((c) => <Fragment key={c.id}><dt>{c.text}</dt><dd className={c.mono ? 'tag' : ''}>{cell(c, r)}</dd></Fragment>)}</dl>
            </div>
          ))}
          {shown.length > limit && <button className="more" onClick={() => setLimit(limit + tileStep)}>Show {Math.min(tileStep, shown.length - limit).toLocaleString('en')} more ({(shown.length - limit).toLocaleString('en')} not shown yet)</button>}
        </div>
        {shown.length === 0 && <div className="none">{none}</div>}
      </div>
      {foot}
      </>
    );
  }
  return (
    <>
    <div className="frame" ref={frame} onScroll={(e) => setTop(e.currentTarget.scrollTop)}>
      <table>
        <thead><tr>{columns.map((c) => (
          <th key={c.id} className={c.id} style={{ width: c.width }} aria-sort={sort?.by === c.id ? (sort.down ? 'descending' : 'ascending') : undefined}>
            <button onClick={() => { setSort(sort?.by !== c.id ? { by: c.id, down: false } : sort.down ? null : { by: c.id, down: true }); focusScan(); }}>{c.text}</button>
          </th>
        ))}</tr></thead>
        <tbody>
          {from > 0 && <tr style={{ height: from * height }} aria-hidden="true"><td colSpan={columns.length} /></tr>}
          {shown.slice(from, to).map((r) => (
            <tr key={r.key} className={[tint(r), r.key === select ? 'selected' : '', r.key === open ? 'open' : ''].join(' ')} tabIndex={0} onClick={() => onOpen(r)}
              onContextMenu={menu(r)} onKeyDown={keys(r)}>
              {columns.map((c) => <td key={c.id} className={`${c.id} ${c.mono ? 'tag' : ''}`} title={c.cell ? undefined : String(c.value(r))}>{c.cell ? c.cell(r) : c.value(r)}</td>)}
            </tr>
          ))}
          {to < shown.length && <tr style={{ height: (shown.length - to) * height }} aria-hidden="true"><td colSpan={columns.length} /></tr>}
        </tbody>
      </table>
      {shown.length === 0 && <div className="none">{none}</div>}
    </div>
    {foot}
    </>
  );
}

/** The box to search in, over any of the lists. */
export function Find({ value, set, focusScan, hint }: { value: string; set: (v: string) => void; focusScan: () => void; hint: string }) {
  return (
    <input
      type="search" placeholder={hint} aria-label="Find in the list" value={value} onChange={(e) => set(e.target.value)}
      onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); focusScan(); } else if (e.key === 'Escape') { e.preventDefault(); set(''); focusScan(); } }}
    />
  );
}

export function Chips({ from, counts, value, set, mark }: { from: string[]; counts: Record<string, number>; value: string; set: (v: string) => void; mark?: (v: string) => string | undefined }) {
  return (
    <div className="chips">
      {from.map((v) => <button key={v} aria-pressed={v === value} onClick={() => set(v)}>{mark?.(v) && <i className={mark(v)} />}{v}<b>{(counts[v] ?? 0).toLocaleString('en')}</b></button>)}
    </div>
  );
}

/**
 * One Filter button in place of a row of chips: it shows the filter that is on and its count, and opens a menu of
 * the choices, each with its count. Esc or a click elsewhere closes it; the arrow keys move through it.
 */
export function FilterMenu({ from, counts, value, set, mark }: { from: string[]; counts: Record<string, number>; value: string; set: (v: string) => void; mark?: (v: string) => string | undefined }) {
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const button = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (!open) return;
    box.current?.querySelector<HTMLElement>('[aria-checked=true]')?.focus();
    const away = (e: MouseEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    document.addEventListener('mousedown', away);
    return () => document.removeEventListener('mousedown', away);
  }, [open]);
  const close = () => { setOpen(false); button.current?.focus(); };
  const keys = (e: React.KeyboardEvent) => {
    if (!open) return;
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); return; }
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp') return;
    e.preventDefault();
    const items = [...(box.current?.querySelectorAll<HTMLElement>('[role=menuitemradio]') ?? [])];
    const at = items.indexOf(document.activeElement as HTMLElement);
    items[(at + (e.key === 'ArrowDown' ? 1 : items.length - 1)) % items.length]?.focus();
  };
  const count = (v: string) => (counts[v] ?? 0).toLocaleString('en');
  return (
    <div className="filter" ref={box} onKeyDown={keys} onBlur={(e) => { if (open && !box.current?.contains(e.relatedTarget as Node)) setOpen(false); }}>
      <button ref={button} className={`filter-button${value === from[0] ? '' : ' on'}`} aria-haspopup="menu" aria-expanded={open} onClick={() => setOpen(!open)}>
        <span>Filter:</span>{mark?.(value) && <i className={mark(value)} />}{value}<b>{count(value)}</b><span aria-hidden="true" className="caret">▾</span>
      </button>
      {open && (
        <div role="menu" aria-label="Filter" className="filter-menu">
          {from.map((v) => <button key={v} role="menuitemradio" aria-checked={v === value} onClick={() => { close(); set(v); }}>{mark?.(v) ? <i className={mark(v)} /> : <i className="dot" style={{ visibility: 'hidden' }} />}<span>{v}</span><b>{count(v)}</b></button>)}
        </div>
      )}
    </div>
  );
}

export const Nothing = ({ find, where, clear }: { find: string; where: string; clear: () => void }) => find ? <>Nothing matches "{find}" in {where}. <button onClick={clear}>Clear the search</button></> : <>Nothing here.</>;
