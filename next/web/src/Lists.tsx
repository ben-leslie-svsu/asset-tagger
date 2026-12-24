import { useEffect, useMemo, useState } from 'react';
import { cards, everyone, loaners, localTime, problem, repairs, type Card, type Loaner, type PersonRow, type Repair, type Row } from './api';
import { dot } from './DeviceList';
import type { Send } from './App';
import { NameLabels } from './NameLabels';
import { Bars, usePaper } from './paper';
import { Ticket } from './Ticket';
import { School, elsewhere, within, type Scope } from './school';
import { FilterMenu, Find, Nothing, Table, type Column } from './Table';
import { Hint } from './Hint';

export interface ListProps { stamp: number; select: string; open: string | null; onOpen: (key: string) => void; focusScan: () => void; scope: Scope; office?: boolean }

/** The School column: another school's name stands out. */
const schoolColumn = <T extends { building: string }>(scope: Scope, width: string) => ({ id: 'building', text: 'School', width, value: (r: T) => r.building, cell: (r: T) => <School name={r.building} scope={scope} /> });

/** Read again after everything that is done. Null until it has come. */
export function useLatest<T>(read: () => Promise<T>, on: unknown[]): T | null {
  const [now, setNow] = useState<T | null>(null);
  useEffect(() => {
    let current = true;
    read().then((x) => { if (current) setNow(x); }).catch(problem);
    return () => { current = false; };
  }, on);
  return now;
}

const has = (find: string, ...texts: string[]) => { const q = find.trim().toLowerCase(); return !q || texts.some((t) => t.toLowerCase().includes(q)); };
const Mark = ({ text }: { text: string }) => <><i className={dot(text)} />{text}</>;

const repairColumns: Column<Repair & { key: string }>[] = [
  { id: 'asset', text: 'Asset ID', width: '12%', mono: true, value: (r) => r.asset },
  { id: 'state', text: 'State', width: '12%', value: (r) => r.state, cell: (r) => <Mark text={r.state} /> },
  { id: 'who', text: 'Student', width: '20%', value: (r) => r.who },
  { id: 'problem', text: 'Problem', value: (r) => r.problem },
  { id: 'ticket', text: 'Ticket', width: '92px', value: (r) => r.ticket, cell: (r) => <Ticket number={r.ticket} /> },
  { id: 'opened', text: 'Sent', width: '112px', value: (r) => r.opened, plain: (r) => r.opened && localTime(r.opened, true), cell: (r) => r.opened && localTime(r.opened, true) },
  { id: 'days', text: 'Days', width: '72px', value: (r) => r.days ?? '' },
  { id: 'loaner', text: 'Loaner', width: '12%', mono: true, value: (r) => r.loaner },
];

export function RepairList({ scope, stamp, select, open, onOpen, focusScan, office }: ListProps) {
  const [finished, setFinished] = useState(false);
  const [find, setFind] = useState('');
  const all = useLatest(() => repairs(finished), [stamp, finished]);
  const shown = useMemo(() => within((all ?? []).map((r) => ({ ...r, key: `r${r.id}`, device: r.key })), scope, find).filter((r) => has(find, r.asset, r.serial, r.who, r.problem, r.ticket)), [all, find, scope]);
  const away = within(all ?? [], scope, '').filter((r) => r.open);
  const ready = away.filter((r) => r.state === 'Ready').length, out = away.filter((r) => r.loaner && !r.loaner.endsWith('(back)')).length;
  return (
    <>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find a device, student or ticket" />
        <label className="tick"><input type="checkbox" checked={finished} onChange={(e) => { setFinished(e.target.checked); focusScan(); }} />Show finished</label><Hint>Repairs finished in the last 12 months.</Hint>
        <p>{away.length - ready} in repair, {ready} ready to go back, {out} {out === 1 ? 'loaner' : 'loaners'} out</p>
      </div>
      <Table
        title="Repairs" rows={shown} columns={[...repairColumns.filter((c) => !office || c.id !== 'ticket'), ...(shown.some((r) => elsewhere(scope, r.building)) ? [schoolColumn(scope, '12%')] : [])]} tint={(r) => (r.state === 'Ready' ? 'green' : r.state === 'Status only' ? 'amber' : r.open ? '' : 'retired')} select={shown.find((r) => r.device === select && r.open)?.key ?? ''} stamp={stamp}
        open={shown.find((r) => r.device === open && r.open)?.key ?? null} onOpen={(r) => onOpen(r.device)} focusScan={focusScan}
        none={all && (find ? <Nothing find={find} where="repairs" clear={() => setFind('')} /> : office ? 'Nothing is in repair. To send a device, scan it on its own.' : 'Nothing is in repair. To send a device, open it in Devices and choose Send for repair.')}
      />
    </>
  );
}

/** A temp loaner, lent by the front office: it isn't in the pool. */
const oneTime = (r: Loaner) => !r.pool;

const loanerColumns: Column<Loaner>[] = [
  { id: 'asset', text: 'Asset ID', width: '14%', mono: true, value: (r) => r.asset },
  { id: 'serial', text: 'Serial', width: '14%', mono: true, value: (r) => r.serial },
  { id: 'state', text: 'State', width: '190px', value: (r) => r.state, plain: (r) => `${r.state}${oneTime(r) ? ', temp loaner' : ''}`, cell: (r) => <><Mark text={r.state} />{oneTime(r) && <em>Temp loaner</em>}</> },
  { id: 'who', text: 'Lent to', value: (r) => r.who },
  { id: 'since', text: 'Since', width: '182px', value: (r) => r.since, plain: (r) => r.since && localTime(r.since), cell: (r) => r.since && localTime(r.since) },
  { id: 'due', text: 'Due back', width: '240px', value: (r) => r.due, plain: (r) => r.due && localTime(r.due), cell: (r) => (r.due ? (r.state === 'Overdue' ? <strong className="overdue">Overdue: {localTime(r.due)}</strong> : localTime(r.due)) : r.dueText && 'No due date') },
];

export function LoanerList({ scope, stamp, select, open, onOpen, focusScan, office }: ListProps) {
  const [view, setView] = useState('All');
  const [find, setFind] = useState('');
  const all = useLatest(loaners, [stamp]);
  const kind = (r: Loaner) => (['Overdue', 'On loan', 'In'].includes(r.state) ? r.state : 'Other');
  const counts: Record<string, number> = { All: 0 };
  for (const r of within(all ?? [], scope, '')) { counts.All++; counts[kind(r)] = (counts[kind(r)] ?? 0) + 1; }
  const shown = useMemo(() => within(all ?? [], scope, find).filter((r) => (view === 'All' || kind(r) === view) && has(find, r.asset, r.serial, r.who, r.building)), [all, view, find, scope]);
  return (
    <>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find a loaner or a name" />
        {(counts.Overdue ?? 0) > 0 && <p className="overdue-note" role="status"><b>{counts.Overdue} {counts.Overdue === 1 ? 'loaner is' : 'loaners are'} overdue.</b> {counts.Overdue === 1 ? 'It is' : 'They are'} in red below. Ask the student to bring it back.</p>}
        <FilterMenu from={['All', 'Overdue', 'On loan', 'In', 'Other'].filter((v) => v === 'All' || v === view || counts[v])} counts={counts} value={view} set={(v) => { setView(v); focusScan(); }} mark={(v) => (v === 'All' || v === 'Other' ? undefined : dot(v))} />
      </div>
      <Table
        title="Loaners" rows={shown} columns={shown.some((r) => (office ? elsewhere(scope, r.building) : r.building)) ? [...loanerColumns, schoolColumn(scope, '12%')] : loanerColumns} tint={(r) => (r.state === 'Overdue' ? 'flag late' : ['On loan', 'In'].includes(r.state) ? '' : 'amber')} select={select} stamp={stamp} open={open} onOpen={(r) => onOpen(r.key)} focusScan={focusScan}
        none={all && (find || view !== 'All' ? <Nothing find={find} where="loaners" clear={() => setFind('')} /> : office ? 'There are no loaners yet. IT adds them.' : 'There are no loaners yet. To add one, open a spare in Devices and choose Make it a loaner.')}
      />
    </>
  );
}

const missingColumns: Column<Row>[] = [
  { id: 'asset', text: 'Asset ID', width: '16%', mono: true, value: (r) => r.asset, cell: (r) => <button>{r.asset}</button> },
  { id: 'serial', text: 'Serial', width: '16%', mono: true, value: (r) => r.serial },
  { id: 'who', text: 'Issued to', value: (r) => r.who },
];

/** For the front office, which has no list of every device. */
export function MissingList({ rows, scope, stamp, select, open, onOpen, focusScan }: ListProps & { rows: Row[] }) {
  const [find, setFind] = useState('');
  const shown = useMemo(() => within(rows.filter((r) => r.status === 'Missing'), scope, find).filter((r) => has(find, r.asset, r.serial, r.who)), [rows, find, scope]);
  return (
    <>
      <div className="tools"><Find value={find} set={setFind} focusScan={focusScan} hint="Find a device or a name" /><p>{shown.length} marked missing by IT. If one turns up, tell them</p></div>
      <Table
        title="Missing" rows={shown} columns={missingColumns} tint={() => ''} select={select} stamp={stamp} open={open} onOpen={(r) => onOpen(r.key)} focusScan={focusScan}
        none={find ? <Nothing find={find} where="missing devices" clear={() => setFind('')} /> : 'Nothing is marked missing.'}
      />
    </>
  );
}

const peopleColumns: Column<PersonRow>[] = [
  { id: 'name', text: 'Name', width: '22%', value: (r) => r.name, cell: (r) => <button>{r.name || r.id}</button> },
  { id: 'id', text: 'ID', width: '15%', mono: true, value: (r) => r.id },
  { id: 'grade', text: 'Grade', width: '96px', value: (r) => (r.staff ? 'Staff' : r.grade) },
  { id: 'homeroom', text: 'Homeroom', width: '13%', value: (r) => r.homeroom },
  { id: 'status', text: 'Status', width: '16%', value: (r) => r.status, cell: (r) => <Mark text={r.status} /> },
  { id: 'devices', text: 'Device', value: (r) => r.devices || r.noDevice, plain: (r) => [r.devices || r.noDevice, r.loaner && `Loaner ${r.loaner}`].filter(Boolean).join(', '), cell: (r) => <><span className={r.devices ? 'tag' : ''}>{r.devices || r.noDevice}</span>{r.loaner && <em>Loaner {r.loaner}</em>}</> },
];
const peopleViews: Record<string, (r: PersonRow) => boolean> = {
  Everyone: () => true, Students: (r) => !r.staff, 'Needs a device': (r) => r.status === 'Needs a device', "Doesn't need one": (r) => r.status === "Doesn't need one",
  'Left with a device': (r) => r.status === 'Left with a device', Staff: (r) => r.staff,
};

export function PeopleList({ scope, stamp, open, onOpen, focusScan, send }: ListProps & { send: Send }) {
  const show = usePaper();
  const [view, setView] = useState('Everyone');
  const [grade, setGrade] = useState('');
  const [find, setFind] = useState('');
  const all = useLatest(everyone, [stamp]);
  const near = useMemo(() => within(all ?? [], scope, ''), [all, scope]);
  const grades = useMemo(() => [...new Set(near.filter((r) => !r.staff && r.grade).map((r) => r.grade))].sort((a, b) => a.localeCompare(b, 'en', { numeric: true })), [near]);
  const mine = useMemo(() => near.filter((r) => !grade || r.grade === grade), [near, grade]);
  const counts = useMemo(() => Object.fromEntries(Object.entries(peopleViews).map(([k, f]) => [k, mine.filter(f).length])), [mine]);
  const shown = useMemo(() => within(all ?? [], scope, find).filter((r) => (!grade || r.grade === grade) && peopleViews[view](r) && has(find, r.name, r.id, r.devices, r.loaner, r.homeroom)), [all, scope, grade, view, find]);
  return (
    <>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find a name, ID or device" />
        {grades.length > 1 && <label className="field side">Grade<select value={grade} onChange={(e) => { setGrade(e.target.value); focusScan(); }}><option value="">All</option>{grades.map((g) => <option key={g}>{g}</option>)}</select></label>}
        <FilterMenu from={Object.keys(peopleViews).filter((v) => v === 'Everyone' || v === view || counts[v])} counts={counts} value={view} set={(v) => { setView(v); focusScan(); }} />
        <span className="right"><button onClick={() => void send('do', { key: 's0', action: 'add' })}>Add staff</button><button title="Students' IDs as barcodes, by homeroom. For the grade picked, and only those without a device when that is what is listed" onClick={() => void cards(grade, view === 'Needs a device').then((c) => show(<Cards cards={c} />)).catch(problem)}>Print ID barcodes</button><button title="A label with any name and ID you type, a preferred name say" onClick={() => show(<NameLabels />)}>Print name labels...</button></span>
      </div>
      <Table
        title={view === 'Everyone' ? 'People' : view} rows={shown} columns={[...mine, ...shown].some((r) => r.building) ? [...peopleColumns, schoolColumn<PersonRow>(scope, '13%')] : peopleColumns} tint={(r) => (r.status === 'Left with a device' ? 'flag' : '')} select="" stamp={stamp} open={open} onOpen={(r) => onOpen(r.key)} focusScan={focusScan}
        none={all && <Nothing find={find} where={view} clear={() => setFind('')} />}
      />
    </>
  );
}

/** Students' IDs as barcodes, a homeroom to a page, for those without a card. */
function Cards({ cards: all }: { cards: Card[] }) {
  const rooms = [...new Set(all.map((c) => c.homeroom))].sort((a, b) => a.localeCompare(b, 'en', { numeric: true }));
  if (!all.length) return <p>No students match.</p>;
  return <>{rooms.map((r) => (
    <section key={r} className="room"><h1>{r || 'No homeroom'}</h1>
      <div className="cards">{all.filter((c) => c.homeroom === r).map((c) => <div key={c.id}><b>{c.name}</b><small>{[c.grade && `Grade ${c.grade}`, c.devices && `Has ${c.devices}`].filter(Boolean).join(', ') || '\u00a0'}</small><Bars svg={c.barcode} text={c.id} /><span className="tag">{c.id}</span></div>)}</div>
    </section>
  ))}</>;
}
