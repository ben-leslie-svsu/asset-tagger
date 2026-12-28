import { useEffect, useRef, useState, type ReactNode } from 'react';
import { about, labelTemplates, openFolder, type LabelTemplate, type Row, type State } from './api';
import type { Send } from './App';
import { Window } from './Panels';
import { NameLabels } from './NameLabels';
import { unsavedSettings } from './SettingsPage';

/** Where a menu item goes: ATS-Next's own places, named for App to open. */
export interface MenuActs {
  /** A Manage tab. */
  tab: (tab: string) => void;
  /** Records, with one of its lists to bring in. */
  records: (kind: string) => void;
  /** Reports, with one report open. */
  report: (key: string) => void;
  /** A part of Settings, in its window. */
  part: (id: string) => void;
  /** A job worked on in its own list (an audit). */
  job: (text: string) => void;
  /** A sheet to print. */
  sheet: (sheet: ReactNode) => void;
}

interface Item { text: string; keys?: string; run?: () => void; checked?: boolean; disabled?: boolean; title?: string; sub?: Item[] }
type Entry = Item | '-';

const studentObjects = ['StudentName', 'StudentID', 'StudentIDBarcode'];

/**
 * The original ATS's menu bar (File, Reports, Fix, Setup, Help), with its items' names and shortcuts, over ATS-Next's own
 * places: each item opens where ATS-Next does that job. Items the original has that ATS-Next doesn't yet are left out.
 */
export function MenuBar({ state, rows, send, acts, blocked, focusScan }: { state: State; rows: Row[]; send: Send; acts: MenuActs; blocked: boolean; focusScan: () => void }) {
  const [open, setOpen] = useState<number | null>(null);
  const [win, setWin] = useState<'' | 'reprint' | 'keys' | 'about'>('');
  const [templates, setTemplates] = useState<LabelTemplate[]>([]);
  const bar = useRef<HTMLDivElement>(null);
  useEffect(() => { labelTemplates().then((t) => setTemplates(t.filter((x) => x.objects.some((o) => studentObjects.includes(o))).sort((a, b) => a.tape - b.tape || a.name.localeCompare(b.name)))).catch(() => setTemplates([])); }, []);
  const o = state.options;
  const option = (name: string, value: string) => void send('option', { name, value });
  // Going somewhere else asks first when a Settings window has changes not saved.
  const away = (f: () => void) => () => { if (!unsavedSettings()) f(); };
  const cur = o.nameLabelTemplate.trim().replace(/^[\\/]+/, '').toLowerCase();
  const twice = (t: LabelTemplate) => templates.filter((x) => x.tape === t.tape).length > 1;

  const menus: { text: string; key: string; items: Entry[] }[] = [
    { text: 'File', key: 'f', items: [
      { text: 'Import asset IDs...', keys: 'Ctrl+I', run: away(() => acts.records('assets')) },
      { text: 'Generate asset IDs...', run: away(() => acts.records('sequence')) },
      { text: 'Import student roster...', run: away(() => acts.records('students')) },
      { text: 'Student barcode sheets...', title: 'People, Print ID barcodes', run: away(() => acts.tab('People')) },
      '-',
      { text: 'Import staff list...', run: away(() => acts.records('staff')) },
      { text: 'Add staff member...', run: () => void send('do', { key: 's0', action: 'add' }) },
      '-',
      { text: 'Import existing devices...', run: away(() => acts.records('devices')) },
      { text: 'Add an existing device...', run: () => void send('do', { key: 'i0', action: 'add' }) },
      { text: 'Add existing devices by scanning...', run: () => void send('do', { key: 'i0', action: 'several' }) },
      '-',
      { text: 'Back up now', run: () => void send('backup') },
      { text: 'Restore from a backup...', title: 'Records, Backups', run: away(() => acts.tab('Records')) },
      { text: 'Open the station folder', run: () => void openFolder() },
    ] },
    { text: 'Reports', key: 'r', items: [
      { text: 'Audit devices (scan a pile)...', run: away(() => acts.job('Audit')) },
      '-',
      { text: 'All reports...', run: away(() => acts.tab('Reports')) },
      { text: 'Daily activity...', keys: 'Ctrl+H', title: "Today's hand-outs and check-ins, and the rest of the day's work", run: away(() => acts.report('activity')) },
      { text: 'Why devices came back...', run: away(() => acts.report('reasons')) },
      { text: 'Maintenance and touches...', run: away(() => acts.report('maintenance')) },
      { text: 'Grade report...', run: away(() => acts.report('grades')) },
      { text: 'Student device history...', title: 'People: open a student to see their devices over time', run: away(() => acts.tab('People')) },
      { text: 'Repeat repairs...', run: away(() => acts.report('repeat')) },
      { text: 'Loaners...', run: away(() => acts.tab('Loaners')) },
      { text: 'iPads and Macs in Jamf...', title: 'Records, iPads and Macs in Jamf', run: away(() => acts.tab('Records')) },
      '-',
      { text: 'Manage Chromebooks', keys: 'Ctrl+M', run: away(() => acts.tab('Devices')) },
      { text: 'Admin log', run: away(() => acts.tab('Admin log')) },
      '-',
      { text: 'Export for the asset system (serial, asset ID)', keys: 'Ctrl+E', run: away(() => acts.report('assetsystem')) },
    ] },
    { text: 'Fix', key: 'i', items: [
      { text: 'Reprint a label...', keys: 'Ctrl+R', run: () => setWin('reprint') },
      { text: 'Print name label...', run: () => acts.sheet(<NameLabels />) },
      { text: state.undo ? `Undo last: ${state.undo}` : 'Undo last', keys: 'Ctrl+Z', disabled: !state.undo || !!state.lock, run: () => void send('undo') },
      '-',
      { text: 'Undo an earlier hand-out or check-in...', title: 'Admin log: each action there can be undone', run: away(() => acts.tab('Admin log')) },
      '-',
      { text: 'Reassign or untag an asset ID...', title: 'Records, Existing devices, Fix asset tags; or open the device', run: away(() => acts.records('devices')) },
      { text: 'SolarWinds: check and update...', title: 'Records, SolarWinds', run: away(() => acts.tab('Records')) },
    ] },
    { text: 'Setup', key: 's', items: [
      { text: 'Labels...', keys: 'Ctrl+L', run: away(() => acts.part('labels')) },
      { text: 'Station settings...', run: away(() => acts.tab('Settings')) },
      '-',
      { text: 'Print a student label with every hand-out', checked: o.nameLabel, run: () => option('nameLabel', String(!o.nameLabel)) },
      { text: 'Student label size', sub: templates.length === 0 ? [{ text: 'No student label designs in templates\\Brother', disabled: true }]
        : templates.map((t) => ({ text: `${t.tape ? `${t.tape} mm (${(t.tape / 25.4).toFixed(1)} in)` : t.name}${t.tape && twice(t) ? ` - ${t.name}` : ''}`, checked: t.path.toLowerCase() === cur, run: () => option('nameLabelTemplate', t.path) })) },
      '-',
      { text: 'Bulk swap: check old devices in without asking', checked: o.bulkSwap, run: () => option('bulkSwap', String(!o.bulkSwap)) },
      { text: 'Bulk return: check devices in without the student', checked: o.bulkReturn, run: () => option('bulkReturn', String(!o.bulkReturn)) },
      '-',
      { text: 'Google sign-in...', run: away(() => acts.part('google')) },
      { text: 'Jamf sign-in...', run: away(() => acts.part('jamf')) },
      { text: 'SolarWinds sign-in...', run: away(() => acts.part('solarwinds')) },
      '-',
      { text: 'Office and sharing...', title: 'Front office desks and Sheets, tech desks, and the old station', run: away(() => acts.part('sharing')) },
    ] },
    { text: 'Help', key: 'h', items: [
      { text: 'Keyboard shortcuts', keys: 'F1', run: () => setWin('keys') },
      { text: 'About ATS-Next...', run: () => setWin('about') },
    ] },
  ];

  const run = (i: Item) => { if (i.disabled || !i.run) return; setOpen(null); i.run(); focusScan(); };
  const byKeys = (k: string) => menus.flatMap((m) => m.items).find((i): i is Item => i !== '-' && i.keys === k);

  // Clicking anywhere else closes the menu.
  useEffect(() => {
    if (open === null) return;
    const out = (e: MouseEvent) => { if (!bar.current?.contains(e.target as Node)) setOpen(null); };
    document.addEventListener('mousedown', out);
    return () => document.removeEventListener('mousedown', out);
  }, [open]);

  // The original's shortcuts, and Alt with a menu's letter to open it.
  const shortcuts = useRef<Record<string, () => void>>({});
  shortcuts.current = Object.fromEntries(['Ctrl+I', 'Ctrl+H', 'Ctrl+M', 'Ctrl+E', 'Ctrl+R', 'Ctrl+L', 'F1'].map((k) => [k.toLowerCase(), () => { const i = byKeys(k); if (i) run(i); }]));

  useEffect(() => {
    const down = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && open !== null) { e.preventDefault(); e.stopPropagation(); setOpen(null); focusScan(); return; }
      if (blocked || win || document.querySelector('.veil.window')) return;
      if (e.altKey && !e.ctrlKey && e.key.length === 1) { const n = menus.findIndex((m) => m.key === e.key.toLowerCase()); if (n >= 0) { e.preventDefault(); setOpen(n); } return; }
      const name = `${e.ctrlKey || e.metaKey ? 'ctrl+' : ''}${e.key.toLowerCase()}`;
      const f = !e.shiftKey && !e.altKey ? shortcuts.current[name] : undefined;
      if (f) { e.preventDefault(); e.stopPropagation(); f(); }
    };
    globalThis.addEventListener('keydown', down, true);
    return () => globalThis.removeEventListener('keydown', down, true);
  });

  const entry = (e: Entry, n: number): ReactNode => e === '-' ? <li key={`-${n}`} role="separator" /> : (
    <li key={e.text} role="none" className={e.sub ? 'has-sub' : ''}>
      <button role={e.checked !== undefined ? 'menuitemcheckbox' : 'menuitem'} aria-checked={e.checked} disabled={e.disabled} title={e.title} aria-haspopup={e.sub ? 'menu' : undefined} onClick={() => run(e)}>
        <i className="tick">{e.checked ? '✓' : ''}</i><span>{e.text}</span>{e.keys && <kbd>{e.keys}</kbd>}{e.sub && <i className="more">▸</i>}
      </button>
      {e.sub && <ul role="menu" aria-label={e.text}>{e.sub.map(entry)}</ul>}
    </li>
  );

  return (
    <>
      <div className="menubar" role="menubar" aria-label="Menu" ref={bar}>
        {menus.map((m, n) => (
          <div key={m.text} className={open === n ? 'menu open' : 'menu'}>
            <button role="menuitem" aria-haspopup="menu" aria-expanded={open === n} onClick={() => setOpen(open === n ? null : n)} onMouseEnter={() => { if (open !== null) setOpen(n); }}>
              {m.text.slice(0, m.text.toLowerCase().indexOf(m.key))}<u>{m.text[m.text.toLowerCase().indexOf(m.key)]}</u>{m.text.slice(m.text.toLowerCase().indexOf(m.key) + 1)}
            </button>
            {open === n && <ul role="menu" aria-label={m.text}>{m.items.map(entry)}</ul>}
          </div>
        ))}
      </div>
      {win === 'reprint' && <Reprint rows={rows} send={send} close={() => { setWin(''); focusScan(); }} />}
      {win === 'keys' && <Shortcuts close={() => { setWin(''); focusScan(); }} />}
      {win === 'about' && <About state={state} close={() => { setWin(''); focusScan(); }} />}
    </>
  );
}

/** Fix, Reprint a label: by asset ID or serial, as the original asks. */
function Reprint({ rows, send, close }: { rows: Row[]; send: Send; close: () => void }) {
  const [text, setText] = useState('');
  const [said, setSaid] = useState('');
  const t = text.trim().toLowerCase();
  const found = t ? rows.find((r) => r.key[0] === 'd' && (r.asset.toLowerCase() === t || r.serial.toLowerCase() === t)) : undefined;
  const print = () => {
    if (!found) { setSaid(t ? `No device has the asset ID or serial ${text.trim()}.` : 'Type or scan the asset ID or serial.'); return; }
    if (!found.asset) { setSaid(`${found.serial} has no asset ID, so there is no label to print.`); return; }
    void send('label', { id: Number(found.key.slice(1)) }); close();
  };
  return (
    <Window title="Reprint a label" onClose={close} foot={<><button onClick={close}>Cancel</button><button className="main" onClick={print}>Print</button></>}>
      <form className="part" onSubmit={(e) => { e.preventDefault(); print(); }}>
        <label className="field">Asset ID or serial <input autoFocus value={text} autoComplete="off" spellCheck={false} onChange={(e) => { setText(e.target.value); setSaid(''); }} /></label>
        {found && <p>{found.asset} (serial {found.serial}){found.who && `, with ${found.who}`}.</p>}
        {said && <p className="refused" role="alert">{said}</p>}
      </form>
    </Window>
  );
}

const keys: [string, string][] = [
  ['F2', 'Check out only'], ['F3', 'Check in only'], ['F4', 'Manage'], ['Esc', 'Close the device or person that is open'],
  ['Ctrl+Z', 'Undo last'], ['Ctrl+I', 'Import asset IDs'], ['Ctrl+H', 'Daily activity (today\'s hand-outs and check-ins)'], ['Ctrl+M', 'Manage Chromebooks'],
  ['Ctrl+E', 'Export for the asset system'], ['Ctrl+R', 'Reprint a label'], ['Ctrl+L', 'Labels'], ['F1', 'These shortcuts'],
  ['Alt+F, R, I, S, H', 'Open the File, Reports, Fix, Setup or Help menu'],
];

function Shortcuts({ close }: { close: () => void }) {
  return (
    <Window title="Keyboard shortcuts" onClose={close} foot={<button onClick={close}>Done</button>}>
      <table className="shortcuts"><tbody>{keys.map(([k, what]) => <tr key={k}><th><kbd>{k}</kbd></th><td>{what}</td></tr>)}</tbody></table>
    </Window>
  );
}

function About({ state, close }: { state: State; close: () => void }) {
  const [info, setInfo] = useState<{ folder: string; built: string } | null>(null);
  useEffect(() => { about().then(setInfo).catch(() => setInfo(null)); }, []);
  return (
    <Window title="About ATS-Next" onClose={close} foot={<button onClick={close}>Done</button>}>
      <dl className="facts">
        <dt>Program</dt><dd>ATS-Next{info?.built && `, built ${info.built}`}</dd>
        <dt>Records</dt><dd>{info?.folder ?? ''}</dd>
        <dt>Station</dt><dd>{state.station}</dd>
        <dt>Copy</dt><dd>{state.practice ? (state.demo ? 'Practice, made-up records' : 'Practice') : 'Live'}</dd>
      </dl>
    </Window>
  );
}
