import type { ReactNode } from 'react';

/** Which school's things a list shows. here: the one being worked at, or "" for no limit. all: the All schools switch. */
export interface Scope { here: string; all: boolean }

/** At another school. What has none recorded counts as being here. */
export const elsewhere = (s: Scope, school: string) => !!s.here && !!school && school.toLowerCase() !== s.here.toLowerCase();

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
