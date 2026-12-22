import { useEffect, useLayoutEffect, useRef, useState } from 'react';

/**
 * Tells a scanner from a person by the gaps between the keys, as ATS does (Test-TypedEntry): slow keys, or a
 * Backspace on the way, mean it was typed.
 */
export function useTyping(gapMs: number) {
  const keys = useRef<{ at: number; back: boolean }[]>([]);
  return {
    key(e: { key: string; timeStamp: number }) {
      if (e.key.length === 1 || e.key === 'Backspace') keys.current.push({ at: e.timeStamp, back: e.key === 'Backspace' });
    },
    /** Whether what was entered since the last reset was typed. */
    typed(): boolean {
      const k = keys.current;
      if (k.length < 3) return false;
      if (k.some((x) => x.back)) return true;
      const gaps = k.slice(1).map((x, i) => x.at - k[i].at).sort((a, b) => a - b);
      return gaps[Math.floor(gaps.length / 2)] > gapMs;
    },
    /** A whole scan's worth of fast keys. */
    scanned(): boolean { return keys.current.length >= 4 && !this.typed(); },
    /** How many keys, up to the last, came as fast as only a scanner types. */
    burst(): number {
      const k = keys.current;
      let n = k.length ? 1 : 0;
      while (n && n < k.length && k[k.length - n].at - k[k.length - n - 1].at <= gapMs) n++;
      return n;
    },
    reset() { keys.current = []; },
  };
}

/**
 * A question that opens, changes or closes in the middle of a scan cuts it in two: the start goes in one box and the
 * rest in another, and the rest alone can look like a whole asset ID. So the rest is thrown away. Returns how often.
 */
export function useCutScans(gapMs: number, question: number): number {
  const [cuts, setCuts] = useState(0);
  const last = useRef({ at: -Infinity, midway: false }), cut = useRef(false), gap = useRef(gapMs); gap.current = gapMs;
  useLayoutEffect(() => { cut.current = last.current.midway; }, [question]);
  // The first to hear of every key, so nothing else sees the rest of a scan that was cut.
  useEffect(() => {
    const down = (e: KeyboardEvent) => {
      if (e.key === 'Shift') return;
      const same = e.timeStamp - last.current.at <= gap.current, key = e.key.length === 1 && !e.ctrlKey && !e.metaKey;
      last.current = { at: e.timeStamp, midway: key };
      if (!cut.current) return;
      if (!same || !(key || e.key === 'Enter')) { cut.current = false; return; }
      e.preventDefault(); e.stopImmediatePropagation(); setCuts((n) => n + 1);
      if (e.key === 'Enter') cut.current = false;
    };
    window.addEventListener('keydown', down, true);
    return () => window.removeEventListener('keydown', down, true);
  }, []);
  return cuts;
}
