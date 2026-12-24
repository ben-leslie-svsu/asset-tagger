import { useEffect, useState } from 'react';
import { adminLog, localTime, type LogRow } from './api';
import { Hint } from './Hint';

const steps: Record<string, string> = {
  'handout.issued': 'Handed out',
  'handout.returned': 'Checked in',
  'loan.out': 'Loaner lent',
  'loan.back': 'Loaner back',
  'loan.due': 'Loan due date',
  'condition.spare': 'Back in service',
  'condition.broken': 'Broken',
  'condition.decommissioned': 'Decommissioned',
  'condition.inrepair': 'In repair',
  'condition.lost': 'Lost',
  'condition.stolen': 'Stolen',
  'condition.notcollected': 'Not returned',
  'device.held': 'Held (another school)',
  'device.released': 'No longer held',
  'barcode.held': 'Unknown barcode held',
  'barcode.released': 'Unknown barcode let go',
  'barcode.known': 'Held barcode known now',
  'missing.missing': 'Marked missing',
  'missing.found': 'Found',
  'repair.opened': 'Sent for repair',
  'repair.ready': 'Repaired, kept for the student',
  'repair.closed': 'Back from repair',
  'repair.loaner': 'Repair loaner lent',
  'repair.loanerback': 'Repair loaner back',
  'repair.ticket': 'Repair ticket',
  'repair.warranty': 'Warranty repair',
  'maintenance.csv': 'Maintenance',
  'tag.assigned': 'Tagged',
  'tag.void': 'Untagged',
  'tag.printed': 'Label printed',
  'tag.reprint': 'Label reprinted',
  'tag.labelled': 'Has a label',
  'cart.in': 'Into a cart',
  'cart.out': 'Out of a cart',
  'cart.added': 'Cart added',
  'cart.changed': 'Cart changed',
  'cart.deleted': 'Cart removed',
  'audit.started': 'Audit started',
  'audit.expected': 'Audit list',
  'collection.started': 'Collection day started',
  'collection.scan': 'Collected',
  'recycle.started': 'Recycle list started',
  'recycle.added': 'Added to recycling',
  'recycle.removed': 'Taken off recycling',
  'students.imported': 'Students brought in',
  'staff.imported': 'Staff brought in',
  'staff.saved': 'Staff saved',
  'devices.imported': 'Devices brought in',
  'school.removed': 'School removed',
  'share.kept': 'Front office decision',
  'it.update': 'From IT',
  'place': 'Location recorded',
  'google.waiting': 'Google update waiting',
  'repair.dead': "Can't be repaired",
};
/** In words; a step not named here still reads: "repair.ticket" is "Repair: ticket". */
export const step = (a: string) => steps[a] ?? (a.charAt(0).toUpperCase() + a.slice(1)).replace('.', ': ');

/** Every step that was recorded, newest first: who, where, and what was undone. For looking into what happened. */
export function AdminLog({ stamp }: { stamp: number }) {
  const [q, setQ] = useState(''), [rows, setRows] = useState<LogRow[] | null>(null), [more, setMore] = useState(true), [fault, setFault] = useState('');
  useEffect(() => {
    let on = true; const wait = setTimeout(() => void adminLog(q).then((r) => { if (on) { setRows(r); setMore(r.length === 200); setFault(''); } }).catch(() => { if (on) setFault('The admin log could not be read. Try again in a moment.'); }), q ? 250 : 0);
    return () => { on = false; clearTimeout(wait); };
  }, [q, stamp]);
  const older = () => rows && void adminLog(q, rows.at(-1)!.seq).then((r) => { setRows([...rows, ...r]); setMore(r.length === 200); setFault(''); }).catch(() => setFault('The older steps could not be read. Try again in a moment.'));
  return (
    <div className="adminlog">
      <div className="tools"><input type="search" aria-label="Find in the admin log" placeholder="Find a device, person or step" value={q} onChange={(e) => setQ(e.target.value)} spellCheck={false} autoComplete="off" />
        <Hint>Every step, newest first, with who did it and at which computer. Struck through: undone later.</Hint></div>
      {fault && <p className="refused" role="alert">{fault}</p>}
      <table>
        <thead><tr><th>When</th><th>Who</th><th>Step</th><th>Device</th><th>Person</th><th>Note</th></tr></thead>
        <tbody>{(rows ?? []).map((r) => (
          <tr key={r.seq} className={r.undone ? 'undone' : ''}>
            <td>{localTime(r.at)}</td><td>{r.operator} <small>{r.station}</small></td><td>{r.undo ? `Undo: ${step(r.action)}` : step(r.action)}</td>
            <td className="mono">{r.asset || r.serial}</td><td>{r.person}</td><td title={r.note}>{r.note}</td>
          </tr>
        ))}</tbody>
      </table>
      {rows && rows.length === 0 && <p className="none">{q ? 'Nothing fits that.' : 'Nothing has been recorded yet.'}</p>}
      {rows && more && rows.length > 0 && <button onClick={older}>Show older</button>}
    </div>
  );
}
