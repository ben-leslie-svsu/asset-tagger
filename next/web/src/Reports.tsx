import { useEffect, useMemo, useState } from 'react';
import { adhocInfo, audits, localTime, problem, report, type ReportInfo, type ReportTable } from './api';
import { Adhoc } from './Adhoc';
import { useLatest, type ListProps } from './Lists';
import { Table, type Column } from './Table';

const day = (back = 0) => { const d = new Date(); d.setDate(d.getDate() - back); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const spans: { text: string; from: number; to: number }[] = [{ text: 'Today', from: 0, to: 0 }, { text: 'Yesterday', from: 1, to: 1 }, { text: 'Last 7 days', from: 6, to: 0 }, { text: 'Last 30 days', from: 29, to: 0 }];
const widths: Record<string, string> = { time: '184px', number: '104px', mono: '124px' };

interface Line { key: string; about: string; cells: string[] }

const Pick = ({ text, value, set, from }: { text: string; value: number; set: (id: number) => void; from: { list: { id: number; name: string } }[] }) => (
  <label className="field side">{text}<select value={value} onChange={(e) => set(Number(e.target.value))}>{from.map((a) => <option key={a.list.id} value={a.list.id}>{a.list.name}</option>)}</select></label>
);

/** The last menu bar request done here. */
let askedReport = 0;

export function Reports({ scope, all, grades, stamp, open, onOpen, focusScan, toBatch, want }: ListProps & { toBatch: (keys: string[]) => void; all: ReportInfo[]; grades: string[]; want?: { report?: string; n: number } }) {
  const [key, setKey] = useState('');
  // The menu bar asked for one report (Reports, Daily activity...): once.
  useEffect(() => { if (want && want.n > askedReport) { askedReport = want.n; if (want.report) setKey(want.report); } }, [want]);
  const [from, setFrom] = useState(day()), [to, setTo] = useState(day());
  const [grade, setGrade] = useState('');
  const [before, setBefore] = useState(0), [after, setAfter] = useState(0);
  const [got, setGot] = useState<{ key: string; table: ReportTable } | null>(null);
  const info = all.find((r) => r.key === key);
  const dates = info?.asks === 'dates', byGrade = info?.asks === 'grade', two = info?.asks === 'audits';
  const lists = useLatest(() => (two ? audits() : Promise.resolve([])), [two, stamp]) ?? [];
  // To start with, the last two.
  useEffect(() => { if (two && lists.length > 1 && !before && !after) { setAfter(lists[0].list.id); setBefore(lists[1].list.id); } }, [two, lists]);
  useEffect(() => {
    if (!info || (dates && (!from || !to))) return;
    let current = true;
    report(key, from || day(), to || day(), byGrade ? grade : '', before, after, scope.all).then((table) => { if (current) setGot({ key, table }); }).catch(problem);
    return () => { current = false; };
  }, [key, from, to, grade, before, after, stamp, scope]);
  const table = got && got.key === key ? got.table : null;
  const groups = [...new Set(all.map((r) => r.group))];
  const [round, setRound] = useState(0);
  const own = useLatest(() => adhocInfo(), [stamp, round]);
  const mine = own?.saved.find((r) => `~${r.id}` === key);
  return (
    <div className="reports">
      <nav aria-label="Reports">{groups.map((g) => <div key={g}><h3>{g}</h3>{all.filter((r) => r.group === g).map((r) => <button key={r.key} aria-pressed={r.key === key} onClick={() => { setKey(r.key); focusScan(); }}>{r.title}</button>)}</div>)}
        <div><h3>Your own</h3><button aria-pressed={key === '~new'} onClick={() => { setKey('~new'); focusScan(); }}>New ad hoc report</button>
          {own?.saved.map((r) => <button key={r.id} aria-pressed={key === `~${r.id}`} onClick={() => { setKey(`~${r.id}`); focusScan(); }}>{r.name}</button>)}</div></nav>
      {key.startsWith('~') ? own && (key === '~new' || mine) && <Adhoc key={key} info={own} saved={mine ?? null} everywhere={scope.all} onSaved={(id) => { setRound((n) => n + 1); setKey(id ? `~${id}` : ''); }} {...{ stamp, open, onOpen, focusScan, toBatch }} />
      : !info ? <p className="none">Pick a report.</p> : (
        <div className="report">
          <div className="tools"><div><h2>{info.title}</h2><p>{info.about}</p></div></div>
          {(dates || byGrade || two) && (
            <div className="tools">
              {dates && <><label className="field side">From<input type="date" value={from} max={to} onChange={(e) => setFrom(e.target.value)} /></label><label className="field side">to<input type="date" value={to} min={from} onChange={(e) => setTo(e.target.value)} /></label>
                <div className="chips">{spans.map((s) => <button key={s.text} aria-pressed={from === day(s.from) && to === day(s.to)} onClick={() => { setFrom(day(s.from)); setTo(day(s.to)); focusScan(); }}>{s.text}</button>)}</div></>}
              {two && lists.length < 2 && <p>It takes two audits. There {lists.length ? 'is one' : 'are none'} so far.</p>}
              {two && lists.length > 1 && <><Pick text="First" value={before} set={setBefore} from={lists} /><Pick text="then" value={after} set={setAfter} from={lists} />{before === after && <p>Pick two different ones.</p>}</>}
              {byGrade && <label className="field side">Grade<select value={grade} onChange={(e) => { setGrade(e.target.value); focusScan(); }}><option value="">All</option>{grades.map((g) => <option key={g}>{g}</option>)}</select></label>}
            </div>
          )}
          {table && <ReportResult key={key} table={table} about={[dates ? (from === to ? from : `${from} to ${to}`) : '', byGrade && grade ? `Grade ${grade}` : '', two ? [before, after].map((id) => lists.find((a) => a.list.id === id)?.list.name).filter(Boolean).join(', then ') : ''].filter(Boolean).join('. ')} {...{ stamp, open, onOpen, focusScan, toBatch }} />}
        </div>
      )}
    </div>
  );
}

/** A report's totals and table: printed or saved as a CSV from the table's own buttons. */
export function ReportResult({ table, about, stamp, open, onOpen, focusScan, toBatch }: { table: ReportTable; about: string; stamp: number; open: string | null; onOpen: (key: string) => void; focusScan: () => void; toBatch: (keys: string[]) => void }) {
  const rows = useMemo<Line[]>(() => (table?.rows ?? []).map((cells, i) => ({ key: `${i}`, about: table!.keys[i], cells })), [table]);
  const columns = useMemo<Column<Line>[]>(() => (table?.columns ?? []).map((c, i) => ({
    id: `r${i}`, text: c.text, width: widths[c.kind], mono: c.kind === 'mono', empty: table!.rows.length > 0 && table!.rows.every((r) => !r[i]), value: (r) => (c.kind === 'number' && r.cells[i] && !Number.isNaN(Number(r.cells[i])) ? Number(r.cells[i]) : r.cells[i]),
    ...(c.kind === 'time' ? { plain: (r: Line) => r.cells[i] && localTime(r.cells[i]), cell: (r: Line) => r.cells[i] && localTime(r.cells[i]) } : {}),
  })), [table]);
  return (
    <>
      {table.totals.length > 0 && <dl className="totals">{table.totals.map((t) => <div key={t.text}><dt>{t.text}</dt><dd>{t.value}</dd></div>)}</dl>}
      <Table
        title={table.title} about={[about, ...table.totals.map((t) => `${t.text}: ${t.value}`)].filter(Boolean).join('. ')} rows={rows} columns={columns} tint={() => ''} select="" stamp={stamp}
        open={rows.find((r) => r.about && r.about === open)?.key ?? null} onOpen={(r) => { if (r.about) onOpen(r.about); }} focusScan={focusScan} none="Nothing to list."
        toBatch={rows.some((r) => r.about[0] === 'd') ? (list) => toBatch(list.map((r) => r.about)) : undefined} rowsOnly
      />
    </>
  );
}
