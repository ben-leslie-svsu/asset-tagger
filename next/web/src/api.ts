// What the program sends, and how to ask it for things. The rules are all on its side.

export type Mode = 'HandOut' | 'CheckIn' | 'Tag';
export type Kind = 'info' | 'ok' | 'warn' | 'error' | 'idle';

export interface Row {
  key: string; asset: string; serial: string; status: string; who: string; type: string; building: string;
  tagged: string; order: number | null; flag: boolean; label: boolean;
}

export interface Question {
  id: number; kind: 'yesno' | 'reason' | 'retype'; title: string; text: string; yes: string; no: string;
  required: boolean; suggestions: string[]; ignored: number;
}

export interface State {
  practice: boolean; demo: boolean; operator: string; station: string; mode: Mode;
  banner: { id: number; main: string; sub: string; kind: Kind; buttons: { text: string; style: 'main' | 'plain' | 'danger' }[] };
  hold: { kind: 'person' | 'device'; name: string; detail: string; seconds: number } | null;
  ask: Question | null;
  lock: { seconds: number; alarms: number } | null;
  options: { bulkSwap: boolean; bulkReturn: boolean; batch: string; tagType: string; tagBuilding: string; serialMustContain: string };
  undo: string; select: string; keepText: string;
  nextId: string; idsLeft: number; idsLow: boolean; nextFree: { key: string; asset: string } | null;
}

export interface Everything { session: string; state: State; rows: Row[]; types: string[]; buildings: string[]; typedGapMs: number; alarmVolume: number }
export interface Reply { state: State; rows: Row[]; gone: string[] }
export interface Person { id: string; name: string; info: string }
export interface Detail {
  id: number; row: Row; condition: string; conditionAt: string; flag: string; loaner: boolean; cart: string; label: boolean;
  holder: { name: string; id: string; loan: boolean; since: string; due: string } | null;
  actions: { name: string; text: string; main: boolean }[];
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
export const act = (path: string, body?: unknown) => call<Reply>('POST', path, body);

/** "2026-12-07 8:29 AM" on this PC's clock. */
export function localTime(utc: string, dateOnly = false): string {
  const d = new Date(utc);
  if (Number.isNaN(d.getTime())) return utc;
  const two = (n: number) => String(n).padStart(2, '0');
  const day = `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
  return dateOnly ? day : `${day} ${d.getHours() % 12 || 12}:${two(d.getMinutes())} ${d.getHours() < 12 ? 'AM' : 'PM'}`;
}
