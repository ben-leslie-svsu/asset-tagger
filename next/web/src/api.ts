// What the program sends, and how to ask it for things. The rules are all on its side.

export type Mode = 'HandOut' | 'CheckIn' | 'Tag';
export type Kind = 'info' | 'ok' | 'warn' | 'error' | 'idle';

export interface Row {
  key: string; asset: string; serial: string; status: string; who: string; type: string; building: string;
  tagged: string; order: number | null; flag: boolean; label: boolean;
}

export interface FormField {
  name: string; kind: 'text' | 'digits' | 'scan' | 'choice' | 'check' | 'when'; label: string; value: string; required: boolean;
  options: { value: string; text: string; when: string }[];
}

export interface Question {
  id: number; kind: 'yesno' | 'reason' | 'retype' | 'form'; error: string; fields: FormField[] | null; title: string; text: string; yes: string; no: string;
  required: boolean; suggestions: string[]; ignored: number;
}

export interface State {
  practice: boolean; demo: boolean; operator: string; station: string; mode: Mode;
  banner: { id: number; main: string; sub: string; kind: Kind; buttons: { text: string; style: 'main' | 'plain' | 'danger' }[] };
  hold: { kind: 'person' | 'device' | 'label'; name: string; detail: string; seconds: number } | null;
  ask: Question | null;
  lock: { seconds: number; alarms: number } | null;
  options: { bulkSwap: boolean; bulkReturn: boolean; batch: string; tagType: string; tagBuilding: string; serialMustContain: string; loansDue: boolean; workingOn: string };
  repairs: number; late: number;
  undo: string; select: string; keepText: string;
  nextId: string; idsLeft: number; idsLow: boolean; nextFree: { key: string; asset: string } | null;
}

export interface Everything { session: string; state: State; rows: Row[]; types: string[]; defaultType: string; buildings: string[]; typedGapMs: number; alarmVolume: number }
export interface Reply { state: State; rows: Row[]; gone: string[] }
export interface Person { id: string; name: string; info: string }
export interface Action { name: string; text: string; main: boolean; more: boolean }
export interface Repair {
  id: number; key: string; asset: string; serial: string; who: string; problem: string; ticket: string; warranty: boolean; opened: string; by: string;
  days: number | null; loaner: string; state: string; open: boolean; closed: string;
}
export interface Loaner { key: string; asset: string; serial: string; state: string; who: string; since: string; due: string; dueText: string; building: string; type: string; pool: boolean }
export interface PersonRow { key: string; id: string; name: string; staff: boolean; grade: string; homeroom: string; building: string; devices: string; loaner: string; noDevice: string; status: string }
export interface PersonDetail {
  row: PersonRow; active: boolean; actions: Action[]; repairs: Repair[];
  had: { key: string; asset: string; serial: string; loan: boolean; from: string; fromBy: string; to: string; toBy: string; note: string; reason: string }[];
}
export interface Detail {
  id: number; row: Row; condition: string; conditionAt: string; flag: string; loaner: boolean; cart: string; label: boolean;
  missing: string; repair: Repair | null;
  maintenance: { key: string; at: string; by: string; type: string; note: string; ticket: string }[];
  holder: { key: string; name: string; id: string; loan: boolean; since: string; due: string } | null;
  actions: Action[];
  timeline: { at: string; by: string; text: string; note: string; undone: boolean }[];
}

/** elsewhere: another window has taken over. off: the program isn't answering. */
export class Unreachable extends Error { constructor(readonly why: 'elsewhere' | 'off') { super(why); } }

let session = '';

async function call<T>(method: string, path: string, body?: unknown): Promise<T> {
  let r: Response;
  try {
    r = await fetch(`/api/${path}`, {
      method, headers: { 'X-ATS-Session': session || 'new', ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch { throw new Unreachable('off'); }
  if (r.status === 409) throw new Unreachable('elsewhere');
  if (!r.ok) throw new Unreachable('off');
  return (r.status === 204 ? undefined : await r.json()) as T;
}

export async function open(): Promise<Everything> { const all = await call<Everything>('POST', 'open'); session = all.session; return all; }
export const ping = () => call<void>('GET', 'ping');
export const people = (q: string) => call<Person[]>('GET', `people?q=${encodeURIComponent(q)}`);
export const detail = (id: string) => call<Detail>('GET', `devices/${id}`);
export const person = (id: string) => call<PersonDetail>('GET', `person/${id}`);
export const repairs = (finished: boolean) => call<Repair[]>('GET', `repairs?finished=${finished}`);
export const loaners = () => call<Loaner[]>('GET', 'loaners');
export const everyone = () => call<PersonRow[]>('GET', 'everyone');
export const act = (path: string, body?: unknown) => call<Reply>('POST', path, body);

/** "2026-12-07 8:29 AM" on this PC's clock. */
export function localTime(utc: string, dateOnly = false): string {
  const d = new Date(utc);
  if (Number.isNaN(d.getTime())) return utc;
  const two = (n: number) => String(n).padStart(2, '0');
  const day = `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
  return dateOnly ? day : `${day} ${d.getHours() % 12 || 12}:${two(d.getMinutes())} ${d.getHours() < 12 ? 'AM' : 'PM'}`;
}
