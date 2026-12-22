import { useEffect, useMemo, useState } from 'react';
import { localTime, report, type ReportInfo, type ReportTable } from './api';
import type { ListProps } from './Lists';
import { Table, type Column } from './Table';

const day = (back = 0) => { const d = new Date(); d.setDate(d.getDate() - back); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const spans: { text: string; from: number; to: number }[] = [{ text: 'Today', from: 0, to: 0 }, { text: 'Yesterday', from: 1, to: 1 }, { text: 'Last 7 days', from: 6, to: 0 }, { text: 'Last 30 days', from: 29, to: 0 }];
const widths: Record<string, string> = { time: '184px', number: '104px', mono: '124px' };

interface Line { key: string; about: string; cells: string[] }

export function Reports({ all, grades, stamp, open, onOpen, focusScan }: ListProps & { all: ReportInfo[]; grades: string[] }) {
  const [key, setKey] = useState('');
  const [from, setFrom] = useState(day()), [to, setTo] = useState(day());
  const [grade, setGrade] = useState('');
  const [got, setGot] = useState<{ key: string; table: ReportTable } | null>(null);
  const info = all.find((r) => r.key === key);
  const dates = info?.asks === 'dates', byGrade = info?.asks === 'grade';
  useEffect(() => {
    if (!key || (dates && (!from || !to))) return;
    let current = true;
    report(key, from || day(), to || day(), byGrade ? grade : '').then((table) => { if (current) setGot({ key, table }); }).catch(() => {});
    return () => { current = false; };
  }, [key, from, to, grade, stamp]);
  const table = got && got.key === key ? got.table : null;
  const rows = useMemo<Line[]>(() => (table?.rows ?? []).map((cells, i) => ({ key: `${i}`, about: table!.keys[i], cells })), [table]);
  const columns = useMemo<Column<Line>[]>(() => (table?.columns ?? []).map((c, i) => ({
    id: `r${i}`, text: c.text, width: widths[c.kind], mono: c.kind === 'mono', empty: table!.rows.length > 0 && table!.rows.every((r) => !r[i]), value: (r) => (c.kind === 'number' && r.cells[i] && !Number.isNaN(Number(r.cells[i])) ? Number(r.cells[i]) : r.cells[i]),
    ...(c.kind === 'time' ? { plain: (r: Line) => r.cells[i] && localTime(r.cells[i]), cell: (r: Line) => r.cells[i] && localTime(r.cells[i]) } : {}),
  })), [table]);
  const groups = [...new Set(all.map((r) => r.group))];
  return (
    <div className="reports">
      <nav aria-label="Reports">{groups.map((g) => <div key={g}><h3>{g}</h3>{all.filter((r) => r.group === g).map((r) => <button key={r.key} aria-pressed={r.key === key} onClick={() => { setKey(r.key); focusScan(); }}>{r.title}</button>)}</div>)}</nav>
      {!info ? <p className="none">Pick a report. Any of them can be printed, or saved as a CSV for a spreadsheet.</p> : (
        <div className="report">
          <div className="tools"><div><h2>{info.title}</h2><p>{info.about}</p></div></div>
          {(dates || byGrade) && (
            <div className="tools">
              {dates && <><label className="field side">From<input type="date" value={from} max={to} onChange={(e) => setFrom(e.target.value)} /></label><label className="field side">to<input type="date" value={to} min={from} onChange={(e) => setTo(e.target.value)} /></label>
                <div className="chips">{spans.map((s) => <button key={s.text} aria-pressed={from === day(s.from) && to === day(s.to)} onClick={() => { setFrom(day(s.from)); setTo(day(s.to)); focusScan(); }}>{s.text}</button>)}</div></>}
              {byGrade && <label className="field side">Grade<select value={grade} onChange={(e) => { setGrade(e.target.value); focusScan(); }}><option value="">All</option>{grades.map((g) => <option key={g}>{g}</option>)}</select></label>}
            </div>
          )}
          {table && table.totals.length > 0 && <dl className="totals">{table.totals.map((t) => <div key={t.text}><dt>{t.text}</dt><dd>{t.value}</dd></div>)}</dl>}
          {table && <Table
            key={key} title={table.title} about={[dates ? (from === to ? from : `${from} to ${to}`) : '', byGrade && grade ? `Grade ${grade}` : '', ...table.totals.map((t) => `${t.text}: ${t.value}`)].filter(Boolean).join('. ')} rows={rows} columns={columns} tint={() => ''} select="" stamp={stamp}
            open={rows.find((r) => r.about && r.about === open)?.key ?? null} onOpen={(r) => { if (r.about) onOpen(r.about); }} focusScan={focusScan} none="Nothing to list."
          />}
        </div>
      )}
    </div>
  );
}
