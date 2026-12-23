import { useEffect, useRef, useState, type KeyboardEvent, type RefObject } from 'react';
import type { FormField, Question } from './api';
import type { Send } from './App';
import { scanLength, useTyping } from './typing';


/**
 * Several things to fill in at once. Only a scan box takes a barcode: scanned anywhere else, the barcode is taken out
 * again and its Enter does nothing, so a scan never presses a button here.
 *
 * Where every box is for a scan, one after another, a scan that got lost would put each one after it in the wrong box,
 * and save a label with another device's serial. So it stops until somebody clicks. `lost` outlives the form: one can
 * get lost while an answer is on its way, and the next form has to know.
 */
export function FormBody({ ask, gapMs, cuts, lost, send }: { ask: Question; gapMs: number; cuts: number; lost: RefObject<boolean>; send: Send }) {
  const fields = ask.fields!;
  const [values, setValues] = useState<Record<string, string>>(() => Object.fromEntries(fields.map((f) => [f.name, f.value])));
  const [ignored, setIgnored] = useState(false);
  const inTurn = fields.length > 1 && fields.every((f) => f.kind === 'scan');
  const [missed, setMissed] = useState(inTurn && lost.current);
  const busy = useRef(false);
  const typed = useRef(new Set<string>());
  const typing = useTyping(gapMs);
  const box = useRef<HTMLDivElement>(null);
  const set = (name: string, value: string) => { setValues((v) => ({ ...v, [name]: value })); setIgnored(false); };
  const missing = fields.some((f) => f.required && !values[f.name].trim());

  // The first empty box to write in, or the dialog itself: never a button.
  useEffect(() => {
    if (missed) { box.current?.focus(); return; }
    const first = fields.find((f) => (f.kind === 'text' || f.kind === 'digits' || f.kind === 'scan' || f.kind === 'lines') && !f.value && (f.required || fields.length === 1));
    (first ? box.current?.querySelector<HTMLElement>(`[name="${first.name}"]`) : fields.length === 1 && box.current?.querySelector<HTMLElement>('input[type=radio]:checked') || box.current)?.focus();
  }, [missed]);
  useEffect(() => { if (lost.current && inTurn) setMissed(true); lost.current = false; }, [ask]);
  const before = useRef(cuts);
  useEffect(() => { if (ask.ignored > 0 || cuts > before.current) { before.current = cuts; setIgnored(true); if (inTurn) setMissed(true); } }, [ask.ignored, cuts]);
  const again = () => { setValues(Object.fromEntries(fields.map((f) => [f.name, '']))); typed.current.clear(); typing.reset(); setIgnored(false); setMissed(false); };

  const submit = () => {
    if (missing || missed || busy.current) return;
    busy.current = true;
    void send('fill', { id: ask.id, values, typed: [...typed.current] }).then(() => { busy.current = false; });
  };

  const keys = (e: KeyboardEvent) => {
    if (e.key === 'Escape') { e.preventDefault(); void send('answer', { id: ask.id, value: null }); return; }
    if (inTurn && (missed || busy.current)) { e.preventDefault(); if (busy.current && (e.key.length === 1 || e.key === 'Enter')) lost.current = true; return; }
    if (e.key === 'Tab') {
      // Round and round inside the form.
      const all = [...box.current!.querySelectorAll<HTMLElement>('input, textarea, button:not(:disabled)')];
      const at = all.indexOf(document.activeElement as HTMLElement);
      if (e.shiftKey ? at <= 0 : at === all.length - 1) { e.preventDefault(); all[e.shiftKey ? all.length - 1 : 0]?.focus(); }
      typing.reset();
      return;
    }
    if (e.key !== 'Enter') { typing.key(e); return; }
    const at = document.activeElement;
    if (at instanceof HTMLTextAreaElement) { typing.reset(); return; }             // a new line
    const field = at instanceof HTMLInputElement ? fields.find((f) => f.name === at.name) : undefined;
    const burst = typing.burst();
    if (field?.kind === 'scan') {
      e.preventDefault();
      if (typing.typed()) typed.current.add(field.name); else typed.current.delete(field.name);
      // Scanned or typed, on to the next empty box. When all of them are for scans, the last one sends it.
      const next = fields.slice(fields.indexOf(field) + 1).find((f) => (f.kind === 'scan' || f.kind === 'text') && !values[f.name]);
      if (next && (missing || burst >= scanLength)) box.current!.querySelector<HTMLElement>(`[name="${next.name}"]`)?.focus();
      else if (fields.length === 1 || burst < scanLength || fields.every((f) => f.kind === 'scan')) submit();
    } else if (burst >= scanLength) {
      e.preventDefault(); setIgnored(true);
      if (field && (field.kind === 'text' || field.kind === 'digits')) setValues((v) => ({ ...v, [field.name]: v[field.name].slice(0, Math.max(0, v[field.name].length - burst)) }));
    } else if (field) { e.preventDefault(); submit(); }
    typing.reset();
  };

  return (
    <div className="veil">
      <div className="dialog form" role="dialog" aria-modal="true" aria-labelledby="ask-title" aria-describedby="ask-text" tabIndex={-1} ref={box} onKeyDownCapture={keys} onPasteCapture={() => typing.mark()}>
        <h2 id="ask-title">{ask.title}</h2>
        <p id="ask-text">{ask.text}</p>
        {fields.map((f) => <Entry key={f.name} field={f} values={values} set={set} off={missed} fresh={() => typing.reset()} left={() => { if (typing.typed()) typed.current.add(f.name); typing.reset(); }} />)}
        {missed && <p className="refused" role="alert">A scan was missed. Start again with the label of the device in your hand.</p>}
        {ask.error && !missed && <p className="refused" role="alert">{ask.error}</p>}
        <div className="answers">
          <p className={ignored ? 'ignored' : ''}>{ignored && !missed ? 'A scan was ignored. Finish this first, then scan again.' : ''}</p>
          {ask.no && <button onClick={() => void send('answer', { id: ask.id, value: null })}>{ask.no}</button>}
          {missed ? <button className="main" onClick={again}>Start again</button> : <button className="main" disabled={missing} onClick={submit}>{ask.yes}</button>}
        </div>
      </div>
    </div>
  );
}

function Entry({ field: f, values, set, off, fresh, left }: { off: boolean; field: FormField; values: Record<string, string>; set: (name: string, value: string) => void; fresh: () => void; left: () => void }) {
  const value = values[f.name];
  const options = f.options.filter((o) => { const [name, is] = o.when.split('='); return !o.when || values[name] === is; });
  if (f.kind === 'qr') return <Qr rows={f.value.split('\n')} label={f.label} />;
  if (f.kind === 'check') return <label className="tick"><input type="checkbox" name={f.name} checked={value === 'true'} onChange={(e) => set(f.name, String(e.target.checked))} />{f.label}</label>;
  if (f.kind === 'choice') return (
    <fieldset className={options.some((o) => o.text.length > 26) ? 'choices long' : 'choices'}>
      <legend>{f.label}</legend>
      {options.map((o) => <label key={o.value}><input type="radio" name={f.name} value={o.value} checked={value === o.value} onChange={() => set(f.name, o.value)} /><span>{o.text}</span></label>)}
    </fieldset>
  );
  if (f.kind === 'many') {
    if (!options.length) return null;
    const ticked = value ? value.split('\n') : [], shown = options.map((o) => o.value), all = shown.every((v) => ticked.includes(v));
    return (
      <fieldset className="choices many">
        <legend>{f.label} <button type="button" className="link" onClick={() => set(f.name, [...ticked.filter((v) => !shown.includes(v)), ...(all ? [] : shown)].join('\n'))}>{all ? 'Untick all' : 'Tick all'}</button></legend>
        <div>{options.map((o) => <label key={o.value}><input type="checkbox" name={f.name} value={o.value} checked={ticked.includes(o.value)} onChange={(e) => set(f.name, (e.target.checked ? [...ticked, o.value] : ticked.filter((v) => v !== o.value)).join('\n'))} /><span>{o.text}</span></label>)}</div>
      </fieldset>
    );
  }
  if (f.kind === 'lines') return <label className="field">{f.label}<textarea name={f.name} value={value} rows={9} spellCheck={false} onChange={(e) => set(f.name, e.target.value)} /></label>;
  return (
    <div className="entrybox">
      <label className="field">{f.label}
        <input
          name={f.name} value={value} disabled={off} type={f.kind === 'when' ? 'datetime-local' : f.kind === 'pin' ? 'password' : 'text'} className={f.kind === 'scan' ? 'tag' : ''} inputMode={f.kind === 'digits' ? 'numeric' : undefined}
          autoComplete={f.kind === 'pin' ? 'new-password' : 'off'} spellCheck={f.kind === 'text'} maxLength={f.kind === 'when' ? undefined : f.kind === 'digits' ? 14 : 300} onFocus={fresh} onBlur={f.kind === 'scan' ? left : fresh} onChange={(e) => set(f.name, e.target.value)}
        />
      </label>
      {options.length > 0 && <div className="ideas">{options.map((o) => <button key={o.value} type="button" aria-pressed={value === o.value} onClick={() => set(f.name, o.value)}>{o.text}</button>)}</div>}
    </div>
  );
}

/** The setup card's QR code: big, black on white, with the quiet zone round it, so a barcode scanner reads it off the screen. */
function Qr({ rows, label }: { rows: string[]; label: string }) {
  const n = rows.length;
  let d = '';
  rows.forEach((row, y) => { for (let x = 0; x < row.length; x++) if (row[x] === '1') d += `M${x + 4} ${y + 4}h1v1h-1z`; });
  return (
    <svg className="qr" role="img" aria-label={label} viewBox={`0 0 ${n + 8} ${n + 8}`} shapeRendering="crispEdges">
      <rect width="100%" height="100%" fill="#fff" />
      <path d={d} fill="#000" />
    </svg>
  );
}
