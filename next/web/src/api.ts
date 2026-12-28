// What the program sends, and how to ask it for things. The rules are all on its side.

export type Mode = 'HandOut' | 'CheckIn' | 'Tag' | 'Cart' | 'Collect' | 'Audit' | 'Recycle' | 'Batch' | 'Desk' | 'Look' | 'Auto';
type Kind = 'info' | 'ok' | 'warn' | 'error' | 'idle';

export interface Row {
  key: string; asset: string; serial: string; status: string; who: string; type: string; building: string;
  tagged: string; order: number | null; flag: boolean; label: boolean;
}

/** A Google Sheet this computer shares through. */
export interface Share { id: number; school: string; link: string; known: boolean; replaced: boolean; waiting: number; clashes: number; synced: string; offline: boolean; problem: string }
interface Clash { key: string; school: string; at: string; by: string; what: string; why: string; behind: number }

export interface FormField {
  name: string; kind: 'text' | 'digits' | 'scan' | 'choice' | 'many' | 'lines' | 'check' | 'when' | 'pin' | 'qr'; label: string; value: string; required: boolean;
  options: { value: string; text: string; when: string }[];
}

export interface Question {
  id: number; kind: 'yesno' | 'reason' | 'retype' | 'form'; error: string; fields: FormField[] | null; title: string; text: string; yes: string; no: string;
  required: boolean; suggestions: string[]; ignored: number;
}

export interface State {
  practice: boolean; demo: boolean; operator: string; station: string; mode: Mode;
  /** The front office's desk, and whether it takes a PIN to change it back. */
  office: boolean; officePin: boolean;
  banner: { id: number; main: string; sub: string; kind: Kind; buttons: { text: string; style: 'main' | 'plain' | 'danger' }[] };
  hold: { kind: 'person' | 'device' | 'label' | 'sticker' | 'loaner'; name: string; detail: string; seconds: number } | null;
  ask: Question | null;
  lock: { seconds: number; alarms: number } | null;
  /** The school being worked at, or "". */
  here: string;
  /** Every school being worked at: the ones the signed-in tech covers, or just here. techCovers: the ones they picked. */
  covers: string[]; techCovers: string[];
  options: { bulkSwap: boolean; bulkReturn: boolean; batch: string; tagType: string; tagBuilding: string; serialMustContain: string; loansDue: boolean; workingOn: string; checkLabels: boolean; nameLabel: boolean; nameLabelTemplate: string };
  repairs: number; late: number; backupProblem: string;
  /** Goes up when something came in from the Google Sheet. */
  news: number; sheets: string; shares: Share[];
  /** This desk's group of tech desks, when it is in one. */
  desks: DeskPill | null;
  cart: { id: number; slot: number; counting: boolean } | null; collection: number; audit: number; recycle: number;
  signIn: { ready: boolean; needed: boolean; email: string };
  undo: string; select: string; keepText: string;
  nextId: string; idsLeft: number; idsLow: boolean; nextFree: { key: string; asset: string } | null;
}

export interface Everything { session: string; state: State; rows: Row[]; types: string[]; defaultType: string; buildings: string[]; typedGapMs: number; alarmVolume: number; reports: ReportInfo[]; grades: string[]; ticketUrl: string }
export interface Reply { state: State; rows: Row[]; gone: string[]; reload: boolean; printLabel?: number | null; printName?: { name: string; id: string } | null }
export interface Person { id: string; name: string; info: string }
export interface Action { name: string; text: string; main: boolean; more: boolean; danger?: boolean }
export interface Repair {
  id: number; key: string; asset: string; serial: string; who: string; problem: string; ticket: string; warranty: boolean; building: string; opened: string; by: string;
  days: number | null; loaner: string; state: string; open: boolean; closed: string;
}
export interface Loaner { key: string; asset: string; serial: string; state: string; who: string; since: string; due: string; dueText: string; building: string; type: string; pool: boolean }
export interface PersonRow { key: string; id: string; name: string; staff: boolean; grade: string; homeroom: string; building: string; devices: string; loaner: string; noDevice: string; status: string }
export interface PersonDetail {
  row: PersonRow; active: boolean; actions: Action[]; repairs: Repair[];
  had: { key: string; asset: string; serial: string; loan: boolean; from: string; fromBy: string; to: string; toBy: string; note: string; reason: string; why: string }[];
}
export interface CartRow { key: string; id: number; code: string; name: string; building: string; ou: string; slots: number; filled: number; counted: string; countedAs: string }
interface CartDetail {
  cart: CartRow; strays: { asset: string; about: string }[];
  devices: { slot: number; key: string; asset: string; status: string; who: string; seen: boolean }[];
}
export interface Card { id: string; name: string; grade: string; homeroom: string; devices: string; barcode: string }
export interface ReportInfo { key: string; group: string; title: string; about: string; asks: string }
export interface ReportTable { title: string; totals: { text: string; value: string }[]; columns: { text: string; kind: string }[]; rows: string[][]; keys: string[] }
export interface ListRow { key: string; id: number; name: string; started: string; by: string; about: string }
export interface CollectionItem { key: string; device: string; asset: string; serial: string; id: string; name: string; group: string; old: boolean; back: boolean }
export interface CollectionDetail {
  list: ListRow; reason: string; progress: string; total: number; back: number; groups: { key: string; expected: number; back: number }[]; items: CollectionItem[];
  scans: { key: string; device: string; at: string; asset: string; serial: string; who: string; result: string; by: string }[];
}
export interface AuditItem { key: string; device: string; at: string; asset: string; serial: string; then: string; now: string; flags: string; label: string; by: string; missing: boolean }
export interface AuditDetail { list: ListRow; expected: number; rows: AuditItem[] }
export interface BatchItem { key: string; id: number; order: number; asset: string; serial: string; status: string; who: string; cart: string; building: string; type: string; left: string }
export interface School { id: number; name: string; ou: string; grades: number; devices: number; people: number; carts: number }
export interface RecycleItem { key: string; id: number; device: string; at: string; asset: string; serial: string; then: string; now: string; hold: string; ready: boolean; done: string; note: string; google: string; by: string }
export interface Setting { key: string; group: string; text: string; kind: 'number' | 'check' | 'lines' | 'time' | 'text'; min: number; max: number; about: string; unit: string; box: string; value: string; usual: string }
export interface ListFile { error: string; columns: string[]; rows: number; sample: string[][]; guess: Record<string, string>; asks: { name: string; text: string; required: boolean }[] }
export interface ListPlan { error: string; count: number; text: string; notes: string[]; warn: boolean; details: { title: string; lines: string[] }[] }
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

/** A list, a detail or a print that couldn't be read: the screen says so, rather than showing what it had before (App listens). */
export function problem(e: unknown) { window.dispatchEvent(new CustomEvent('ats-problem', { detail: e })); }

/** The program answered, but what was asked went wrong there. It is still running. */
export class Failed extends Error { constructor(readonly status: number, message: string) { super(message); } }

let session = '';

async function call<T>(method: string, path: string, body?: unknown | Blob): Promise<T> {
  let r: Response;
  try {
    r = await fetch(`/api/${path}`, {
      method, headers: { 'X-ATS-Session': session || 'new', ...(body === undefined ? {} : { 'Content-Type': body instanceof Blob ? 'application/octet-stream' : 'application/json' }) },
      body: body === undefined ? undefined : body instanceof Blob ? body : JSON.stringify(body),
    });
  } catch { throw new Unreachable('off'); }
  if (r.status === 409) throw new Unreachable('elsewhere');
  if (!r.ok) throw new Failed(r.status, await r.json().then((j: { error?: string }) => j.error ?? '', () => '') || `${r.status} ${r.statusText}`);
  return (r.status === 204 ? undefined : await r.json()) as T;
}

export async function open(): Promise<Everything> { const all = await call<Everything>('POST', 'open'); session = all.session; return all; }
/** All of it again, for the window that has it. */
export const all = () => call<Everything>('GET', 'all');
export const ping = () => call<{ news: number }>('GET', 'ping');
export const clashes = () => call<Clash[]>('GET', 'clashes');
export const people = (q: string) => call<Person[]>('GET', `people?q=${encodeURIComponent(q)}`);
export const detail = (id: string) => call<Detail>('GET', `devices/${id}`);
/** What Google, Jamf and SolarWinds say about a device: read-only, with the station's sign-ins (Outside.cs). */
export type OutsideAnswer = { system: string; state: 'found' | 'not found' | 'not linked' | 'error' | 'stopped'; note: string; fields: { name: string; theirs: string; ours: string }[]; recent?: string[] | null; flags?: string[] | null };
export const outside = (id: number) => call<{ answers: OutsideAnswer[]; stopped: number; settled?: string }>('GET', `outside/${id}`);
/** What Jamf has on an iPad or Mac: profiles, apps, groups, a Mac's policies. Read-only. */
export type JamfSetup = { found: boolean; rows: { what: string; name: string; detail: string }[]; missed: string[]; groups: { id: string; name: string; member: boolean }[]; locked: boolean };
export const jamfSetup = (id: number) => call<JamfSetup>('GET', `outside/${id}/jamf`);
/** Adds the device to an existing static group in Jamf, or takes it off one. Locked in this version: what would be done is kept. */
export const jamfGroup = (id: number, group: string, add: boolean) => call<{ error?: string; state?: string; plan?: string; note?: string }>('POST', `outside/${id}/jamf/group`, { group, add });
/** iPads and Macs in Jamf: the saved copy, matched to ATS by serial. */
export type JamfListed = { type: string; serial: string; name: string; jamfTag: string; asset: string; atsType: string; device: number | null; model: string; os: string; managed: boolean | null; lastSeen: string; building: string; room: string; po: string; key: string; status: string; flags: string[] };
export const jamfDevices = () => call<{ at: string; linked: boolean; rows: JamfListed[] }>('GET', 'jamf/devices');
export const jamfRefresh = () => call<{ text?: string; error?: string }>('POST', 'jamf/refresh');
export type JamfAct = { what: 'add' | 'type' | 'edit' | 'tags' | 'retire'; serials: string[]; building?: string | null; room?: string | null; po?: string | null };
export interface AdhocFilter { field: string; op: string; value: string }
export interface AdhocSpec { from: string; columns: string[]; filters: AdhocFilter[] }
export interface AdhocInfo {
  sources: { key: string; text: string; at: string; linked: boolean }[];
  fields: { key: string; source: string; text: string; kind: string }[];
  ops: string[];
  saved: { id: number; name: string; spec: AdhocSpec; at: string }[];
}
export const adhocInfo = () => call<AdhocInfo>('GET', 'adhoc');
export const adhocRun = (spec: AdhocSpec, everywhere: boolean, name = '') => call<ReportTable & { error?: string }>('POST', 'adhoc/run', { spec, everywhere, name });
export const adhocSave = (name: string, spec: AdhocSpec) => call<{ id?: number; text?: string; error?: string }>('POST', 'adhoc/save', { spec, everywhere: false, name });
export const adhocDelete = (id: number) => call<{ text: string }>('POST', 'adhoc/delete', { id });
export const copyRefresh = (source: string) => (source === 'jamf' ? jamfRefresh() : call<{ text?: string; error?: string }>('POST', `copies/${source}/refresh`));
export const jamfAct = (b: JamfAct) => call<{ text?: string; error?: string }>('POST', 'jamf/act', b);
/** Which outside systems the station's sign-ins link, and where they were read from. */
export type Link = { linked: boolean; who: string; at: string; locked: boolean };
export type Connections = { practice?: boolean; office?: boolean; google?: Link; googleClient?: boolean; googleDrive?: boolean; jamf?: Link; jamfUpdate?: boolean; solarWinds?: Link; old?: boolean };
type Told = { text?: string; error?: string; url?: string };
export const connections = () => call<Connections>('GET', 'connections');
export const connectGoogle = () => call<Told>('POST', 'connections/google');
export const connectJamf = (b: { url: string; clientId: string; secret: string; writeClientId: string; writeSecret: string }) => call<Told>('POST', 'connections/jamf', b);
export const connectSolarWinds = (b: { api: string; token: string }) => call<Told>('POST', 'connections/solarwinds', b);
export const connectionDo = (system: 'google' | 'jamf' | 'solarwinds', what: 'out' | 'test') => call<Told>('POST', `connections/${system}/${what}`);
export const makeSchoolSheet = (id: number, folder: string, shareWith: string) => call<Told>('POST', `schools/${id}/sheet`, { folder, shareWith });
export const bringOver = () => call<Told>('POST', 'connections/bring-over');
export type DeskPill = { waiting: number; synced: string; notUsed: number; count: number; problem: string; offline: boolean };
type DeskNotUsed = { id: number; at: string; by: string; what: string; why: string };
export type Desks = { on: boolean; folder: string; waiting: number; syncedAt: string; desks: number; problem: string; offline: boolean; office: boolean; google: boolean; drive: boolean; practice: boolean; notUsed: DeskNotUsed[]; sheets: number; turns: number; sheetsAllowed: boolean };
export const desks = () => call<Desks>('GET', 'desks');
export const deskStart = (name: string, shareWith: string, passphrase: string) => call<Told>('POST', 'desks/start', { name, shareWith, passphrase });
export const deskJoin = (link: string, passphrase: string) => call<Told>('POST', 'desks/join', { link, passphrase });
export const deskDo = (what: 'leave' | 'sync' | 'seen') => call<Told>('POST', `desks/${what}`);
/** Help, About: where the records are, and when this program was built. */
export const about = () => call<{ folder: string; built: string }>('GET', 'about');
/** File, Open the station folder: in Windows Explorer. */
export const openFolder = () => call<Told>('POST', 'folder');
/** The old station's shared Sheet: hand-outs and check-ins done here go to it. */
export type OldStation = { on: boolean; sheet: string; waiting: number; sent: number; sentAt: string; since: string; name: string; problem: string; offline: boolean; office: boolean; practice: boolean; sheetsAllowed: boolean; account: string };
export const oldStation = () => call<OldStation>('GET', 'old-station');
export const oldConnect = (link: string, passphrase: string, test: boolean) => call<Told>('POST', 'old-station/connect', { link, passphrase, test });
export const oldDo = (what: 'disconnect' | 'send') => call<Told>('POST', `old-station/${what}`);
export const outsideStatus = () => call<{ google?: boolean; jamf?: boolean; solarWinds?: boolean; folder?: string; found?: boolean }>('GET', 'outside');
let linked: Promise<boolean> | null = null;
/** Whether ATS was started with the station's sign-ins: never with made-up records. Asked once. */
export const outsideLinked = () => linked ??= call<{ google?: boolean; jamf?: boolean; solarWinds?: boolean }>('GET', 'outside')
  .then((s) => !!(s.google || s.jamf || s.solarWinds), () => { linked = null; return false; });
export const person = (id: string) => call<PersonDetail>('GET', `person/${id}`);
export const repairs = (finished: boolean) => call<Repair[]>('GET', `repairs?finished=${finished}`);
export const loaners = () => call<Loaner[]>('GET', 'loaners');
export const everyone = () => call<PersonRow[]>('GET', 'everyone');
export const carts = () => call<CartRow[]>('GET', 'carts');
export const cart = (id: number) => call<CartDetail>('GET', `carts/${id}`);
export const cartLabels = (id: number) => call<{ code: string; name: string; building: string; slots: number; barcode: string }>('GET', `carts/${id}/labels`);
export const cards = (grade: string, without: boolean) => call<Card[]>('GET', `cards?grade=${encodeURIComponent(grade)}&without=${without}`);
export interface NameLabel { name: string; id: string; copies: number; barcode: string }
export const nameLabelBrother = (name: string, id: string, copies: number) => call<{ error: string; copies: number }>('POST', 'name-label/brother', { name, id, copies });
export const nameLabel = (name: string, id: string, copies: number) => call<{ error: string; label: NameLabel | null }>('POST', 'name-label', { name, id, copies });
export const report = (key: string, from: string, to: string, grade: string, before = 0, after = 0, everywhere = false) => call<ReportTable>('GET', `report?key=${key}&from=${from}&to=${to}&grade=${encodeURIComponent(grade)}&before=${before}&after=${after}&everywhere=${everywhere}`);
export const collections = () => call<{ key: string; list: ListRow; total: number; back: number }[]>('GET', 'collections');
export const collection = (id: number) => call<CollectionDetail>('GET', `collections/${id}`);
export const audits = () => call<{ key: string; list: ListRow; scanned: number; flagged: number; expected: number; missing: number }[]>('GET', 'audits');
export const audit = (id: number) => call<AuditDetail>('GET', `audits/${id}`);
export const batch = () => call<BatchItem[]>('GET', 'batch');
export const schools = () => call<School[]>('GET', 'schools');
export const recycles = () => call<{ key: string; list: ListRow; scanned: number; done: number }[]>('GET', 'recycles');
export const recycle = (id: number) => call<{ list: ListRow; rows: RecycleItem[] }>('GET', `recycles/${id}`);
export const settings = () => call<Setting[]>('GET', 'settings');
interface GoogleSend { id: number; at: string; asset: string; serial: string; state: string; kind: string; plan: string; note: string; tries: number }
export const sends = (to: 'Google' | 'SolarWinds' | 'Jamf') => call<{ linked: boolean; unlocked: boolean; rows: GoogleSend[] }>('GET', `sends/${to}`);
export interface LabelPrinters { ok: boolean; printers?: { name: string; online: boolean }[]; error?: string }
export const labelPrinters = () => call<LabelPrinters>('GET', 'label/printers');
/** A Brother template ATS can find by a short name. Tape and length in mm (0: couldn't be read). */
export interface LabelTemplate { path: string; name: string; folder: string; tape: number; length: number; objects: string[] }
export const labelTemplates = () => call<LabelTemplate[]>('GET', 'label/templates');
/** The Windows Open dialog on this computer. path: as it goes in Settings; null when closed without a file. */
export const pickTemplate = () => call<{ path?: string | null; error?: string }>('POST', 'label/pick', {});
/** Where to go to sign in, or nowhere: then the banner says why. */
export const signIn = (sheets = false) => call<{ url: string }>('POST', sheets ? 'sign-in?sheets' : 'sign-in');
export interface LogRow { seq: number; at: string; station: string; operator: string; action: string; asset: string; serial: string; person: string; note: string; undone: boolean; undo: boolean; id: string; canUndo: boolean }
export const adminLog = (q: string, before?: number, count?: number) => call<LogRow[]>('GET', `log?q=${encodeURIComponent(q)}${before ? `&before=${before}` : ''}${count ? `&count=${count}` : ''}`);
export const backups = () => call<{ name: string; at: string; mb: number }[]>('GET', 'backups');
export const readList = (kind: string, file: File) => call<ListFile>('POST', `list/read?kind=${kind}&name=${encodeURIComponent(file.name)}`, file);
export const planList = (body: { kind: string; values: Record<string, string>; replace: boolean }) => call<ListPlan>('POST', 'list/plan', body);
export const act = (path: string, body?: unknown) => call<Reply>('POST', path, body);

/** "2026-12-07 8:29 AM" on this PC's clock. */
export function localTime(utc: string, dateOnly = false): string {
  const d = new Date(utc);
  if (Number.isNaN(d.getTime())) return utc;
  const two = (n: number) => String(n).padStart(2, '0');
  const day = `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`;
  return dateOnly ? day : `${day} ${d.getHours() % 12 || 12}:${two(d.getMinutes())} ${d.getHours() < 12 ? 'AM' : 'PM'}`;
}
