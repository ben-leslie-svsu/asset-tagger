import type { ReactNode } from 'react';

/**
 * Which schools' things a list shows. here: where new devices go, or "" for no limit. covers: every school being worked
 * at (the ones the tech covers, or just here). all: the All schools switch.
 */
export interface Scope { here: string; covers: string[]; all: boolean }

/** At another school. What has none recorded counts as being here. */
export const elsewhere = (s: Scope, school: string) => !!s.here && !!school && !(s.covers.length ? s.covers : [s.here]).some((c) => c.toLowerCase() === school.toLowerCase());

/**
 * This school's rows. A search looks everywhere, and lists what is at other schools after what is here. `keep`: always
 * shown, as the one just scanned.
 */
export function within<T extends { key: string; building: string }>(rows: T[], s: Scope, find: string, keep = ''): T[] {
  if (!s.here || s.all) return rows;
  const here = rows.filter((r) => !elsewhere(s, r.building));
  return [...here, ...rows.filter((r) => elsewhere(s, r.building) && (find.trim() || r.key === keep))];
}

export const School = ({ name, scope }: { name: string; scope: Scope }): ReactNode => (elsewhere(scope, name) ? <b className="away">{name}</b> : name);
