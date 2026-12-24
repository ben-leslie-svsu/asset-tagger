import { useId, type ReactNode } from 'react';

/**
 * A small "?" after a heading or a label. The longer explanation pops out on hover or keyboard focus, so the screen
 * keeps only the short words. A mouse doesn't take focus from the scan box; Tab reaches it like any button.
 */
export function Hint({ children, label = 'More about this', side = 'left' }: { children: ReactNode; label?: string; side?: 'left' | 'right' }) {
  const id = useId();
  return (
    <span className={`hint hint-${side}`}>
      <button type="button" className="hint-mark" aria-label={label} aria-describedby={id} onMouseDown={(e) => e.preventDefault()} onClick={(e) => e.stopPropagation()}>?</button>
      <span role="tooltip" id={id} className="hint-pop">{children}</span>
    </span>
  );
}
