import { useEffect, useRef, useState, type RefObject } from 'react';
import type { Question } from './api';
import type { Send } from './App';
import { FormBody } from './Form';
import { useTyping } from './typing';

/**
 * A question that has to be answered first. A Yes or No is only ever clicked: a scanner types and presses Enter,
 * and must never be able to take a device off a student. A scan while this is open is thrown away, and says so.
 */
export function Ask(props: { ask: Question; gapMs: number; cuts: number; lost: RefObject<boolean>; send: Send }) { return props.ask.kind === 'form' ? <FormBody {...props} /> : <Simple {...props} />; }

function Simple({ ask, gapMs, cuts, send }: { ask: Question; gapMs: number; cuts: number; send: Send }) {
  const [text, setText] = useState('');
  const [ignored, setIgnored] = useState(false);
  const typing = useTyping(gapMs);
  const panel = useRef<HTMLDivElement>(null); const entry = useRef<HTMLInputElement>(null);
  const yesNo = ask.kind === 'yesno';
  const answer = (value: string | null) => void send('answer', { id: ask.id, value });

  useEffect(() => { (yesNo ? panel.current : entry.current)?.focus(); }, [yesNo]);
  const before = useRef(cuts);
  useEffect(() => { if (ask.ignored > 0 || cuts > before.current) setIgnored(true); }, [ask.ignored, cuts]);

  const submit = () => {
    // A barcode is no reason for anything.
    if (ask.kind === 'reason' && typing.scanned()) { setText(''); setIgnored(true); }
    else if (text.trim()) answer(text.trim());
    typing.reset();
  };

  return (
    <div className="veil">
      <div
        className="dialog" role="dialog" aria-modal="true" aria-labelledby="ask-title" aria-describedby="ask-text" tabIndex={-1} ref={panel}
        onMouseUp={() => { if (yesNo) panel.current?.focus(); else entry.current?.focus(); }}
        onKeyDown={(e) => {
          if (e.key === 'Escape') { e.preventDefault(); answer(null); return; }
          if (e.key === 'Tab') e.preventDefault();
          // A scanner never holds Alt, so this is somebody at the keyboard.
          if (yesNo && e.altKey && e.key.toLowerCase() === 'y') { e.preventDefault(); answer('yes'); return; }
          if (yesNo) { e.preventDefault(); if (e.key.length === 1) setIgnored(true); }
        }}
      >
        <h2 id="ask-title">{ask.title}</h2>
        <p id="ask-text">{ask.text}</p>
        {ask.suggestions.length > 0 && <div className="ideas">{ask.suggestions.map((s) => <button key={s} tabIndex={-1} onClick={() => answer(s)}>{s}</button>)}</div>}
        {!yesNo && (
          <label className="field">{ask.kind === 'retype' ? 'Serial, again' : ask.suggestions.length ? 'Or type your own' : 'Reason'}
            <input
              ref={entry} value={text} className={ask.kind === 'retype' ? 'tag' : ''} autoComplete="off" spellCheck={ask.kind === 'reason'} maxLength={120}
              onChange={(e) => setText(e.target.value)} onKeyDown={(e) => { typing.key(e); if (e.key === 'Enter') { e.preventDefault(); submit(); } }}
            />
          </label>
        )}
        <div className="answers">
          <p className={ignored ? 'ignored' : ''}>{ignored ? 'A scan was ignored. Answer this first, then scan again.' : yesNo ? 'Click an answer, or press Alt+Y for yes and Esc for no. Scans are ignored until you do.' : ''}</p>
          <button tabIndex={-1} onClick={() => answer(null)}>{ask.no}</button>
          <button tabIndex={-1} className="main" disabled={!yesNo && !text.trim()} onClick={() => (yesNo ? answer('yes') : submit())}>{ask.yes}</button>
        </div>
      </div>
    </div>
  );
}
