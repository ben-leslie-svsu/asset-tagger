// Starts a fresh ATS on made-up records for each test, and drives it as a person with a scanner would.
const { before, beforeEach, after, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const os = require('node:os');
const path = require('node:path');
const { chromium } = require('playwright');

/** Each file has a port of its own, so they can run side by side. */
module.exports = function desk(offset, schools = false, more = []) {
  const port = Number(process.env.ATS_TEST_PORT ?? 5290) + offset, at = `http://127.0.0.1:${port}/`;
  const t = { at, folder: () => path.join(os.tmpdir(), `ats-demo-${os.userInfo().username}-${port}`, 'new') };
  let hub, errors;
  t.startHub = async (from = ['--demo', ...(schools ? [] : ['--no-schools']), ...more]) => {
    hub = spawn('dotnet', [path.join(__dirname, '../../src/Ats.Hub/bin/Debug/net10.0/ats.dll'), ...from, '--no-browser', '--port', String(port)], { stdio: ['ignore', 'pipe', 'inherit'] });
    await new Promise((ok, no) => { hub.stdout.on('data', (d) => { if (String(d).includes('is running')) ok(); }); hub.on('exit', () => no(new Error('ATS did not start'))); });
  };
  t.stopHub = () => new Promise((ok) => { hub.removeAllListeners('exit'); hub.on('exit', ok); hub.kill(); });
  before(async () => { t.browser = await chromium.launch(); });
  after(async () => { await t.browser.close(); });
  beforeEach(async () => {
    await t.startHub();
    t.page = await t.browser.newPage({ viewport: { width: 1366, height: 768 } });
    t.page.setDefaultTimeout(8000); errors = []; t.page.on('pageerror', (e) => errors.push(e.message));
    await t.page.goto(at); await t.page.waitForSelector('section.scan');
    // A tech desk opens on Manage > Devices. These tests start where a tech checking devices out would: F2.
    if (await t.page.locator('.app.mode-Look').count() && !(await t.page.locator('[role=dialog]').count())) { await t.page.keyboard.press('F2'); await t.page.waitForSelector('.app.mode-HandOut'); }
  });
  afterEach(async () => { await t.page.close(); await t.stopHub(); assert.deepEqual(errors, []); });
  t.banner = (text) => t.page.locator('.banner h1', { hasText: text }).waitFor({ timeout: 4000 });
  t.scan = async (text) => { await t.page.keyboard.type(text); await t.page.keyboard.press('Enter'); };          // as fast as a scanner
  t.type = async (text) => { await t.page.keyboard.type(text, { delay: 70 }); await t.page.keyboard.press('Enter'); };
  t.click = (name) => t.page.getByRole('button', { name, exact: true }).click();
  // Manage's toolbar shows only under Manage (F4). The front office has its own tabs, always there.
  t.tab = async (name) => { if (await t.page.locator('.veil.window').count()) { await t.page.keyboard.press('Escape'); await t.many(t.page.locator('.veil.window'), 0); }   // a Settings window closes first
    const at = t.page.getByRole('tab', { name }); if (!(await at.isVisible())) { await t.many(t.page.getByRole('dialog'), 0); await t.page.keyboard.press('F4'); await t.page.getByRole('tablist', { name: 'Manage' }).waitFor(); } await at.click(); };
  // Settings is a menu: each part opens in a window of its own.
  t.part = async (title) => { await t.tab('Settings'); await t.page.locator('.settings-menu button', { has: t.page.locator('b', { hasText: new RegExp(`^${title}$`) }) }).click(); await t.page.getByRole('dialog', { name: title, exact: true }).waitFor(); };
  t.row = (text) => t.page.locator('tbody tr', { hasText: text });
  // The device list's Filter button: pick a choice from its menu. Its count shows on the button once picked.
  t.filter = async (name) => { await t.page.locator('.filter-button').click(); await t.page.getByRole('menuitemradio', { name: new RegExp(`^${name}\\s*[\\d,]+$`) }).click(); };
  // The count beside a choice in the Filter menu; the menu is closed again and the scan box has the focus.
  t.countOf = async (name) => {
    await t.page.locator('.filter-button').click();
    const n = await t.page.getByRole('menuitemradio', { name: new RegExp(`^${name}\\s*[\\d,]+$`) }).locator('b').innerText();
    await t.page.keyboard.press('Escape'); await t.page.locator('#scan').focus(); return n.replace(/,/g, '');
  };
  t.counted = (name, want) => until(() => t.countOf(name), (v) => v === String(want), want);
  t.filtered = async () => Number((await t.page.locator('.filter-button b').innerText()).replace(/,/g, ''));
  // The lists are read again just after the banner changes, so what they show is waited for, never read at once.
  const until = async (read, ok, want) => { let v; for (const end = Date.now() + 4000; ;) { v = await read(); if (ok(v)) return; if (Date.now() > end) assert.fail(`Expected ${want}, still ${JSON.stringify(v)}`); await new Promise((r) => setTimeout(r, 40)); } };
  t.shows = (at, want) => until(() => at.innerText(), (v) => (want instanceof RegExp ? want.test(v) : v === String(want)), want);
  t.many = (at, n) => until(() => at.count(), (v) => v === n, n);
  return t;
};
