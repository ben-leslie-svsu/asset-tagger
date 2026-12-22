import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';

/** What goes on paper or in a file: headings and rows of text. */
export interface Grid { title: string; about?: string; columns: string[]; rows: string[][] }

/** Shows something as it will print, over the screen. */
export const Paper = createContext<(sheet: ReactNode) => void>(() => {});
export const usePaper = () => useContext(Paper);
/** For a sheet that starts empty: whether there is anything to print yet. */
export const PrintReady = createContext<(ready: boolean) => void>(() => {});

/** A CSV a spreadsheet opens as it should: quoted, and a name that starts like a formula stays a name. */
export function toCsv(g: Grid): string {
  const cell = (v: string) => `"${(/^[=+\-@\t\r]/.test(v) ? `'${v}` : v).replaceAll('"', '""')}"`;
  return '\uFEFF' + [g.columns, ...g.rows].map((r) => r.map(cell).join(',')).join('\r\n') + '\r\n';
}

export function saveCsv(g: Grid) {
  const d = new Date(), two = (n: number) => String(n).padStart(2, '0');
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([toCsv(g)], { type: 'text/csv' }));
  a.download = `${g.title.replace(/[^\w ()-]+/g, ' ').trim()} ${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}.csv`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 10000);
}

export const GridSheet = ({ grid: g }: { grid: Grid }) => (
  <div className={`grid-sheet ${g.columns.length > 6 ? 'wide' : ''}`}>
    <h1>{g.title}</h1>{g.about && <p>{g.about}</p>}
    <table><thead><tr>{g.columns.map((c, i) => <th key={i}>{c}</th>)}</tr></thead><tbody>{g.rows.map((r, i) => <tr key={i}>{r.map((v, j) => <td key={j}>{v}</td>)}</tr>)}</tbody></table>
  </div>
);

/** The sheet, with its own buttons, which only the mouse presses: a scan here does nothing, except in a box on the sheet. */
export function Sheet({ children, close }: { children: ReactNode; close: () => void }) {
  const box = useRef<HTMLDivElement>(null);
  const [ready, setReady] = useState(true);
  // Something scanned while it is open isn't done, and says so, rather than being lost without a word.
  const [ignored, setIgnored] = useState(false);
  useEffect(() => {
    if (!box.current?.contains(document.activeElement)) box.current?.focus();
    let keys = 0;
    const down = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'p') return;
      if (e.key === 'Escape') close();
      else if (e.target instanceof HTMLInputElement && box.current?.contains(e.target)) return;
      else if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) keys++;
      else if (e.key === 'Enter') { if (keys > 0) setIgnored(true); keys = 0; }
      if (!['ArrowDown', 'ArrowUp', 'PageDown', 'PageUp', 'Home', 'End'].includes(e.key)) { e.preventDefault(); e.stopPropagation(); }
    };
    window.addEventListener('keydown', down, true);
    document.body.classList.add('printing');
    return () => { window.removeEventListener('keydown', down, true); document.body.classList.remove('printing'); };
  }, []);
  return createPortal(
    <div className="sheet" role="dialog" aria-label="Print">
      <div className="bar"><p className={ignored ? 'ignored' : ''} role={ignored ? 'alert' : undefined}>{ignored ? 'A scan was ignored. Close this first, then scan again.' : 'Print at 100% or "Actual size", not "Fit to page", so barcodes scan.'}</p><button className="main" disabled={!ready} onClick={() => window.print()}>Print</button><button onClick={close}>Close</button></div>
      <div className="paper" tabIndex={-1} ref={box}><PrintReady.Provider value={setReady}>{children}</PrintReady.Provider></div>
    </div>, document.body);
}

export const Bars = ({ svg, text }: { svg: string; text: string }) => <img className="bars" alt={text} src={`data:image/svg+xml,${encodeURIComponent(svg)}`} />;
