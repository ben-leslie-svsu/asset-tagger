import { useMemo, useState } from 'react';
import { batch, type BatchItem, type State } from './api';
import type { Send } from './App';
import { fits } from './Collections';
import { dot } from './DeviceList';
import { useLatest, type ListProps } from './Lists';
import { Chips, Find, Nothing, Table, type Column } from './Table';
import { Hint } from './Hint';

const left = 'Left as they were';

/** One action for a whole list. What it would do, and to which devices it can't be done, is asked first. */
export function BatchList({ state, schools, types, send, stamp, select, open, onOpen, focusScan }: ListProps & { state: State; schools: boolean; types: number; send: Send }) {
  const [view, setView] = useState('All'), [find, setFind] = useState('');
  const all = useLatest(batch, [stamp]), rows = all ?? [];
  const skipped = rows.filter((r) => r.left).length, showing = skipped ? view : 'All';
  const act = (action: string, id = 0) => void send('do', { key: `b${id}`, action });
  const columns = useMemo((): Column<BatchItem>[] => [
    { id: 'order', text: '#', width: '64px', value: (r) => r.order },
    { id: 'asset', text: 'Asset ID', width: '11%', mono: true, value: (r) => r.asset },
    { id: 'serial', text: 'Serial', width: '12%', mono: true, value: (r) => r.serial },
    { id: 'status', text: 'Status', width: '12%', value: (r) => r.status, cell: (r) => <><i className={dot(r.status)} />{r.status}</> },
    { id: 'who', text: 'Issued to', value: (r) => r.who },
    { id: 'cart', text: 'Cart', width: '10%', value: (r) => r.cart, empty: rows.every((r) => !r.cart) },
    { id: 'school', text: 'School', width: '13%', value: (r) => r.building, empty: rows.every((r) => !r.building) },
    { id: 'type', text: 'Type', width: '118px', value: (r) => r.type, empty: rows.every((r) => r.type === rows[0].type) },
    { id: 'why', text: 'Left, because it', width: '20%', value: (r) => r.left, empty: !skipped },
    { id: 'off', text: '', width: '92px', value: () => '', cell: (r) => <button aria-label={`Take ${r.asset} off the list`} onClick={(e) => { e.stopPropagation(); act('remove', r.id); focusScan(); }}>Take off</button> },
  ], [all]);
  const shown = rows.filter((r) => (showing === 'All' || r.left) && fits(find, [r.asset, r.serial, r.status, r.who, r.cart, r.building, r.left]));
  const text = `${rows.length.toLocaleString('en')} on the list`;
  return (
    <>
      <div className="tools">
        {state.mode !== 'Batch' && <button className="main" onClick={() => { void send('mode', { mode: 'Batch' }); focusScan(); }}>Scan onto this list</button>}
        <button onClick={() => act('paste')}>Paste a list...</button><button disabled={!rows.length} onClick={() => act('clear')}>Clear the list</button>
        {rows.length > 0 && <div className="right">
          <span>For all {rows.length ? rows.length.toLocaleString('en') : ''} on the list:</span>
          <button disabled={!rows.length} onClick={() => act('cartin')}>Put in a cart...</button><button disabled={!rows.some((r) => r.cart)} onClick={() => act('cartout')}>Take out of carts...</button>
          {schools && <button disabled={!rows.length} onClick={() => act('school')}>School...</button>}{types > 1 && <button disabled={!rows.length} onClick={() => act('type')}>Type...</button>}
        </div>}
      </div>
      {rows.length > 0 && <div className="tools"><Find value={find} set={setFind} focusScan={focusScan} hint="Find a device" />
        {skipped > 0 && <Chips from={['All', left]} counts={{ All: rows.length, [left]: skipped }} value={showing} set={(v) => { setView(v); focusScan(); }} />}</div>}
      <Table title="Batch" about={text} rows={shown} columns={columns} tint={(r) => (r.left ? 'amber' : '')} select={select} stamp={stamp} open={open} onOpen={(r) => onOpen(r.key)} focusScan={focusScan}
        none={all && (find ? <Nothing find={find} where="this list" clear={() => setFind('')} /> : <>Nothing on the list yet.<Hint>Scan devices, paste a list, or choose "Put these in Batch" under any list of devices or report.</Hint></>)} />
    </>
  );
}
