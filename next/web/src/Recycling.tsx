import { useEffect, useMemo, useState } from 'react';
import { recycle, recycles, type RecycleItem } from './api';
import type { Send } from './App';
import { fits, listColumns, when } from './Collections';
import { useLatest, type ListProps } from './Lists';
import { FilterMenu, Find, Nothing, Table, type Column } from './Table';
import { Hint } from './Hint';

type Props = ListProps & { at: number; send: Send };
type Listed = Awaited<ReturnType<typeof recycles>>[number];
const columns: Column<Listed>[] = [
  ...listColumns<Listed>().filter((c) => c.id !== 'about'),
  { id: 'scanned', text: 'Devices', width: '120px', value: (r) => r.scanned },
  { id: 'done', text: 'Recycled', width: '120px', value: (r) => r.done },
];

export function RecycleList({ at, send, ...list }: Props) {
  const all = useLatest(recycles, [list.stamp]);
  if (at) return <RecycleView key={at} id={at} send={send} {...list} />;
  return (
    <>
      <div className="tools"><button className="main" onClick={() => void send('do', { key: 'r0', action: 'start' })}>Start a recycling list...</button></div>
      <Table title="Recycling lists" rows={all ?? []} columns={columns} tint={() => ''} select="" stamp={list.stamp} open={null} onOpen={(r) => { void send('do', { key: r.key, action: 'open' }); list.focusScan(); }} focusScan={list.focusScan}
        none={all && <>No recycling lists yet.<Hint>Start one, then scan the pile of devices that are going.</Hint></>} />
    </>
  );
}

const keep: Record<string, (r: RecycleItem) => boolean> = { All: () => true, Ready: (r) => r.ready, 'Look first': (r) => !!r.hold, Recycled: (r) => !!r.done };

/** Which are ticked is only kept here: what happens to them is asked, and decided, by the program. */
function RecycleView({ id, send, stamp, select, open, onOpen, focusScan }: ListProps & { id: number; send: Send }) {
  const [view, setView] = useState('All'), [find, setFind] = useState(''), [ticks, setTicks] = useState<ReadonlySet<number>>(new Set());
  const it = useLatest(() => recycle(id), [id, stamp]), rows = it?.rows ?? [];
  // Once some of them have gone through, none is ticked any more: the next button press starts from nothing.
  useEffect(() => { if (it) setTicks((old) => (it.rows.some((r) => old.has(r.id) && r.done) ? new Set() : new Set(it.rows.filter((r) => old.has(r.id)).map((r) => r.id)))); }, [it]);
  const columns = useMemo((): Column<RecycleItem>[] => [
    { id: 'ticked', text: 'Tick', width: '62px', value: (r) => (ticks.has(r.id) ? 0 : 1), plain: (r) => (ticks.has(r.id) ? 'yes' : ''),
      cell: (r) => <label onClick={(e) => e.stopPropagation()}><input type="checkbox" aria-label={`Tick ${r.asset || r.serial}`} checked={ticks.has(r.id)} disabled={!!r.done} onChange={(e) => { const on = e.target.checked; setTicks((old) => { const next = new Set(old); if (on) next.add(r.id); else next.delete(r.id); return next; }); focusScan(); }} /></label> },
    { id: 'asset', text: 'Asset ID', width: '13%', mono: true, value: (r) => r.asset },
    { id: 'serial', text: 'Serial', width: '14%', mono: true, value: (r) => r.serial },
    { id: 'look', text: 'Look first', value: (r) => r.hold },
    { id: 'today', text: 'Now', width: '14%', value: (r) => r.now },
    { id: 'done', text: 'Recycled', width: '22%', value: (r) => [r.done, r.note].filter(Boolean).join(': ') },
    { id: 'google', text: 'Google said', width: '12%', value: (r) => r.google, empty: rows.every((r) => !r.google) },
    { id: 'at', text: 'Scanned', width: '184px', value: (r) => r.at, plain: (r) => when(r.at), cell: (r) => when(r.at) },
    { id: 'by', text: 'By', value: (r) => r.by, empty: true },
  ], [it, ticks]);
  if (!it) return null;
  const count = (v: string) => rows.filter(keep[v]).length;
  const shown = rows.filter((r) => keep[view](r) && fits(find, [r.asset, r.serial, r.hold, r.now, r.note]));
  const chosen = (key: string | null) => shown.find((r) => r.device && r.device === key)?.key ?? '';
  const act = (action: string) => void send('recycle', { list: id, rows: [...ticks], action });
  const ready = rows.filter(keep.Ready), text = `${rows.length} on the list, ${count('Ready')} ready, ${count('Look first')} to look at first, ${count('Recycled')} recycled`;
  return (
    <>
      <div className="tools">
        <button onClick={() => { void send('do', { key: 'r0', action: 'open' }); focusScan(); }}>All recycling lists</button>
        <h2>{it.list.name}</h2><button onClick={() => void send('do', { key: `r${id}`, action: 'paste' })}>Paste a list...</button>
        <p>{text}</p>
      </div>
      <div className="tools">
        <Find value={find} set={setFind} focusScan={focusScan} hint="Find a device" />
        <FilterMenu from={Object.keys(keep)} counts={Object.fromEntries(Object.keys(keep).map((v) => [v, count(v)]))} value={view} set={(v) => { setView(v); focusScan(); }} />
        <div className="right">
          {ticks.size > 0 ? <button onClick={() => { setTicks(new Set()); focusScan(); }}>Untick all</button> : <button disabled={!ready.length} onClick={() => { setTicks(new Set(ready.map((r) => r.id))); focusScan(); }}>Tick all that are ready</button>}
          <button disabled={!ticks.size} onClick={() => act('remove')}>{ticks.size ? `Take ${ticks.size.toLocaleString('en')} off the list` : 'Take off the list'}</button>
          <button className="main" disabled={!ticks.size} onClick={() => act('mark')}>{ticks.size ? `Recycle ${ticks.size.toLocaleString('en')}...` : 'Recycle...'}</button>
        </div>
      </div>
      <Table title={`${it.list.name}${view === 'All' ? '' : `, ${view.toLowerCase()}`}`} about={text} rows={shown} columns={columns} tint={(r) => (r.done ? 'retired' : r.hold ? 'amber' : '')} select={chosen(select)} stamp={stamp} open={chosen(open) || null} onOpen={(r) => { if (r.device) onOpen(r.device); }} focusScan={focusScan}
        none={find ? <Nothing find={find} where="this list" clear={() => setFind('')} /> : rows.length ? 'Nothing here.' : 'Nothing has been scanned yet.'} />
    </>
  );
}
