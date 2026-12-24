import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { detail, person, problem, type Action } from './api';
import type { Send } from './App';
import { windowUp } from './Panels';

const event = 'ats-row-menu';

/** Opens the right-click menu of a device (d…) or person (p…) at (x, y). */
export function openRowMenu(key: string, x: number, y: number) {
  window.dispatchEvent(new CustomEvent(event, { detail: { key, x, y } }));
}

/** The key a list row's menu is for: its device or person, or null when it has none. */
export function rowMenuKey(row: { key: string; device?: unknown }): string | null {
  const k = typeof row.device === 'string' ? row.device : row.key;
  return /^[dp]\d+$/.test(k) ? k : null;
}

type Item = { text: string; run: () => void; act?: boolean; main?: boolean; danger?: boolean };

/**
 * The right-click menu on a row of any list: Open, then what the device's or person's panel offers (the same list, so a
 * front office sees only its own), then copying its asset ID or serial, then the danger area last. Esc, a click
 * elsewhere or a scroll closes it; the arrow keys move through it.
 */
export function RowMenu({ send, locked, onOpen }: { send: Send; locked: boolean; onOpen: (key: string) => void }) {
  const [at, setAt] = useState<{ key: string; x: number; y: number } | null>(null);
  const [menu, setMenu] = useState<{ title: string; groups: Item[][] } | null>(null);
  const [place, setPlace] = useState<{ left: number; top: number } | null>(null);
  const box = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const on = (e: Event) => { setMenu(null); setPlace(null); setAt((e as CustomEvent<{ key: string; x: number; y: number }>).detail); };
    window.addEventListener(event, on);
    return () => window.removeEventListener(event, on);
  }, []);

  const close = (focus = true) => { setAt(null); setMenu(null); if (focus) document.getElementById('scan')?.focus(); };

  useEffect(() => {
    if (!at) return;
    let current = true;
    const id = at.key.slice(1);
    const act = (a: Action): Item => ({ text: a.text, act: true, main: a.main, danger: a.danger,
      run: () => void (a.name === 'print' ? send('label', { id: Number(id) }) : send('do', { key: at.key, action: a.name })) });
    const copy = (text: string, value: string): Item[] => (value ? [{ text, run: () => void navigator.clipboard?.writeText(value).catch(() => {}) }] : []);
    const open: Item = { text: 'Open', run: () => onOpen(at.key) };
    const read = at.key[0] === 'd'
      ? detail(id).then((d) => ({ title: d.row.asset || d.row.serial || 'Device', groups: [[open, ...d.actions.filter((a) => !a.danger).map(act)], [...copy('Copy asset ID', d.row.asset), ...copy('Copy serial', d.row.serial)], d.actions.filter((a) => a.danger).map(act)] }))
      : person(id).then((p) => ({ title: p.row.name || p.row.id, groups: [[open, ...p.actions.map(act)]] }));
    read.then((m) => { if (current) setMenu({ title: m.title, groups: m.groups.filter((g) => g.length > 0) }); }).catch((e: unknown) => { if (current) { setAt(null); problem(e); } });
    return () => { current = false; };
  }, [at]);

  // Kept inside the window: a menu near the bottom or right edge opens up or to the left.
  useLayoutEffect(() => {
    const el = box.current;
    if (!at || !menu || !el) return;
    const { width, height } = el.getBoundingClientRect();
    setPlace({ left: Math.max(4, Math.min(at.x, innerWidth - width - 4)), top: Math.max(4, at.y + height > innerHeight - 4 ? at.y - height : at.y) });
  }, [menu]);
  // Once it shows (a hidden one can't take the keys): the first item.
  useEffect(() => { if (place) box.current?.querySelector<HTMLElement>('[role=menuitem]:not([disabled])')?.focus(); }, [place]);

  useEffect(() => { if (!at) return; windowUp(true); return () => windowUp(false); }, [at]);

  useEffect(() => {
    if (!at) return;
    const away = (e: Event) => { if (!box.current?.contains(e.target as Node)) close(false); };
    const gone = () => close(false);
    document.addEventListener('mousedown', away, true);
    document.addEventListener('scroll', gone, true);
    window.addEventListener('resize', gone); window.addEventListener('blur', gone);
    return () => { document.removeEventListener('mousedown', away, true); document.removeEventListener('scroll', gone, true); window.removeEventListener('resize', gone); window.removeEventListener('blur', gone); };
  }, [at]);

  if (!at || !menu) return null;
  const keys = (e: React.KeyboardEvent) => {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); close(); return; }
    if (e.key === 'Tab') { e.preventDefault(); return; }
    // A scan (or typing) while it is open goes to the scan box, not to a menu item: its Enter would press one.
    if (e.key.length === 1 && !e.ctrlKey && !e.altKey && !e.metaKey && e.key !== ' ') { close(); return; }
    if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp' && e.key !== 'Home' && e.key !== 'End') return;
    e.preventDefault();
    const items = [...(box.current?.querySelectorAll<HTMLElement>('[role=menuitem]:not([disabled])') ?? [])];
    const now = items.indexOf(document.activeElement as HTMLElement);
    const next = e.key === 'Home' ? 0 : e.key === 'End' ? items.length - 1 : (now + (e.key === 'ArrowDown' ? 1 : items.length - 1)) % items.length;
    items[next]?.focus();
  };
  return (
    <div ref={box} role="menu" aria-label={`${menu.title}: what to do`} className="row-menu" onKeyDown={keys} onContextMenu={(e) => e.preventDefault()}
      style={place ?? { left: at.x, top: at.y, visibility: 'hidden' }}>
      <div className="row-menu-title" aria-hidden="true">{menu.title}</div>
      {menu.groups.map((g, i) => (
        <div key={i} role="group" className={g.some((x) => x.danger) ? 'danger' : ''}>
          {g.map((x) => (
            <button key={x.text} role="menuitem" className={x.main ? 'main' : x.danger ? 'risky' : ''} disabled={x.act && locked}
              onClick={() => { close(x.act || x.text.startsWith('Copy')); x.run(); }}>{x.text}</button>
          ))}
        </div>
      ))}
    </div>
  );
}
