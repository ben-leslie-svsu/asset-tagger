import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { act, all as readAll, Failed, open, ping, signIn, Unreachable, type Everything, type Mode, type Reply, type Row, type State } from './api';
import { Ask } from './Ask';
import { Banner } from './Banner';
import { BatchList } from './Batch';
import { CartList } from './Carts';
import { AuditList, CollectionList } from './Collections';
import { DeviceList } from './DeviceList';
import { LoanerList, MissingList, PeopleList, RepairList } from './Lists';
import { DevicePanel, HeldPanel, OldPanel, PersonPanel, windowOpen } from './Panels';
import { RowMenu } from './RowMenu';
import { MenuBar, type MenuActs } from './MenuBar';
import { Paper, Sheet } from './paper';
import { Records } from './Records';
import { RecycleList } from './Recycling';
import { Reports } from './Reports';
import type { Scope } from './school';
import { Choice, ScanBar, type Matches } from './ScanBar';
import { TilesContext, useMedia } from './Table';
import { Hint } from './Hint';
import { SettingsPage, unsavedSettings } from './SettingsPage';
import { AdminLog } from './AdminLog';
import { DeskView, JobsHome, jobs, useLayout, useTiles, type Job } from './Layouts';
import { FrontOffice, howItGoes } from './Sharing';
import { TicketUrl } from './Ticket';
import { useCutScans, useScansElsewhere } from './typing';
import { deskPill } from './Desks';

/** The top bar: devices going out and coming in, and everything else under Manage. */
/** What the Check in/out button says while the desk is checking devices out or in. */
const checkText: Partial<Record<Mode, string>> = { HandOut: 'Checking out', CheckIn: 'Checking in' };
const checking = (m: Mode) => m === 'HandOut' || m === 'CheckIn' || m === 'Auto';

const tabs = ['Devices', 'Repairs', 'Loaners', 'People', 'Carts', 'Collections', 'Audits', 'Recycling', 'Batch', 'Reports', 'Records', 'Admin log', 'Settings', 'Front office', 'Missing'] as const;
type Tab = (typeof tabs)[number];
const officeTabs: Tab[] = ['Loaners', 'Repairs', 'Missing', 'Settings'];
/** Manage's toolbar: the list each one shows, and what a scan does there. Look only opens what it finds. The less used ones come after a gap. */
/** Group 0: every day. 1: now and then. 2: looking after the station, at the right. */
type Item = { text: string; tab: Tab; mode: Mode; group?: 1 | 2 };
const manage: Item[] = [
  { text: 'Devices', tab: 'Devices', mode: 'Look' },
  { text: 'People', tab: 'People', mode: 'Look' },
  { text: 'Carts', tab: 'Carts', mode: 'Cart' },
  { text: 'Repairs', tab: 'Repairs', mode: 'Look' },
  { text: 'Loaners', tab: 'Loaners', mode: 'Look' },
  { text: 'New asset setup', tab: 'Devices', mode: 'Tag', group: 1 },
  { text: 'Audit', tab: 'Audits', mode: 'Audit', group: 1 },
  { text: 'Collection day', tab: 'Collections', mode: 'Collect', group: 1 },
  { text: 'Recycle', tab: 'Recycling', mode: 'Recycle', group: 1 },
  { text: 'Batch', tab: 'Batch', mode: 'Batch', group: 1 },
  { text: 'Reports', tab: 'Reports', mode: 'Look', group: 2 },
  { text: 'Records', tab: 'Records', mode: 'Look', group: 2 },
  { text: 'Admin log', tab: 'Admin log', mode: 'Look', group: 2 },
  { text: 'Settings', tab: 'Settings', mode: 'Look', group: 2 },
  { text: 'Front office', tab: 'Front office', mode: 'Look', group: 2 },
];
/** Where "Working on" matters: the device type is checked there, and the device list shows that type. */
const typed: Mode[] = ['HandOut', 'CheckIn', 'Cart', 'Batch', 'Look', 'Tag'];
/** These show one school's, or everything. */
const bySchool: string[] = ['Devices', 'Repairs', 'Loaners', 'People', 'Carts', 'Reports'];
/** These are worked on in their own list. */
const listOf: Partial<Record<Mode, Tab>> = { Cart: 'Carts', Collect: 'Collections', Audit: 'Audits', Recycle: 'Recycling', Batch: 'Batch' };

/** Resolves true when the records were read again (an import went in), so a form can start over. */
export type Send = (path: string, body?: unknown) => Promise<boolean | void>;

export function App() {
  const [all, setAll] = useState<Everything | null>(null);
  const [state, setState] = useState<State | null>(null);
  const [rows, setRows] = useState<Map<string, Row>>(new Map());
  const [away, setAway] = useState<'elsewhere' | 'off' | null>(null);
  // What went wrong in the program, which is still running: not the same as it not answering at all.
  const [failed, setFailed] = useState<string | null>(null);
  const trouble = useCallback((e: unknown) => { if (e instanceof Failed) setFailed(e.message); else setAway(e instanceof Unreachable ? e.why : 'off'); }, []);
  useEffect(() => { const on = (e: Event) => trouble((e as CustomEvent).detail); window.addEventListener('ats-problem', on); return () => window.removeEventListener('ats-problem', on); }, [trouble]);
  const [panel, setPanel] = useState<string | null>(null);
  const [picked, setTab] = useState<Tab>('Devices');
  const [everywhere, setEverywhere] = useState(false);
  // Each tech's own layout (Layouts.tsx). In Jobs, the job that is open, or none for the home screen.
  const [layout, setLayout] = useLayout(state?.signIn.email ?? '');
  const [job, setJob] = useState<Job | null>(null);
  const toHome = useRef(() => {});
  const [sheet, setSheet] = useState<ReactNode>(null);
  // What the menu bar asked a place to open: a Settings part, a list in Records, a report. n: asked again.
  const [want, setWant] = useState<{ part?: string; kind?: string; report?: string; n: number }>({ n: 0 });
  const scanBox = useRef<HTMLInputElement>(null);
  const queue = useRef<Promise<void>>(Promise.resolve());

  const office = !!state?.office, managing = !!state && !office && !checking(state.mode);
  const tab = office ? (officeTabs.includes(picked) ? picked : 'Loaners') : !managing || picked === 'Missing' || (picked === 'Front office' && !state?.shares.length) ? 'Devices' : picked;
  const tiles = useTiles(state?.signIn.email ?? '', tab);
  const lost = useRef(false);
  const cuts = useCutScans(all?.typedGapMs ?? 0, state?.ask?.id ?? 0);

  const show = useCallback((e: Everything) => { setAll(e); setState(e.state); setRows(new Map(e.rows.map((r) => [r.key, r]))); setAway(null); }, []);
  const start = useCallback(async () => {
    try { show(await open()); } catch (e) { trouble(e); }
  }, [show, trouble]);
  useEffect(() => { void start(); }, [start]);

  const take = useCallback((r: Reply) => {
    setState(r.state);
    if (r.rows.length || r.gone.length) setRows((old) => {
      const next = new Map(old);
      for (const k of r.gone) next.delete(k);
      for (const row of r.rows) next.set(row.key, row);
      return next;
    });
  }, []);

  // One at a time and in order, so a quick second scan waits for the first. A second click on the same button before
  // the first is done does nothing: a double-click does it once. Scans are all sent, and ATS decides about repeats.
  const pending = useRef(new Set<string>());
  const send = useCallback<Send>((path, body) => {
    const same = path === 'scan' ? '' : `${path} ${JSON.stringify(body ?? null)}`;
    if (same && pending.current.has(same)) return queue.current;
    if (same) pending.current.add(same);
    const mine = queue.current.then(async () => {
      try {
        const r = await act(path, body); if (r.reload) show(await readAll()); else take(r);
        // Just tagged, with labels printed then: print it now, in its turn.
        if (r.printLabel) { const l = await act('label', { id: r.printLabel }); take(l); }
        // Just handed out, with Student label on: the student's name label, the same way.
        if (r.printName) { const l = await act('name-label/handout', { ...r.printName, copies: 1 }); take(l); }
        return r.reload;
      } catch (e) { trouble(e); return false; } finally { if (same) pending.current.delete(same); }
    });
    queue.current = mine.then(() => undefined);
    return mine;
  }, [take, show, trouble]);

  // Another window may have taken over, or the program may have been closed. Or something came in from the Google Sheet.
  const news = useRef(0); news.current = state?.news ?? 0;
  useEffect(() => {
    if (away === 'elsewhere' || !all) return;
    const t = setInterval(() => { ping().then((p) => { if (p.news !== news.current) void send('news'); }).catch(trouble); }, 3000);
    return () => clearInterval(t);
  }, [away, all, send]);

  useEffect(() => { if (!state?.ask) lost.current = false; }, [state?.ask]);
  const asking = !!state?.ask, blocked = asking || !!away || !!sheet || failed != null;
  const focusScan = useCallback(() => scanBox.current?.focus({ preventScroll: true }), []);
  // Check out and Check in: the scan box finds in the device list too.
  const [listFind, setListFind] = useState('');
  const [filterSlot, setFilterSlot] = useState<HTMLDivElement | null>(null);
  const [findClear, setFindClear] = useState(0);
  const matches = useRef<Matches | null>(null);
  // A narrow window folds Manage's less used tabs into More.
  const fold = useMedia('(max-width: 1280px)');
  const clearFind = useCallback(() => { setFindClear((n) => n + 1); focusScan(); }, [focusScan]);
  // Back to the scan box after each thing done, but not out of another box somebody is writing in (news from the other
  // computer changes the banner too).
  useEffect(() => { if (!blocked && !writingElsewhere(scanBox.current)) focusScan(); }, [blocked, state?.banner.id, focusScan]);
  useScansElsewhere(all?.typedGapMs ?? 0, !blocked, (text) => { focusScan(); void send('scan', { text, typed: false }); });

  useEffect(() => {
    if (blocked) return;
    const down = (e: KeyboardEvent) => {
      const at = document.activeElement;
      const writing = at instanceof HTMLInputElement && at.type !== 'checkbox' && at.type !== 'radio' || at instanceof HTMLSelectElement || at instanceof HTMLTextAreaElement;
      // Enter or Space on a button, tick box or link presses it; only a scan's characters go to the scan box.
      const pressing = at instanceof HTMLButtonElement || at instanceof HTMLAnchorElement || at instanceof HTMLInputElement && (at.type === 'checkbox' || at.type === 'radio') || at instanceof HTMLElement && at.tagName === 'SUMMARY';
      const inWindow = at instanceof Element && !!at.closest('.dialog');
      // A Settings window with changes asks first, rather than losing them to another screen.
      if ((e.key === 'F2' || e.key === 'F3' || e.key === 'F4') && unsavedSettings()) { e.preventDefault(); return; }
      if (e.key === 'F2' || e.key === 'F3') { e.preventDefault(); if (!office) { void send('mode', { mode: e.key === 'F2' ? 'HandOut' : 'CheckIn' }); setPanel(null); } focusScan(); return; }
      // Esc closes the device or person that is open (in the scan box too, when it is empty: ScanBar).
      if (e.key === 'Escape' && !writing) { if (!windowOpen()) setPanel(null); focusScan(); return; }
      if (e.key === 'F4') { e.preventDefault(); if (!office) { void send('mode', { mode: 'Look' }); setTab('Devices'); setPanel(null); toHome.current(); } focusScan(); return; }
      if (e.key.toLowerCase() === 'z' && (e.ctrlKey || e.metaKey) && !e.shiftKey && !inWindow && (!writing || (at === scanBox.current && !scanBox.current?.value))) { e.preventDefault(); void send('undo'); return; }
      // A scan goes to the scan box wherever the cursor was left, unless somebody is writing in another box.
      if (!writing && !(pressing && (e.key === ' ' || e.key === 'Enter')) && (e.key.length === 1 || e.key === 'Enter') && !e.ctrlKey && !e.metaKey && !e.altKey) focusScan();
    };
    window.addEventListener('keydown', down, true);
    return () => window.removeEventListener('keydown', down, true);
  }, [blocked, focusScan, send, office]);
  // While a question is open its own keys apply, but F2-F4 must not reach the browser (F3 opens its Find bar, which would take the next scan).
  useEffect(() => {
    if (!blocked) return;
    const f = (e: KeyboardEvent) => { if (e.key === 'F2' || e.key === 'F3' || e.key === 'F4') e.preventDefault(); };
    window.addEventListener('keydown', f, true);
    return () => window.removeEventListener('keydown', f, true);
  }, [blocked]);

  // In Jobs, a key or a button that changes what scans do opens that job.
  useEffect(() => { if (state && state.mode !== 'Look') setJob((j) => (j?.mode === state.mode ? j : jobs.find((x) => x.mode === state.mode) ?? j)); }, [state?.mode]);   // eslint-disable-line react-hooks/exhaustive-deps
  // Coming away from carts, a collection or an audit, the devices are what matters.
  useEffect(() => { setTab((t) => (state && listOf[state.mode]) ?? (Object.values(listOf).includes(t) ? 'Devices' : t)); }, [state?.mode]);

  const toGoogle = async (sheets = false) => {
    try { const r = await signIn(sheets); if (r.url) window.location.assign(r.url); else show(await readAll()); } catch (e) { trouble(e); }
  };

  /** What another page lists, onto the Batch list. */
  const toBatch = useCallback((keys: string[]) => {
    void send('batch', { devices: keys.filter((k) => k[0] === 'd').map((k) => Number(k.slice(1))) }).then(() => { if (state?.mode !== 'Batch') void send('mode', { mode: 'Batch' }); setTab('Batch'); }); focusScan();
  }, [send, focusScan, state?.mode]);

  const list = useMemo(() => [...rows.values()], [rows]);
  const here = state?.here ?? '';
  useEffect(() => setEverywhere(false), [here]);
  // The browser's tab says it too.
  const practice = !!state?.practice;
  useEffect(() => { const base = practice ? 'ATS practice' : 'ATS'; document.title = office ? `Front office${here ? ` of ${here}` : ''} - ${base}` : base; }, [office, here, practice]);
  const coversKey = state?.covers.join('\n') ?? '';
  const scope = useMemo<Scope>(() => ({ here, covers: coversKey ? coversKey.split('\n') : [], all: everywhere }), [here, coversKey, everywhere]);
  const openPanel = useCallback((k: string) => { setPanel(k); focusScan(); }, [focusScan]);
  const closePanel = () => { setPanel(null); focusScan(); };
  // ATS starts on Manage > Devices. The Desk layout is for a busy scan desk, so it opens on the desk.
  const opened = useRef(false);
  useEffect(() => {
    if (!state || opened.current) return;
    opened.current = true;
    if (!state.office && layout === 'desk' && state.mode === 'Look' && !state.ask) void send('mode', { mode: 'Auto' });
  }, [state, layout, send]);
  // Manage's look-up opens whatever was scanned.
  useEffect(() => { if (state?.mode === 'Look' && state.select) setPanel(state.select); }, [state?.banner.id]);
  // Linked or taken off the list: there is nothing left to show.
  const shownPanel = panel?.[0] === 'o' && !rows.has(panel) ? null : panel;

  if (!state || !all) return away ? <Away why={away} retry={start} /> : <p className="loading">Opening the records...</p>;
  const oneBox = !office && checking(state.mode) && tab === 'Devices';
  const stamp = state.banner.id + state.news, sharing = state.shares[0] && howItGoes(state.shares[0]);
  const shared = { stamp, select: state.select, open: shownPanel, onOpen: openPanel, focusScan, scope, office };
  const clashes = state.shares.reduce((n, s) => n + s.clashes, 0);
  const badge = (t: Tab) => <>{t === 'Repairs' && state.repairs > 0 && <b>{state.repairs}</b>}{t === 'Front office' && clashes > 0 && <b className="late">{clashes} to decide</b>}{t === 'Front office' && state.shares.some((s) => s.problem) && <b className="late">Not shared</b>}{t === 'Loaners' && state.late > 0 && <b className="late">{state.late} overdue</b>}{t === (office ? 'Settings' : 'Records') && state.backupProblem && <b className="late">No backup</b>}</>;
  // What needs somebody, shown on Manage while checking devices out or in.
  const needs = [state.late > 0 && `${state.late} overdue`, clashes > 0 && `${clashes} to decide`, state.shares.some((s) => s.problem) && 'not shared', state.backupProblem && 'no backup'].filter(Boolean).join(', ');
  const shownTabs = manage.filter((i) => i.tab !== 'Front office' || state.shares.length > 0);
  const on = (i: Item) => state.mode === i.mode && (i.mode !== 'Look' || tab === i.tab);
  const go = (i: Item) => { if (state.mode !== i.mode) void send('mode', { mode: i.mode }); setTab(i.tab); setPanel(null); focusScan(); };
  const tick = here && !office && all.buildings.length > 1 && bySchool.includes(tab) && <label className="tick" title={`Off: only ${state.covers.join(' and ') || here}, and what has no school. A search looks everywhere either way`}><input type="checkbox" checked={everywhere} onChange={(e) => { setEverywhere(e.target.checked); focusScan(); }} />All schools</label>;
  const lay = office ? 'lists' : layout, atHome = lay === 'jobs' && !job, deskNow = lay === 'desk' && checking(state.mode);
  const setMode = (m: Mode) => { if (state.mode !== m) void send('mode', { mode: m }); setPanel(null); focusScan(); };
  toHome.current = () => setJob(null);
  const startJob = (j: Job) => { void send('mode', { mode: j.mode }); setPanel(null); focusScan(); setTab(j.tab as Tab); setJob(j); };
  const goHome = () => { setMode('Look'); setTab('Devices'); setJob(null); };
  const toManage = (t: Tab) => { setMode('Look'); setTab(t); };
  const banner = <Banner state={state} volume={all.alarmVolume} send={send} />;
  // The menu bar's items open ATS-Next's own places (MenuBar.tsx).
  const goTo = (t: Tab, w: { part?: string; kind?: string; report?: string } = {}) => {
    toManage(t); setPanel(null);
    if (lay === 'jobs') setJob({ id: t, name: t, mode: 'Look', tab: t, colour: '', about: () => '' });
    setWant((x) => ({ ...w, n: x.n + 1 }));
  };
  const acts: MenuActs = {
    tab: (t) => goTo(t as Tab), records: (kind) => goTo('Records', { kind }), report: (report) => goTo('Reports', { report }), part: (part) => goTo('Settings', { part }),
    job: (text) => { const i = manage.find((x) => x.text === text); if (i) { go(i); if (lay === 'jobs') { const j = jobs.find((x) => x.mode === i.mode); if (j) setJob(j); } } },
    sheet: setSheet,
  };
  const deskNav = (
    <nav aria-label="Scan mode">
      <button className={`mode ${state.mode === 'CheckIn' ? 'CheckIn' : 'HandOut'}`} aria-pressed={checking(state.mode)} disabled={!!state.lock} onClick={() => { if (state.mode !== 'Auto') setMode('Auto'); }}>Desk</button>
      <button className="mode Manage" aria-pressed={managing} disabled={!!state.lock} title={needs ? `Needs looking at: ${needs}` : 'Lists, reports, jobs and settings'} onClick={() => { if (!managing) toManage('Devices'); }}>Manage<kbd>F4</kbd>{!managing && needs && <b className="late">{needs}</b>}</button>
    </nav>
  );
  const jobsNav = (
    <nav aria-label="Jobs" className="jobsnav">
      <button className="mode Manage" aria-pressed={atHome} disabled={!!state.lock} onClick={goHome}>Jobs<kbd>F4</kbd></button>
      {job && <h1 className="crumb">{job.name}</h1>}
    </nav>
  );
  return (
    <Paper.Provider value={setSheet}>
    <TicketUrl.Provider value={all.ticketUrl}>
    <div className={`app mode-${state.mode} layout-${lay}`}>
      {state.practice && (
        <div className="practice" role="note">
          <strong>PRACTICE</strong>
          <span>{state.demo ? 'Made-up records. ' : ''}Nothing here counts or is sent anywhere.<Hint label="About practice">{state.shares.length ? 'Changes go to the test Sheet only, never to Google, Jamf or SolarWinds.' : 'Nothing is sent to Google, Jamf or SolarWinds.'} Use the live copy for real devices.</Hint></span>
        </div>
      )}
      {!office && <MenuBar state={state} rows={list} send={send} acts={acts} blocked={blocked} focusScan={focusScan} />}
      <header>
        {office ? <h1 className="desk" title="This computer is a front office desk: loaners, repairs and what is missing. IT does the rest.">Front office{here && <small>{here}</small>}</h1> : lay === 'jobs' ? jobsNav : lay === 'desk' ? deskNav : <nav aria-label="Scan mode">
          <button className="mode Manage" aria-pressed={managing} disabled={!!state.lock} title={needs ? `Needs looking at: ${needs}` : 'Devices, people, carts, audits, new asset setup, repairs, loaners and the rest'} onClick={() => { if (!managing) { void send('mode', { mode: 'Look' }); setTab('Devices'); setPanel(null); } focusScan(); }}>
            Manage<kbd>F4</kbd>{!managing && needs && <b className="late">{needs}</b>}
          </button>
          <button className={`mode checkio ${state.mode === 'CheckIn' ? 'CheckIn' : state.mode === 'HandOut' ? 'HandOut' : 'Auto'}`} aria-pressed={checking(state.mode)} disabled={!!state.lock} title="Check devices out to students and back in, in one box: a student card then a device checks it out; a device on its own shows what it is, with Check in. F2 is check out only, F3 check in only" onClick={() => { if (state.mode !== 'Auto') void send('mode', { mode: 'Auto' }); setTab('Devices'); setPanel(null); focusScan(); }}>
            {checkText[state.mode] ?? 'Check in/out'}<kbd>F2 F3</kbd>
          </button>
        </nav>}
        {!office && all.buildings.length > 1 && (state.signIn.email ? <Covers state={state} schools={all.buildings} send={send} />
          : <Choice text="At" value={here} from={here ? all.buildings : ['', ...all.buildings]} set={(v) => void send('option', { name: 'school', value: v })} />)}
        {!office && all.types.length > 1 && typed.includes(state.mode) && <Choice text="Working on" value={state.options.workingOn} from={all.types} set={(v) => void send('option', { name: 'workingOn', value: v })} />}
        <button className="undo" disabled={!state.undo || !!state.lock} onClick={() => { void send('undo'); focusScan(); }} title={state.undo ? `Undo: ${state.undo}` : 'Nothing to undo'}>
          Undo last{state.undo && <span>{state.undo}</span>}
        </button>
        {office && <button className="main" disabled={!!state.lock} title="Type the student's name or scan their card, then scan the loaner" onClick={() => { void send('do', { key: 'f0', action: 'handout' }); focusScan(); }}>Hand out device</button>}
        {office && sharing && <div className={`sync ${sharing.kind}`} role="status" title={sharing.about}><i />{sharing.text}</div>}
        {!office && state.desks && (() => { const p = deskPill(state.desks); return <div className={`sync ${p.kind}`} role="status" title={p.about}><i />{p.text}</div>; })()}
        <div className="operator">{state.operator}<small>{state.station}{state.signIn.email && <button className="link" onClick={() => void send('sign-out')}>Sign out</button>}</small></div>
        {state.signIn.ready && !state.signIn.email && <button className={state.signIn.needed ? 'main' : ''} onClick={() => void toGoogle()}>Sign in with Google</button>}
      </header>
      <ScanBar state={state} all={all} box={scanBox} send={send} blocked={blocked} onOptions={state.office ? undefined : () => { if (lay === 'desk' || checking(state.mode)) toManage('Settings'); else { setTab('Settings'); setPanel(null); } if (lay === 'jobs') setJob({ id: 'Settings', name: 'Settings', mode: 'Look', tab: 'Settings', colour: '', about: () => '' }); }} onCancel={() => { if (!windowOpen()) setPanel(null); if (lay === 'desk' && !state.hold && (state.mode === 'HandOut' || state.mode === 'CheckIn')) setMode('Auto'); }} find={oneBox ? { set: setListFind, slot: setFilterSlot, matches, clear: findClear } : undefined} />
      {!deskNow && banner}
      {managing && lay !== 'jobs' && (
        <div className="tabs manage" role="tablist" aria-label="Manage">
          {(fold ? manage.filter((i) => !i.group) : shownTabs).map((i, n, list) => (
            <button key={i.text} role="tab" className={i.group !== list[n - 1]?.group ? `gap g${i.group}` : ''} aria-selected={on(i)} onClick={() => go(i)}>{i.text}{badge(i.tab)}</button>
          ))}
          {fold && <MoreTabs items={shownTabs.filter((i) => i.group)} on={on} go={go} badge={badge} alert={clashes > 0 || state.shares.some((s) => s.problem) || !!state.backupProblem} />}
          {tick}
        </div>
      )}
      <main>
        {deskNow ? <DeskView state={state} stamp={stamp} banner={banner} setMode={setMode} manage={(t) => toManage(t)} undo={(id) => void send('undo-step', { id })} />
        : atHome ? <JobsHome state={state} start={startJob} link={(t) => { toManage(t as Tab); setJob({ id: t, name: t, mode: 'Look', tab: t, colour: '', about: () => '' }); }} />
        : <TilesContext.Provider value={lay === 'jobs' ? tiles : null}><section className="list" aria-label={tab}>
          {office ? (
            <div className="tabs" role="tablist" aria-label="Lists">
              {officeTabs.map((t) => <button key={t} role="tab" aria-selected={tab === t} onClick={() => { setTab(t); setPanel(null); focusScan(); }}>{t}{badge(t)}</button>)}
            </div>
          ) : null}
          {tab === 'Devices' ? <DeviceList scope={scope} rows={list} state={state} defaultType={all.defaultType} open={shownPanel} onOpen={openPanel} focusScan={focusScan} toBatch={toBatch} lead={!managing ? tick : undefined} outside={oneBox ? { find: listFind, slot: filterSlot, matches, clear: clearFind } : undefined} />
            : tab === 'Missing' ? <MissingList {...shared} rows={list} /> : tab === 'Repairs' ? <RepairList {...shared} /> : tab === 'Loaners' ? <LoanerList {...shared} /> : tab === 'People' ? <PeopleList {...shared} send={send} />
            : tab === 'Carts' ? <CartList {...shared} state={state} send={send} /> : tab === 'Collections' ? <CollectionList {...shared} at={state.mode === 'Collect' ? state.collection : 0} send={send} /> : tab === 'Audits' ? <AuditList {...shared} at={state.mode === 'Audit' ? state.audit : 0} send={send} />
            : tab === 'Recycling' ? <RecycleList {...shared} at={state.mode === 'Recycle' ? state.recycle : 0} send={send} />
            : tab === 'Batch' ? <BatchList {...shared} state={state} schools={all.buildings.length > 0} types={all.types.length} send={send} />
            : tab === 'Settings' ? <SettingsPage stamp={stamp} state={state} all={all} send={send} want={want} allow={() => void toGoogle(true)} layout={layout} setLayout={(l) => { setLayout(l); if (l === 'jobs') setJob({ id: 'Settings', name: 'Settings', mode: 'Look', tab: 'Settings', colour: '', about: () => '' }); }} /> : tab === 'Front office' ? <FrontOffice stamp={stamp} state={state} send={send} /> : tab === 'Reports' ? <Reports {...shared} toBatch={toBatch} all={all.reports} grades={all.grades} want={want} /> : tab === 'Admin log' ? <AdminLog stamp={stamp} /> : <Records stamp={stamp} problem={state.backupProblem} types={all.types} send={send} want={want} />}
        </section></TilesContext.Provider>}
        <RowMenu send={send} locked={!!state.lock} onOpen={openPanel} />
        {shownPanel?.[0] === 'd' && <DevicePanel key={shownPanel} id={shownPanel} stamp={stamp} locked={!!state.lock} send={send} onOpen={openPanel} onClose={closePanel} />}
        {shownPanel?.[0] === 'p' && <PersonPanel key={shownPanel} id={shownPanel} stamp={stamp} locked={!!state.lock} send={send} onOpen={openPanel} onClose={closePanel} />}
        {shownPanel?.[0] === 'k' && rows.has(shownPanel) && <HeldPanel row={rows.get(shownPanel)!} locked={!!state.lock} send={send} onClose={closePanel} />}
        {shownPanel?.[0] === 'o' && <OldPanel key={shownPanel} row={rows.get(shownPanel)!} locked={!!state.lock} send={send} onClose={closePanel} />}
      </main>
      {state.ask && !away && <Ask key={state.ask.id} ask={state.ask} gapMs={all.typedGapMs} cuts={cuts} lost={lost} send={send} />}
      {sheet && <Sheet close={() => setSheet(null)}>{sheet}</Sheet>}
      {away && <Away why={away} retry={start} />}
      {failed != null && !away && <Failure text={failed} close={() => { setFailed(null); void readAll().then(show, trouble); }} />}
    </div>
    </TicketUrl.Provider>
    </Paper.Provider>
  );
}

/**
 * The schools the signed-in tech covers, picked once and kept with their sign-in. Where new devices and carts go is one of
 * them. A tech at one building picks just that one.
 */
function Covers({ state, schools, send }: { state: State; schools: string[]; send: Send }) {
  const [open, setOpen] = useState(false), [picked, setPicked] = useState<string[]>([]);
  const shown = state.covers.length > 1 ? state.covers.join(', ') : state.here || 'Pick...';
  const toggle = (s: string) => setPicked((p) => (p.includes(s) ? p.filter((x) => x !== s) : [...p, s]));
  return (
    <div className="covers">
      <span>At</span>
      <button aria-haspopup="dialog" aria-expanded={open} onClick={() => { setPicked(state.covers.length ? state.covers : state.here ? [state.here] : []); setOpen(!open); }}>{shown} ▾</button>
      {open && (
        <div className="covers-pop" role="dialog" aria-label="Schools you cover">
          <p>The schools you work at. Hand-outs, check-ins and the lists take all of them. Kept with your sign-in on this station.</p>
          {schools.map((s) => <label key={s} className="tick"><input type="checkbox" checked={picked.includes(s)} onChange={() => toggle(s)} />{s}</label>)}
          {state.covers.length > 1 && <label className="field"><span>New devices and carts go to</span>
            <select value={state.here} onChange={(e) => { void send('option', { name: 'school', value: e.target.value }); }}>{state.covers.map((s) => <option key={s}>{s}</option>)}</select></label>}
          <div className="row"><button className="main" disabled={!picked.length} onClick={() => { void send('option', { name: 'covers', value: picked.join('\n') }); setOpen(false); }}>Save</button><button onClick={() => setOpen(false)}>Cancel</button></div>
        </div>
      )}
    </div>
  );
}

function Failure({ text, close }: { text: string; close: () => void }) {
  return (
    <div className="veil">
      <div className="dialog" role="alertdialog" aria-labelledby="failed" aria-describedby="failed-text">
        <h2 id="failed">That didn't work</h2>
        <p id="failed-text">ATS had a problem with it: {text}</p>
        <p>It may not have been saved. Check it in the list, then go on.</p>
        <div className="answers"><button className="main" onClick={close}>OK</button></div>
      </div>
    </div>
  );
}

function Away({ why, retry }: { why: 'elsewhere' | 'off'; retry: () => Promise<void> }) {
  return (
    <div className="veil">
      <div className="dialog" role="alertdialog" aria-labelledby="away">
        <h2 id="away">{why === 'elsewhere' ? 'ATS is open in another window' : 'ATS is not running'}</h2>
        <p>{why === 'elsewhere' ? 'One window works at a time, so scans can\'t be split between two. Scans here do nothing until you switch back.' : 'Start ATS again on this PC, then try again. If you had just scanned something, check it in the list: it may not have been saved.'}</p>
        <div className="answers"><button className="main" onClick={() => void retry()}>{why === 'elsewhere' ? 'Use ATS here' : 'Try again'}</button></div>
      </div>
    </div>
  );
}

/** Somebody is in a box other than the scan box, where keys go into it. */
function writingElsewhere(scan: HTMLInputElement | null): boolean {
  const at = document.activeElement;
  // Picking from a menu, such as the Filter button's, counts too.
  return at !== scan && ((at instanceof HTMLInputElement && at.type !== 'checkbox') || at instanceof HTMLSelectElement || at instanceof HTMLTextAreaElement || !!at?.closest('[role=menu]'));
}

/** Manage's less used tabs, in a narrow window: one tab that opens a menu of them, and names the one that is open. */
function MoreTabs({ items, on, go, badge, alert }: { items: Item[]; on: (i: Item) => boolean; go: (i: Item) => void; badge: (t: Tab) => ReactNode; alert: boolean }) {
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    box.current?.querySelector<HTMLElement>('[role=menuitemradio]')?.focus();
    const away = (e: MouseEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    document.addEventListener('mousedown', away);
    return () => document.removeEventListener('mousedown', away);
  }, [open]);
  const current = items.find(on);
  return (
    <div className="more-tabs filter" ref={box} onKeyDown={(e) => { if (open && e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setOpen(false); } }}>
      <button role="tab" className="gap" aria-selected={!!current} aria-haspopup="menu" aria-expanded={open} onClick={() => setOpen(!open)}>
        {current?.text ?? 'More'}{alert && !open && <b className="late">!</b>}<span aria-hidden="true" className="caret">▾</span>
      </button>
      {open && <div role="menu" aria-label="More" className="filter-menu">{items.map((i) => <button key={i.text} role="menuitemradio" aria-checked={on(i)} onClick={() => { setOpen(false); go(i); }}>{i.text}{badge(i.tab)}</button>)}</div>}
    </div>
  );
}
