import { useEffect, useMemo, useState } from 'react';
import { localTime, type Row, type State } from './api';
import { School, within, type Scope } from './school';
import { FilterMenu, Find, Nothing, Table, type Column } from './Table';

const statuses = ['Assigned', 'Available', 'In cart', 'On loan', 'Loaner', 'Not collected', 'Broken', 'In repair', 'Missing', 'Stolen', 'Lost', 'Check import', 'On old list', 'Decommissioned'];
const free = (r: Row) => r.key[0] === 'a';
const byOrder = (a: Row, b: Row) => (a.order ?? Infinity) - (b.order ?? Infinity) || (a.asset || a.serial).localeCompare(b.asset || b.serial, 'en', { numeric: true });

/** The views to pick from: what each is called, and what is in it. */
const views: Record<string, (r: Row) => boolean> = {
  'All devices': (r) => !free(r),
  ...Object.fromEntries(statuses.map((s) => [s, (r: Row) => r.status === s])),
  Exception: (r) => r.flag,
  'Needs a label': (r) => r.label,
  'Asset IDs left': free,
};

export function DeviceList({ scope, rows, state, defaultType, open, onOpen, focusScan, toBatch }: { scope: Scope; rows: Row[]; state: State; defaultType: string; open: string | null; onOpen: (key: string) => void; focusScan: () => void; toBatch: (keys: string[]) => void }) {
  const [view, setView] = useState('All devices');
  const [find, setFind] = useState('');
  const tagging = state.mode === 'Tag', working = state.options.workingOn;

  // Tagging works down the list of asset IDs, so that is what it shows.
  useEffect(() => { setView(tagging ? 'Asset IDs left' : 'All devices'); setFind(''); }, [tagging]);

  // One type at a time. What has none yet goes with the usual one.
  const ofType = useMemo(() => rows.filter((r) => (r.type || defaultType) === working).sort(byOrder), [rows, working, defaultType]);
  const mine = useMemo(() => within(ofType, scope, ''), [ofType, scope]);
  const counts = useMemo(() => {
    const n: Record<string, number> = {};
    for (const name of Object.keys(views)) n[name] = 0;
    for (const r of mine) {
      if (free(r)) n['Asset IDs left']++; else { n['All devices']++; n[r.status] = (n[r.status] ?? 0) + 1; }
      if (r.flag) n.Exception++;
      if (r.label) n['Needs a label']++;
    }
    return n;
  }, [mine]);
  const shown = useMemo(() => {
    const q = find.trim().toLowerCase();
    return within(ofType, scope, find, state.select).filter((r) => views[view](r) && (!q || `${r.asset}\n${r.serial}\n${r.who}\n${r.status}`.toLowerCase().includes(q)));
  }, [ofType, scope, view, find, state.select]);

  const next = tagging ? `a${state.nextId}` : state.mode === 'HandOut' ? state.nextFree?.key : undefined;
  // No schools in the records: no column for them.
  const schools = useMemo(() => rows.some((r) => r.building), [rows]);
  const columns = useMemo<Column<Row>[]>(() => [
    { id: 'asset', text: 'Asset ID', width: '15%', mono: true, value: (r) => r.asset, cell: (r) => (free(r) ? r.asset : <button onClick={() => onOpen(r.key)}>{r.asset || <span className="nolabel">Not known</span>}</button>) },
    { id: 'serial', text: 'Serial', width: '14%', mono: true, value: (r) => r.serial },
    { id: 'status', text: 'Status', width: '18%', value: (r) => r.status, cell: (r) => <><i className={dot(r.status)} />{r.status}{r.label && <em>No label</em>}{r.key === next && <em>Next</em>}</> },
    { id: 'who', text: 'Issued to', value: (r) => r.who },
    { id: 'type', text: 'Type', width: '118px', value: (r) => r.type },
    ...(schools ? [{ id: 'building', text: 'School', width: '13%', value: (r: Row) => r.building, cell: (r: Row) => <School name={r.building} scope={scope} /> }] : []),
    { id: 'tagged', text: 'Tagged', width: '122px', value: (r) => r.tagged, plain: (r) => r.tagged && localTime(r.tagged, true), cell: (r) => r.tagged && localTime(r.tagged, true) },
  ], [schools, next, onOpen, scope]);
  const chips = Object.keys(views).filter((v) => counts[v] > 0 || v === 'All devices' || v === view);
  const clear = () => { setFind(''); focusScan(); };

  return (
    <>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find an asset ID, serial or name" />
        <FilterMenu from={chips} counts={counts} value={view} set={(v) => { setView(v); focusScan(); }} mark={(v) => (statuses.includes(v) ? dot(v) : undefined)} />
        <p className={state.idsLow ? 'low' : ''}>{state.nextId ? <>Next ID <span className="tag">{state.nextId}</span></> : 'No asset IDs left'}{state.idsLow && state.nextId && `, only ${state.idsLeft} left`}</p>
      </div>
      <Table
        title={view} rows={shown} columns={columns} tint={(r) => `${tint(r)}${r.key === next ? ' next' : ''}`} select={state.select} stamp={state.banner.id} open={open} onOpen={(r) => { if (!free(r)) onOpen(r.key); }}
        focusScan={focusScan} none={<Nothing find={find} where={view} clear={clear} />} toBatch={view === 'Asset IDs left' ? undefined : (list) => toBatch(list.map((r) => r.key))}
      />
    </>
  );
}

/** ATS's marks: green with somebody, yellow ready, red not collected, black out of service. */
export function dot(status: string): string {
  return `dot ${({
    Assigned: 'green', 'On loan': 'green', Available: 'yellow', Loaner: 'yellow', In: 'yellow', 'In cart': 'violet', 'Check import': 'violet', 'On old list': 'violet', 'Not collected': 'red', Missing: 'red', Stolen: 'red', Lost: 'red', Overdue: 'red',
    Broken: 'black', 'In repair': 'black', Decommissioned: 'black', 'Status only': 'black', Ready: 'green', 'Has a device': 'green', 'Needs a device': 'red', 'Left with a device': 'red',
  } as Record<string, string>)[status] ?? 'grey'}`;
}

function tint(r: Row): string {
  if (r.flag) return 'flag';
  return ({ Broken: 'amber', 'In repair': 'amber', Stolen: 'amber', Lost: 'amber', Missing: 'amber', 'Not collected': 'teal', 'Check import': 'lavender', 'On old list': 'lavender', Decommissioned: 'retired' } as Record<string, string>)[r.status] ?? '';
}
