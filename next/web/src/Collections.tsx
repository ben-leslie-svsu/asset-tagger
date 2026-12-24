import { useMemo, useState } from 'react';
import { audit, audits, collection, collections, localTime, type AuditDetail, type AuditItem, type CollectionDetail, type CollectionItem, type ListRow } from './api';
import type { Send } from './App';
import { useLatest, type ListProps } from './Lists';
import { Chips, FilterMenu, Find, Nothing, Table, type Column } from './Table';
import { Hint } from './Hint';

type Props = ListProps & { at: number; send: Send };
export const fits = (find: string, texts: string[]) => { const q = find.trim().toLowerCase(); return !q || texts.join('\n').toLowerCase().includes(q); };
export const when = (at: string) => at && localTime(at);

export const listColumns = <T extends { list: ListRow }>(): Column<T>[] => [
  { id: 'name', text: 'Name', value: (r) => r.list.name, cell: (r) => <button>{r.list.name}</button> },
  { id: 'about', text: 'Covers', value: (r) => r.list.about },
  { id: 'started', text: 'Started', width: '190px', value: (r) => r.list.started, plain: (r) => when(r.list.started), cell: (r) => when(r.list.started) },
  { id: 'by', text: 'By', width: '16%', value: (r) => r.list.by },
];

// ------------------------------------------------------------ collection days

type CollectionRow = Awaited<ReturnType<typeof collections>>[number];
const collectionColumns: Column<CollectionRow>[] = [
  ...listColumns<CollectionRow>(),
  { id: 'back', text: 'Back', width: '150px', value: (r) => (r.total ? r.back / r.total : 0), plain: (r) => `${r.back} of ${r.total}`, cell: (r) => <><progress value={r.back} max={r.total || 1} /> {r.back} of {r.total}</> },
];

export function CollectionList({ at, send, ...list }: Props) {
  const all = useLatest(collections, [list.stamp]);
  if (at) return <CollectionView key={at} id={at} send={send} {...list} />;
  return (
    <>
      <div className="tools"><button className="main" onClick={() => void send('do', { key: 'l0', action: 'start' })}>Start a collection day...</button></div>
      <Table title="Collection days" rows={all ?? []} columns={collectionColumns} tint={() => ''} select="" stamp={list.stamp} open={null} onOpen={(r) => { void send('do', { key: r.key, action: 'open' }); list.focusScan(); }} focusScan={list.focusScan}
        none={all && <>No collection days yet.<Hint>Start one when devices are due back from a grade, a homeroom or everyone.</Hint></>} />
    </>
  );
}

const itemColumns: Column<CollectionItem>[] = [
  { id: 'group', text: 'Group', width: '18%', value: (r) => r.group },
  { id: 'who', text: 'Student', value: (r) => r.name },
  { id: 'id', text: 'ID', width: '12%', mono: true, value: (r) => r.id },
  { id: 'asset', text: 'Asset ID', width: '14%', mono: true, value: (r) => r.asset },
  { id: 'serial', text: 'Serial', width: '14%', mono: true, value: (r) => r.serial },
  { id: 'note', text: 'Note', width: '22%', value: (r) => (r.old ? 'Old device: a new one was handed out' : '') },
];
type Group = CollectionDetail['groups'][number];
const groupColumns: Column<Group>[] = [
  { id: 'group', text: 'Group', value: (r) => r.key, cell: (r) => <button>{r.key}</button> },
  { id: 'expected', text: 'Expected', width: '120px', value: (r) => r.expected },
  { id: 'back', text: 'Back', width: '120px', value: (r) => r.back },
  { id: 'out', text: 'Still out', width: '120px', value: (r) => r.expected - r.back },
  { id: 'how', text: 'So far', width: '30%', value: (r) => r.back / r.expected, plain: (r) => `${Math.floor((100 * r.back) / r.expected)}%`, cell: (r) => <progress value={r.back} max={r.expected} /> },
];
type Scan = CollectionDetail['scans'][number];
const scanColumns: Column<Scan>[] = [
  { id: 'at', text: 'When', width: '190px', value: (r) => r.at, plain: (r) => when(r.at), cell: (r) => when(r.at) },
  { id: 'asset', text: 'Asset ID', width: '14%', mono: true, value: (r) => r.asset },
  { id: 'serial', text: 'Serial', width: '14%', mono: true, value: (r) => r.serial },
  { id: 'who', text: 'Student', value: (r) => r.who },
  { id: 'result', text: 'Result', width: '14%', value: (r) => r.result },
  { id: 'by', text: 'By', width: '16%', value: (r) => r.by },
];

function CollectionView({ id, send, stamp, select, open, onOpen, focusScan }: ListProps & { id: number; send: Send }) {
  const [view, setView] = useState('Still out'), [group, setGroup] = useState(''), [find, setFind] = useState('');
  const it = useLatest(() => collection(id), [id, stamp]);
  if (!it) return null;
  const items = it.items.filter((i) => i.back === (view === 'Back') && (!group || i.group === group) && fits(find, [i.name, i.id, i.asset, i.serial]));
  const scans = it.scans.filter((s) => fits(find, [s.asset, s.serial, s.who]));
  const chosen = (rows: { key: string; device: string }[], key: string | null) => rows.find((r) => r.device && r.device === key)?.key ?? '';
  const shared = { tint: () => '', stamp, focusScan, about: it.progress };
  return (
    <>
      <div className="tools">
        <button onClick={() => { void send('do', { key: 'l0', action: 'open' }); focusScan(); }}>All collection days</button>
        <h2>{it.list.name}</h2><progress className="long" value={it.back} max={it.total || 1} aria-label="Devices back" />
        <p>{it.progress}</p>
      </div>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find a student or device" />
        <Chips from={['Still out', 'Back', 'Groups', 'Scans']} counts={{ 'Still out': it.total - it.back, Back: it.back, Groups: it.groups.length, Scans: it.scans.length }} value={view} set={(v) => { setView(v); if (v === 'Groups' || v === 'Scans') setGroup(''); focusScan(); }} />
        {group && <button onClick={() => setGroup('')}>{group}: show all groups</button>}
      </div>
      {view === 'Groups' ? <Table key="g" title={`${it.list.name}, by group`} rows={it.groups} columns={groupColumns} select="" open={null} onOpen={(g) => { setGroup(g.key); setView('Still out'); focusScan(); }} none="Nobody was expected." {...shared} />
        : view === 'Scans' ? <Table key="s" title={`${it.list.name}, scanned`} rows={scans} columns={scanColumns} select={chosen(scans, select)} open={chosen(scans, open) || null} onOpen={(r) => { if (r.device) onOpen(r.device); }} none={find ? <Nothing find={find} where="the scans" clear={() => setFind('')} /> : 'Nothing has been scanned yet.'} {...shared} />
          : <Table key={view} title={`${it.list.name}, ${view.toLowerCase()}`} rows={items} columns={itemColumns} select={chosen(items, select)} open={chosen(items, open) || null} onOpen={(r) => { if (r.device) onOpen(r.device); }}
            none={find ? <Nothing find={find} where={view.toLowerCase()} clear={() => setFind('')} /> : view === 'Back' ? 'Nothing is back yet.' : 'Everything is back.'} {...shared} />}
    </>
  );
}

// ------------------------------------------------------------ audits

type AuditListRow = Awaited<ReturnType<typeof audits>>[number];
const auditColumns: Column<AuditListRow>[] = [
  ...listColumns<AuditListRow>(),
  { id: 'scanned', text: 'Scanned', width: '100px', value: (r) => r.scanned },
  { id: 'flagged', text: 'Flagged', width: '100px', value: (r) => r.flagged },
  { id: 'missing', text: 'Missing', width: '100px', value: (r) => (r.expected ? r.missing : '') },
];

export function AuditList({ at, send, ...list }: Props) {
  const all = useLatest(audits, [list.stamp]);
  if (at) return <AuditView key={at} id={at} send={send} {...list} />;
  return (
    <>
      <div className="tools"><button className="main" onClick={() => void send('do', { key: 'u0', action: 'start' })}>Start an audit...</button><Hint>To see what changed between two audits, use Reports, Compare two audits.</Hint></div>
      <Table title="Audits" rows={all ?? []} columns={auditColumns} tint={() => ''} select="" stamp={list.stamp} open={null} onOpen={(r) => { void send('do', { key: r.key, action: 'open' }); list.focusScan(); }} focusScan={list.focusScan}
        none={all && <>No audits yet.<Hint>Start one, then scan a room or a pile of devices: what doesn't add up is flagged.</Hint></>} />
    </>
  );
}

const rowColumns = (rows: AuditItem[]): Column<AuditItem>[] => [
  { id: 'asset', text: 'Asset ID', width: '12%', mono: true, value: (r) => r.asset },
  { id: 'serial', text: 'Serial', width: '13%', mono: true, value: (r) => r.serial },
  { id: 'flags', text: 'Flagged for', value: (r) => r.flags },
  { id: 'then', text: 'When scanned', width: '16%', value: (r) => r.then },
  { id: 'today', text: 'Now', width: '16%', value: (r) => r.now },
  { id: 'label', text: 'Label', width: '150px', value: (r) => r.label, empty: rows.every((r) => !r.label) },
  { id: 'at', text: 'Scanned', width: '184px', value: (r) => r.at, plain: (r) => when(r.at), cell: (r) => when(r.at) },
];

const keep: Record<string, (r: AuditItem) => boolean> = { All: () => true, Flagged: (r) => !r.missing && !!r.flags, Missing: (r) => r.missing, 'Nothing wrong': (r) => !r.flags };

function AuditView({ id, send, stamp, select, open, onOpen, focusScan }: ListProps & { id: number; send: Send }) {
  const [view, setView] = useState('All'), [find, setFind] = useState('');
  const it: AuditDetail | null = useLatest(() => audit(id), [id, stamp]);
  const columns = useMemo(() => rowColumns(it?.rows ?? []), [it]);
  if (!it) return null;
  const count = (v: string) => it.rows.filter(keep[v]).length;
  const views = ['All', 'Flagged', ...(it.expected ? ['Missing'] : []), 'Nothing wrong'];
  const shown = it.rows.filter((r) => keep[views.includes(view) ? view : 'All'](r) && fits(find, [r.asset, r.serial, r.then, r.now, r.flags]));
  const chosen = (key: string | null) => shown.find((r) => r.device && r.device === key)?.key ?? '';
  const text = `${it.expected ? `${it.expected} expected, ` : ''}${it.rows.length - count('Missing')} scanned, ${count('Flagged')} flagged${it.expected ? `, ${count('Missing')} missing` : ''}`;
  return (
    <>
      <div className="tools">
        <button onClick={() => { void send('do', { key: 'u0', action: 'open' }); focusScan(); }}>All audits</button>
        <h2>{it.list.name}</h2><button onClick={() => void send('do', { key: it.list.key, action: 'expect' })}>What it should find...</button>
        <p>{text}</p>
      </div>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find a device, student or flag" />
        <FilterMenu from={views} counts={Object.fromEntries(views.map((v) => [v, count(v)]))} value={views.includes(view) ? view : 'All'} set={(v) => { setView(v); focusScan(); }} />
      </div>
      <Table title={`${it.list.name}${view === 'All' ? '' : `, ${view.toLowerCase()}`}`} about={text} rows={shown} columns={columns} tint={(r) => (r.missing ? 'retired' : r.flags ? 'amber' : '')} select={chosen(select)} stamp={stamp} open={chosen(open) || null} onOpen={(r) => { if (r.device) onOpen(r.device); }} focusScan={focusScan}
        none={find ? <Nothing find={find} where="this audit" clear={() => setFind('')} /> : it.rows.length ? 'Nothing here.' : 'Nothing has been scanned yet.'} />
    </>
  );
}
