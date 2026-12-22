import { useEffect, useRef, useState, type KeyboardEvent } from 'react';
import type { FormField, Question } from './api';
import type { Send } from './App';
import { useTyping } from './typing';

const scanLength = 6;

/**
 * Several things to fill in at once. Only a scan box takes a barcode: scanned anywhere else, the barcode is taken out
 * again and its Enter does nothing, so a scan never presses a button here.
 */
export function FormBody({ ask, gapMs, cuts, send }: { ask: Question; gapMs: number; cuts: number; send: Send }) {
  const fields = ask.fields!;
  const [values, setValues] = useState<Record<string, string>>(() => Object.fromEntries(fields.map((f) => [f.name, f.value])));
  const [ignored, setIgnored] = useState(false);
  const typed = useRef(new Set<string>());
  const typing = useTyping(gapMs);
  const box = useRef<HTMLDivElement>(null);
  const set = (name: string, value: string) => { setValues((v) => ({ ...v, [name]: value })); setIgnored(false); };
  const missing = fields.some((f) => f.required && !values[f.name].trim());

  // The first empty box to write in, or the dialog itself: never a button.
  useEffect(() => {
    const first = fields.find((f) => (f.kind === 'text' || f.kind === 'digits' || f.kind === 'scan' || f.kind === 'lines') && !f.value && (f.required || fields.length === 1));
    (first ? box.current?.querySelector<HTMLElement>(`[name="${first.name}"]`) : box.current)?.focus();
  }, []);
  const before = useRef(cuts);
  useEffect(() => { if (ask.ignored > 0 || cuts > before.current) setIgnored(true); }, [ask.ignored, cuts]);

  const submit = () => { if (!missing) void send('fill', { id: ask.id, values, typed: [...typed.current] }); };

  const keys = (e: KeyboardEvent) => {
    if (e.key === 'Escape') { e.preventDefault(); void send('answer', { id: ask.id, value: null }); return; }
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
      <div className="dialog form" role="dialog" aria-modal="true" aria-labelledby="ask-title" aria-describedby="ask-text" tabIndex={-1} ref={box} onKeyDownCapture={keys}>
        <h2 id="ask-title">{ask.title}</h2>
        <p id="ask-text">{ask.text}</p>
        {fields.map((f) => <Entry key={f.name} field={f} values={values} set={set} fresh={() => typing.reset()} left={() => { if (typing.typed()) typed.current.add(f.name); typing.reset(); }} />)}
        {ask.error && <p className="refused" role="alert">{ask.error}</p>}
        <div className="answers">
          <p className={ignored ? 'ignored' : ''}>{ignored ? 'A scan was ignored. Finish this first, then scan again.' : ''}</p>
          <button onClick={() => void send('answer', { id: ask.id, value: null })}>{ask.no}</button>
          <button className="main" disabled={missing} onClick={submit}>{ask.yes}</button>
        </div>
      </div>
    </div>
  );
}

function Entry({ field: f, values, set, fresh, left }: { field: FormField; values: Record<string, string>; set: (name: string, value: string) => void; fresh: () => void; left: () => void }) {
  const value = values[f.name];
  const options = f.options.filter((o) => { const [name, is] = o.when.split('='); return !o.when || values[name] === is; });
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
          name={f.name} value={value} type={f.kind === 'when' ? 'datetime-local' : 'text'} className={f.kind === 'scan' ? 'tag' : ''} inputMode={f.kind === 'digits' ? 'numeric' : undefined}
          autoComplete="off" spellCheck={f.kind === 'text'} maxLength={f.kind === 'when' ? undefined : f.kind === 'digits' ? 14 : 300} onFocus={fresh} onBlur={f.kind === 'scan' ? left : fresh} onChange={(e) => set(f.name, e.target.value)}
        />
      </label>
      {options.length > 0 && <div className="ideas">{options.map((o) => <button key={o.value} type="button" aria-pressed={value === o.value} onClick={() => set(f.name, o.value)}>{o.text}</button>)}</div>}
    </div>
  );
}
