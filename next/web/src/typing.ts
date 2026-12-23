import { useEffect, useLayoutEffect, useRef, useState } from 'react';

/** Keys as fast as only a scanner types, this many or more, are a scan. */
export const scanLength = 6;

/**
 * Tells a scanner from a person by the gaps between the keys, as ATS does (Test-TypedEntry): slow keys, or a
 * Backspace on the way, mean it was typed.
 */
export function useTyping(gapMs: number) {
  const keys = useRef<{ at: number; back: boolean }[]>([]);
  const person = useRef(false);
  return {
    key(e: { key: string; timeStamp: number }) {
      if (e.key.length === 1 || e.key === 'Backspace') keys.current.push({ at: e.timeStamp, back: e.key === 'Backspace' });
    },
    /** Whether what was entered since the last reset was typed. */
    /** Pasted, or put back in the box: a person did that, not a scanner. */
    mark() { person.current = true; },
    typed(): boolean {
      if (person.current) return true;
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
    reset() { keys.current = []; person.current = false; },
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

/**
 * A scan that lands in another box that takes typing, such as Batch / PO, a Find box or a list to pick from: its Enter
 * would save the barcode there, and the scan would be lost. It is taken out of that box, the box is put back as it was,
 * and it goes on as a scan. Questions and forms (.dialog) tell scans from typing themselves, and other places (buttons,
 * the page) already send the keys to the scan box.
 */
export function useScansElsewhere(gapMs: number, on: boolean, scan: (text: string) => void) {
  const latest = useRef({ gapMs, on, scan }); latest.current = { gapMs, on, scan };
  useEffect(() => {
    let keys: { key: string; at: number }[] = [], box: EventTarget | null = null, before = '';
    const down = (e: KeyboardEvent) => {
      const t = e.target, { gapMs, on, scan } = latest.current;
      const writing = (t instanceof HTMLInputElement && t.type !== 'checkbox') || t instanceof HTMLTextAreaElement || t instanceof HTMLSelectElement;
      // A question's boxes are its own; a Settings or device window's boxes get scans rescued too.
      if (!writing || t.id === 'scan' || t.closest('.dialog:not(.list-window)')) { keys = []; box = null; return; }
      const fast = keys.length > 0 && e.timeStamp - keys[keys.length - 1].at <= gapMs;
      if (t !== box || (!fast && e.key !== 'Enter')) { keys = []; box = t; before = t.value; }
      if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) { keys.push({ key: e.key, at: e.timeStamp }); return; }
      if (e.key === 'Shift') return;
      const text = keys.map((k) => k.key).join(''), scanned = e.key === 'Enter' && fast && keys.length >= scanLength;
      keys = [];
      if (!scanned || !on || gapMs <= 0) return;
      e.preventDefault(); e.stopImmediatePropagation();
      if (t.value !== before) put(t, before);
      // After the box has its own value back, so leaving it saves nothing.
      setTimeout(() => scan(text), 0);
    };
    window.addEventListener('keydown', down, true);
    return () => window.removeEventListener('keydown', down, true);
  }, []);
}

/** Changes a box as if somebody had, so the screen hears of it. */
function put(box: HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement, value: string) {
  const proto = box instanceof HTMLSelectElement ? HTMLSelectElement.prototype : box instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
  Object.getOwnPropertyDescriptor(proto, 'value')!.set!.call(box, value);
  box.dispatchEvent(new Event(box instanceof HTMLSelectElement ? 'change' : 'input', { bubbles: true }));
}
