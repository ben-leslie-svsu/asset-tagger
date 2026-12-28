import { useEffect, useRef, useState, type RefObject, useId } from 'react';
import { labelTemplates, people, type Everything, type LabelTemplate, type Person, type State } from './api';
import type { Send } from './App';
import { useTyping } from './typing';
import { windowOpen, windowsChanged } from './Panels';
import { Hint } from './Hint';

function prompt(s: State): string {
  if (s.lock) return 'Scans are locked: choose a button below';
  if (s.hold?.kind === 'label') return `Now scan the serial of ${s.hold.name}`;
  if (s.mode === 'Cart') return !s.cart ? "Scan a cart's label" : s.cart.counting ? 'Scan every device in the cart' : s.cart.slot ? `Scan the device for slot ${s.cart.slot}` : 'Scan a device to put it in the cart';
  if (s.signIn.needed) return 'Sign in at the top right to start';
  if (s.mode === 'Desk') return s.hold?.kind === 'loaner' ? `Scan the device ${s.hold.name} is handing in, or choose No, just the loaner` : s.hold?.kind === 'person' ? `Now scan a loaner for ${s.hold.name}` : s.hold ? `Now scan the student who gets ${s.hold.name}` : 'Scan a student card, a loaner or a broken device';
  if (s.mode === 'Auto') return s.hold?.kind === 'person' ? `Now scan the device for ${s.hold.name}` : s.hold && s.banner.main.startsWith('RETURNING') ? `Now scan the student returning ${s.hold.name}` : s.hold ? `A student card now hands out ${s.hold.name}` : 'Scan a student card or a device';
  if (s.mode === 'Collect') return s.collection ? 'Scan each device as it comes in' : 'Start or pick a collection day below';
  if (s.mode === 'Batch') return 'Scan each device onto the list';
  if (s.mode === 'Recycle') return s.recycle ? 'Scan each device in the pile' : 'Start or pick a recycling list below';
  if (s.mode === 'Audit') return s.hold ? `Now scan the serial on the maker's sticker of ${s.hold.name}` : !s.audit ? 'Start or pick an audit below' : s.options.checkLabels ? 'Scan the asset tag on the device' : 'Scan each device';
  if (s.mode === 'Tag') return 'Scan the serial number on the box';
  if (s.mode === 'Look') return 'Look up';
  if (s.mode === 'CheckIn') return s.options.bulkReturn ? 'Bulk return: scan each device coming back' : s.hold ? `Now scan the student returning ${s.hold.name}` : 'Scan the device, then the student';
  return s.hold?.kind === 'person' ? `Now scan the device for ${s.hold.name}` : s.hold ? `Now scan the student for ${s.hold.name}` : 'Scan the student card, then the device';
}

/** The devices in the list whose asset ID or serial has the text typed in the scan box. */
export interface Matches { text: string; n: number; only?: string; exact: boolean }

/** Check out and Check in: the scan box is the list's search box too. */
interface OneBox { set: (text: string) => void; slot: (el: HTMLDivElement | null) => void; matches: RefObject<Matches | null>; clear: number }

export function ScanBar({ state, all, box, send, blocked, onCancel, find, onOptions }: { state: State; all: Everything; box: RefObject<HTMLInputElement | null>; send: Send; blocked: boolean; onCancel?: () => void; find?: OneBox; onOptions?: () => void }) {
  const [text, setText] = useState('');
  const [hint, setHint] = useState('');
  const [focused, setFocused] = useState(true);
  const [windowUp, setWindowUp] = useState(windowOpen);
  useEffect(() => { const seen = () => setWindowUp(windowOpen()); window.addEventListener(windowsChanged, seen); return () => window.removeEventListener(windowsChanged, seen); }, []);
  const [found, setFound] = useState<Person[]>([]);
  const [pick, setPick] = useState(-1);
  const typing = useTyping(all.typedGapMs);
  const latest = useRef(0);

  // The start of a scan that a question cut short.
  useEffect(() => { if (state.ask) { setText(''); typing.reset(); } }, [state.ask?.id]);

  // Several people fit: what was typed comes back, to go on with.
  useEffect(() => { if (state.keepText) { setText((t) => t || state.keepText); typing.mark(); find?.set(state.keepText); } }, [state.keepText, state.banner.id]);

  // "Clear the search" under the list.
  useEffect(() => { if (find?.clear) { setText(''); setHint(''); typing.reset(); find.set(''); } }, [find?.clear]);
  // Leaving Check out and Check in takes the filter away with it.
  useEffect(() => { if (!find) setHint(''); }, [!find]);

  // Names to pick from, for somebody typing. A scan is over before this starts.
  const suggest = (state.mode === 'HandOut' || state.mode === 'CheckIn' || state.mode === 'Desk' || state.mode === 'Auto') && !state.options.bulkReturn && text.trim().length >= 2;
  useEffect(() => {
    const n = ++latest.current;
    setPick(-1);
    if (!suggest) { setFound([]); return; }
    const t = setTimeout(() => { people(text).then((p) => { if (n === latest.current) setFound(p); }).catch(() => {}); }, 140);
    return () => clearTimeout(t);
  }, [text, suggest]);

  const submit = (value: string, typed: boolean) => {
    latest.current++;
    setText(''); setFound([]); setHint(''); typing.reset(); find?.set('');
    if (value.trim()) void send('scan', { text: value, typed });
  };
  // Typed by hand where the box finds in the list too: Enter acts only on what names one device or person.
  // Decided at once, so a scan straight after it is never held up. A student or a name goes to ATS as typed.
  const enter = (value: string) => {
    const typed = typing.typed(), m = find?.matches.current, v = value.trim().toLowerCase();
    if (!find || !typed || !m || m.text !== v || m.exact || m.n === 0 || found.length > 0) { submit(value, typed); return; }
    if (m.n === 1 && m.only) submit(m.only, true);
    else setHint(`${m.n.toLocaleString('en')} devices fit '${value.trim()}': keep typing, or open one in the list`);
  };
  const choose = (p: Person) => submit(`${p.name} (${p.id})`, true);

  // A window (Settings, a device's history) was opened on purpose: the bar rests in grey instead of warning. A scan still comes here (typing.ts).
  const resting = !focused && !blocked && windowUp;
  return (
    <section className={`scan ${focused || blocked ? '' : resting ? 'resting' : 'away'}`} aria-label="Scan">
      <div className="entry">
        <label htmlFor="scan">{resting ? 'A window is open. A scan still works' : !(focused || blocked) ? 'Not ready: click the box to scan' : hint || prompt(state)}</label>
        <input
          id="scan" ref={box} value={text} autoComplete="off" spellCheck={false} disabled={blocked} placeholder={find ? 'Scan, or type to find in the list' : state.mode === 'Look' ? 'Scan or type an asset tag, serial, card or name' : undefined}
          role="combobox" aria-expanded={found.length > 0} aria-controls="people" aria-activedescendant={pick >= 0 ? `person-${pick}` : undefined}
          onFocus={() => setFocused(true)} onBlur={() => setFocused(false)} onPaste={() => typing.mark()}
          onChange={(e) => { const v = e.target.value; setText(v); setHint(''); if (v === '') typing.reset(); find?.set(v.trim() && typing.typed() ? v : ''); }}
          onKeyDown={(e) => {
            typing.key(e);
            if (e.key === 'Enter') { e.preventDefault(); if (pick >= 0) choose(found[pick]); else enter(e.currentTarget.value); }
            // An Esc that closed a window over the page cancels nothing else.
            else if (e.key === 'Escape') { if (e.nativeEvent.defaultPrevented) return; e.preventDefault(); if (text) { setText(''); setHint(''); typing.reset(); find?.set(''); } else { void send('cancel'); onCancel?.(); } }
            else if (e.key === 'ArrowDown' && found.length) { e.preventDefault(); setPick((pick + 1) % found.length); }
            else if (e.key === 'ArrowUp' && found.length) { e.preventDefault(); setPick((pick <= 0 ? found.length : pick) - 1); }
          }}
        />
        {found.length > 0 && (
          <ul id="people" role="listbox" aria-label="Students and staff">
            {found.map((p, i) => (
              <li key={p.id} id={`person-${i}`} role="option" aria-selected={i === pick} onMouseDown={(e) => { e.preventDefault(); choose(p); }}>
                <b>{p.name}</b><span className="tag">{p.id}</span><small>{p.info}</small>
              </li>
            ))}
          </ul>
        )}
      </div>
      {find && <div className="scan-filter" ref={find.slot} />}
      {state.hold && <Hold key={`${state.banner.id}`} hold={state.hold} cancel={() => void send('cancel')} />}
      {!state.office && <Options state={state} all={all} send={send} onOptions={onOptions} />}
    </section>
  );
}

function Hold({ hold, cancel }: { hold: NonNullable<State['hold']>; cancel: () => void }) {
  const [left, setLeft] = useState(hold.seconds);
  useEffect(() => { const t = setInterval(() => setLeft((s) => Math.max(0, s - 1)), 1000); return () => clearInterval(t); }, []);
  return (
    <div className="hold">
      <span>{hold.kind === 'person' || hold.kind === 'loaner' ? 'Waiting for a device' : hold.kind === 'label' || hold.kind === 'sticker' ? 'Waiting for its serial' : 'Waiting for a student'}{hold.seconds > 0 && <time className={left <= 15 ? 'short' : ''}>{Math.floor(left / 60)}:{String(left % 60).padStart(2, '0')}</time>}</span>
      <b>{hold.name}</b><small>{hold.detail}</small>
      {hold.seconds > 0 && <i className={`drain ${left <= 15 ? 'short' : ''}`} style={{ width: `${(left / hold.seconds) * 100}%` }} aria-hidden="true" />}
      <button onClick={cancel} aria-label={`Stop waiting for ${hold.name}`}>Cancel<kbd>Esc</kbd></button>
    </div>
  );
}

/**
 * The switches for a stretch of work (Bulk swap, Bulk return, Tag's fields...) are in Settings (PLANS.md, one scan desk).
 * Whatever is on, and so changes what every scan does, shows as a chip beside the scan box: the chip turns it off, and
 * Options opens Settings.
 */
export function WorkOptions({ state, all, send }: { state: State; all: Everything; send: Send }) {
  const o = state.options;
  const set = (name: string, value: string) => void send('option', { name, value });
  return (
    <section className="work-options" aria-label="For this stretch of work">
      <h2>For this stretch of work</h2>
      <p>These change what scans do until you turn them off or the program closes. Whatever is on shows as a chip beside the scan box; the chip turns it off.</p>
      <h3>Hand out</h3>
      <div className="options-menu">
        <Switch text="Bulk swap" hint="A student's old device comes off them without asking, and is marked Not returned" on={o.bulkSwap} set={(v) => set('bulkSwap', v)} />
        <Switch text="Loans due today" hint="A loaner lent now is due back at the end of the day. Off: no due date" on={o.loansDue} set={(v) => set('loansDue', v)} />
      </div>
      <h3>Check in</h3>
      <div className="options-menu"><Switch text="Bulk return" hint="Check devices in without scanning the student" on={o.bulkReturn} set={(v) => set('bulkReturn', v)} /></div>
      <h3>Tag new devices</h3>
      <div className="options-menu">
        <Choice text="Type" value={o.tagType} from={all.types} set={(v) => set('tagType', v)} />
        {all.buildings.length > 0 && <Choice text="School" value={o.tagBuilding} from={['', ...all.buildings]} set={(v) => set('tagBuilding', v)} />}
        {state.mode === 'Tag' && <Field text="Serial must contain" value={o.serialMustContain} set={(v) => set('serialMustContain', v)}
          hint="Optional, for this batch only: a scan without it is refused, so a UPC or part-number barcode isn't tagged by mistake. Several: separate with commas." />}
      </div>
      <h3>Audit</h3>
      <div className="options-menu"><Switch text="Check labels" hint="Two scans a device: its asset tag, then the serial on the maker's sticker, to see that the tag is on the right one" on={o.checkLabels} set={(v) => set('checkLabels', v)} /></div>
      <h3>Hand out, check in and tagging</h3>
      <div className="options-menu"><Field text="Batch / PO" value={o.batch} set={(v) => set('batch', v)} /></div>
    </section>
  );
}

/** Options opens the same switches over the job, so nothing waiting is dropped; All settings goes to the page. */
function Options({ state, all, send, onOptions }: { state: State; all: Everything; send: Send; onOptions?: () => void }) {
  const o = state.options, m = state.mode;
  const set = (name: string, value: string) => void send('option', { name, value });
  const [open, setOpen] = useState(false);
  // A scan, or anything else that brings news, closes it: the banner's buttons are under it.
  useEffect(() => setOpen(false), [state.banner.id]);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const away = (e: MouseEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    document.addEventListener('mousedown', away);
    return () => document.removeEventListener('mousedown', away);
  }, [open]);
  const close = () => { setOpen(false); document.getElementById('scan')?.focus(); };
  const batch = !['Cart', 'Collect', 'Audit', 'Recycle', 'Batch', 'Look'].includes(m);
  const chips: [string, (() => void) | null][] = [];
  if ((m === 'HandOut' || m === 'Auto') && o.loansDue) chips.push(['Loans due today', () => set('loansDue', 'false')]);
  if (m === 'Audit' && o.checkLabels) chips.push(['Checking labels', () => set('checkLabels', 'false')]);
  if (m === 'Tag') chips.push([`Type: ${o.tagType}`, null]);
  if (m === 'Tag' && o.tagBuilding) chips.push([`School: ${o.tagBuilding}`, null]);
  if (m === 'Tag' && o.serialMustContain) chips.push([`Serial has ${o.serialMustContain}`, () => set('serialMustContain', '')]);
  if (batch && o.batch) chips.push([`Batch / PO: ${o.batch}`, () => set('batch', '')]);
  return (
    <div className="options" ref={box} onKeyDown={(e) => { if (open && e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); } }}>
      <TopSwitches state={state} set={(name, value) => { set(name, value); document.getElementById('scan')?.focus(); }} />
      {chips.map(([text, off]) => off
        ? <button key={text} className="chip-on" title={`Turn off: ${text}`} onClick={() => { off(); document.getElementById('scan')?.focus(); }}>{text}<span aria-hidden="true">✕</span></button>
        : <button key={text} className="chip-on fixed" title="Change it in Options" onClick={() => setOpen(true)}>{text}</button>)}
      <button className="options-button" aria-haspopup="true" aria-expanded={open} title="The switches for a stretch of work (they are in Settings too)" onClick={() => setOpen(!open)}>Options<span aria-hidden="true" className="caret">▾</span></button>
      {open && (
        <div className="options-menu work-pop" role="group" aria-label="Options">
          <WorkOptions state={state} all={all} send={send} />
          {onOptions && <button className="link" onClick={() => { setOpen(false); onOptions(); }}>All settings</button>}
        </div>
      )}
    </div>
  );
}

/**
 * On the top row while handing out and checking in, always in view: Bulk swap (Hand out), Bulk return (Check in), and
 * the student label printed with each hand-out with its size (Hand out, and Check in/out where a scan can be a hand-out).
 */
function TopSwitches({ state, set }: { state: State; set: (name: string, value: string) => void }) {
  const o = state.options, m = state.mode;
  const handing = m === 'HandOut' || m === 'Auto';
  if (!handing && m !== 'CheckIn') return null;
  return (
    <div className="top-switches" role="group" aria-label="Hand out and check in switches">
      {m === 'HandOut' && <Switch text="Bulk swap" hint="A student's old device comes off them without asking, and is marked Not returned" on={o.bulkSwap} set={(v) => set('bulkSwap', v)} />}
      {m === 'CheckIn' && <Switch text="Bulk return" hint="Check devices in without scanning the student" on={o.bulkReturn} set={(v) => set('bulkReturn', v)} />}
      {handing && <Switch text="Student label" hint="Each hand-out prints the student's name label on the Brother. Saved: it stays on until you turn it off" on={o.nameLabel} set={(v) => set('nameLabel', v)} />}
      {handing && <LabelSize now={o.nameLabelTemplate} set={(p) => set('nameLabelTemplate', p)} />}
    </div>
  );
}

const studentObjects = ['StudentName', 'StudentID', 'StudentIDBarcode'];

/** The student label's size: the name label templates found, by tape width. Picking one saves it. */
function LabelSize({ now, set }: { now: string; set: (path: string) => void }) {
  const [all, setAll] = useState<LabelTemplate[]>([]);
  useEffect(() => { labelTemplates().then((t) => setAll(t.filter((x) => x.objects.some((o) => studentObjects.includes(o))).sort((a, b) => a.tape - b.tape || a.name.localeCompare(b.name)))).catch(() => setAll([])); }, []);
  const cur = now.trim().replace(/^[\\/]+/, '');
  const listed = all.some((t) => t.path.toLowerCase() === cur.toLowerCase());
  const twice = (t: LabelTemplate) => all.filter((x) => x.tape === t.tape).length > 1;
  if (all.length === 0 && !cur) return null;
  return (
    <select className="label-size" aria-label="Student label size" title="The student label's design and tape size" value={listed ? all.find((t) => t.path.toLowerCase() === cur.toLowerCase())!.path : cur} onChange={(e) => set(e.target.value)}>
      {all.map((t) => <option key={t.path} value={t.path}>{t.tape ? `${t.tape} mm label` : t.name}{t.tape && twice(t) ? ` (${t.name})` : ''}</option>)}
      {!listed && cur && <option value={cur}>{cur.split(/[\\/]/).pop()}</option>}
    </select>
  );
}

function Switch({ text, hint, on, set }: { text: string; hint: string; on: boolean; set: (v: string) => void }) {
  return <button className="switch" role="switch" aria-checked={on} title={hint} onClick={() => set(String(!on))}><i />{text}</button>;
}

/** Saved when you leave the box or press Enter. */
function Field({ text, value, set, hint }: { text: string; value: string; set: (v: string) => void; hint?: string }) {
  const [now, setNow] = useState(value);
  const id = useId();
  useEffect(() => setNow(value), [value]);
  const save = () => { if (now !== value) set(now); };
  return <label className="field" htmlFor={id}><span>{text}{hint && <Hint>{hint}</Hint>}</span><input id={id} value={now} spellCheck={false} autoComplete="off" onChange={(e) => setNow(e.target.value)} onBlur={save} onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); save(); document.getElementById('scan')?.focus(); } else if (e.key === 'Escape') setNow(value); }} /></label>;
}

export function Choice({ text, value, from, set }: { text: string; value: string; from: string[]; set: (v: string) => void }) {
  return <label className="field">{text}<select value={value} onChange={(e) => { set(e.target.value); document.getElementById('scan')?.focus(); }}>{from.map((f) => <option key={f} value={f}>{f || 'Not set'}</option>)}</select></label>;
}
