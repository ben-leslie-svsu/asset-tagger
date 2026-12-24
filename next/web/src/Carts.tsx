import { useState } from 'react';
import { cart, cartLabels, carts, localTime, problem, type CartRow, type State } from './api';
import type { Send } from './App';
import { dot } from './DeviceList';
import { useLatest, type ListProps } from './Lists';
import { Bars, usePaper } from './paper';
import { openRowMenu } from './RowMenu';
import { within } from './school';
import { Find, Nothing, Table, type Column } from './Table';

const columns: Column<CartRow>[] = [
  { id: 'code', text: 'Cart', width: '14%', mono: true, value: (r) => r.code },
  { id: 'name', text: 'Name', value: (r) => r.name, cell: (r) => <button>{r.name}</button> },
  { id: 'building', text: 'School', width: '18%', value: (r) => r.building },
  { id: 'filled', text: 'Devices', width: '120px', value: (r) => r.filled, plain: (r) => `${r.filled} of ${r.slots}`, cell: (r) => `${r.filled} of ${r.slots}` },
  { id: 'counted', text: 'Last count', width: '180px', value: (r) => r.counted, plain: (r) => r.counted && localTime(r.counted), cell: (r) => (r.counted ? localTime(r.counted) : 'Never') },
  { id: 'countedAs', text: 'It found', width: '22%', value: (r) => r.countedAs, cell: (r) => r.countedAs && <><i className={`dot ${r.countedAs === 'Complete' ? 'green' : 'red'}`} />{r.countedAs}</> },
];

export function CartList({ state, send, ...list }: ListProps & { state: State; send: Send }) {
  const [find, setFind] = useState('');
  const all = useLatest(carts, [list.stamp]);
  if (state.mode === 'Cart' && state.cart) return <CartView id={state.cart.id} state={state} send={send} {...list} />;
  const q = find.trim().toLowerCase(), shown = within(all ?? [], list.scope, find).filter((c) => !q || `${c.code}\n${c.name}\n${c.building}`.toLowerCase().includes(q));
  return (
    <>
      <div className="tools"><Find value={find} set={setFind} focusScan={list.focusScan} hint="Find a cart" /><button onClick={() => void send('do', { key: 'c0', action: 'edit' })}>Add a cart</button></div>
      <Table
        title="Carts" rows={shown} columns={columns} tint={() => ''} select="" stamp={list.stamp} open={null} onOpen={(r) => { void send('do', { key: r.key, action: 'open' }); list.focusScan(); }} focusScan={list.focusScan}
        none={all && (find ? <Nothing find={find} where="carts" clear={() => setFind('')} /> : 'There are no carts yet. Add one to start.')}
      />
    </>
  );
}

function CartView({ id, state, send, stamp, select, open, onOpen, focusScan }: ListProps & { id: number; state: State; send: Send }) {
  const show = usePaper();
  const it = useLatest(() => cart(id), [id, stamp]);
  if (!it || it.cart.id !== id) return null;
  const c = it.cart, at = state.cart!, by = new Map(it.devices.map((d) => [d.slot, d]));
  const act = (action: string, key = c.key) => { void send('do', { key, action }); focusScan(); };
  const labels = () => { void cartLabels(id).then((l) => show(
    <div className="labels">
      <div className="cart"><b>{l.name}</b><small>{l.building}</small><Bars svg={l.barcode} text={l.code} /><span className="tag">{l.code}</span></div>
      <div className="slots">{Array.from({ length: l.slots }, (_, i) => <div key={i}><b>{i + 1}</b><small>{l.name}</small></div>)}</div>
    </div>)).catch(problem); };
  const tile = (d: (typeof it.devices)[number], n: string) => (
    <button key={d.key} className={['slot', d.key === select ? 'selected' : '', d.key === open ? 'open' : '', at.counting ? (d.seen ? 'seen' : 'unseen') : ''].join(' ')} onClick={() => onOpen(d.key)}
      onContextMenu={(e) => { if (!/^d\d+$/.test(d.key)) return; e.preventDefault(); openRowMenu(d.key, e.clientX, e.clientY); }}
      onKeyDown={(e) => { if (/^d\d+$/.test(d.key) && (e.key === 'ContextMenu' || (e.shiftKey && e.key === 'F10'))) { e.preventDefault(); const b = e.currentTarget.getBoundingClientRect(); openRowMenu(d.key, b.left + 12, b.bottom - 4); } }}>
      <small>{n}</small><b className="tag">{d.asset}</b><span>{at.counting ? (d.seen ? 'Here' : 'Not scanned yet') : <><i className={dot(d.status)} />{d.who || d.status}</>}</span>
    </button>
  );
  const loose = it.devices.filter((d) => d.slot === 0);
  return (
    <>
      <div className="tools">
        <button onClick={() => act('open', 'c0')}>All carts</button>
        <h2>{c.name} <span className="tag">{c.code}</span></h2>
        <p>{at.counting ? `${it.devices.filter((d) => d.seen).length} of ${c.filled} scanned` : `${c.filled} of ${c.slots} slots filled`}</p>
        {!at.counting && <><button className="main" disabled={!c.filled} onClick={() => act('count')}>Count</button><button onClick={labels}>Print labels</button><button onClick={() => act('edit')}>Change</button><button onClick={() => act('delete')}>Delete</button></>}
      </div>
      <div className="frame">
        {it.strays.length > 0 && <p className="strays"><b>Doesn't belong:</b> {it.strays.map((s) => `${s.asset} (${s.about})`).join(', ')}</p>}
        <div className="slotgrid">
          {Array.from({ length: c.slots }, (_, i) => i + 1).map((n) => { const d = by.get(n); return d ? tile(d, String(n)) : (
            <button key={`e${n}`} className="slot empty" aria-pressed={at.slot === n} disabled={at.counting} onClick={() => { void send('option', { name: 'slot', value: String(n) }); focusScan(); }}><small>{n}</small><span>{at.slot === n ? 'Scan its device' : 'Empty'}</span></button>
          ); })}
          {loose.map((d) => tile(d, 'Slot not known'))}
        </div>
      </div>
    </>
  );
}
