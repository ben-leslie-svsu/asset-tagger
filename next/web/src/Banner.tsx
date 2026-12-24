import { useEffect, useState } from 'react';
import type { State } from './api';
import type { Send } from './App';
import { siren } from './siren';
import { Hint } from './Hint';

export function Banner({ state, volume, send }: { state: State; volume: number; send: Send }) {
  const { banner, lock } = state;
  const [wait, setWait] = useState(0);
  const locked = !!lock, alarms = lock?.alarms ?? 0;

  useEffect(() => {
    if (!lock) { setWait(0); return; }
    const until = Date.now() + lock.seconds * 1000;
    const tick = () => setWait(Math.max(0, Math.ceil((until - Date.now()) / 1000)));
    tick();
    const t = setInterval(tick, 250);
    return () => clearInterval(t);
  }, [lock]);

  useEffect(() => {
    if (!locked) return;
    siren(volume);
    const t = setInterval(() => siren(volume), 3000);
    return () => clearInterval(t);
  }, [locked, alarms, volume]);

  // Nothing has happened: one quiet line, and the list gets the room. News gets the full banner.
  const slim = banner.kind === 'idle' && !locked && banner.buttons.length === 0;
  // Look up with nothing new: the scan bar already says it.
  if (slim && state.mode === 'Look') return null;
  if (slim) return (
    <section className="banner idle slim" role="status" aria-live="polite">
      <div><h1>{sentence(banner.main)}{banner.sub && <Hint label="What to do here">{banner.sub}</Hint>}</h1></div>
    </section>
  );
  return (
    <section className={`banner ${banner.kind} ${locked ? 'locked' : ''}`} role={banner.kind === 'error' ? 'alert' : 'status'} aria-live={banner.kind === 'error' ? 'assertive' : 'polite'}>
      <div><h1>{banner.main}</h1><p>{banner.sub}</p></div>
      {banner.buttons.length > 0 && (
        <div className="buttons">
          {banner.buttons.map((b, i) => (
            <button key={i} className={b.style} disabled={wait > 0} onClick={() => { void send('press', { banner: banner.id, button: i }); document.getElementById('scan')?.focus(); }}>
              {b.text}{wait > 0 && ` (${wait})`}
            </button>
          ))}
        </div>
      )}
    </section>
  );
}

/** "HAND OUT" reads "Hand out": capitals are for news. */
const sentence = (s: string) => (s === s.toUpperCase() ? s.charAt(0) + s.slice(1).toLowerCase() : s);
