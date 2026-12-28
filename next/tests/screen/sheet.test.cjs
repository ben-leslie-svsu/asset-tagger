// IT's station and a front office, two programs with records of their own, and a stand-in for the Google Sheet between them.
const { test, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const google = require('./google.cjs');
// Both start from the front office's made-up records. IT's is made a tech desk again: so it has the loaners.
const it = require('./desk.cjs')(7, true, ['--office']), of = require('./desk.cjs')(8, true, ['--office']);
const sheet = 'sheet-for-the-tests-1', words = 'correct horse battery';
const dialog = (t) => t.page.locator('[role=dialog]:not(.list-window)');   // a question, not a Settings window
/** Sharing is in Settings: at a tech desk in its Office and sharing window, at a front office on the page itself. */
async function sharing(t) { await t.tab('Settings'); await t.page.locator('.settings-menu, .settings section[aria-label="Front office"]').first().waitFor(); if (await t.page.locator('.settings-menu').count()) await t.part('Office and sharing'); }
let g;
// The setup card goes on a "USB stick": a folder both programs are told about.
const usb = require('node:fs').mkdtempSync(path.join(require('node:os').tmpdir(), 'ats-usb-')); process.env.ATS_USB_FOLDER = usb;

beforeEach(async () => {
  g = await google(); g.sheets[sheet] = { Sheet1: [] };
  await it.stopHub(); await it.startHub(['--db', it.folder(), '--leave-office']); await it.page.reload(); await dialog(it).getByRole('button', { name: 'Start' }).click(); await it.banner('WORKING AT: North High');
});
afterEach(() => g.close());

async function allow(t) { await g.join(t.folder()); await t.page.reload(); await t.page.waitForSelector('section.scan'); await sharing(t); await t.click('Allow Google Sheets...'); await t.banner('GOOGLE SHEETS ALLOWED'); await sharing(t); }
const link = `https://docs.google.com/spreadsheets/d/${sheet}/edit?gid=0#gid=0`;
/** IT connects: ATS makes the passphrase and shows the setup card. It goes on the "USB stick"; the code is returned. */
async function connectIt(name = 'Connect the front office of North High...', to = link) {
  await it.click(name); await dialog(it).getByLabel('Link of the Google Sheet').fill(to); await dialog(it).getByRole('button', { name: 'Connect', exact: true }).click();
  await dialog(it).getByRole('img', { name: 'Setup card' }).waitFor({ timeout: 15000 });
  const code = (await dialog(it).locator('#ask-text').innerText()).match(/Code: (\d{3}) (\d{3})/).slice(1).join('');
  await dialog(it).getByRole('button', { name: 'Save to USB stick' }).click(); await it.banner('SAVED TO THE USB STICK');
  return code;
}
/** The front office types the code; the card is found on the stick. */
async function connectOffice(code) { await of.click('Connect to IT...'); await dialog(of).getByLabel('The 6-digit code IT read out').fill(code); await dialog(of).getByRole('button', { name: 'Connect', exact: true }).click(); }
async function both() { await allow(it); const code = await connectIt(); await allow(of); await connectOffice(code); await of.banner('CONNECTED TO IT'); await sync(it, of); }
/** Rather than wait half a minute. */
async function sync(...all) { for (const t of all) { await new Promise((ok) => setTimeout(ok, 2200)); await sharing(t); await t.click('Sync now'); } await new Promise((ok) => setTimeout(ok, 1800)); }
const state = () => of.page.locator('header .sync');

test('connected, a loan at the desk is there at IT, and what IT does comes back', async () => {
  await many(state(), 0); await both(); await of.shows(state(), 'Up to date');
  assert.equal(g.asked.at(-1).access_type, 'offline'); assert.match(g.asked.at(-1).scope, /spreadsheets$/);
  assert.doesNotMatch(JSON.stringify(g.sheets), /Avery|9100001|DEMO1|North/); assert.deepEqual(Object.keys(g.sheets[sheet]), ['Sheet1', 'ATS', 'IT', 'Front office']);
  await of.tab('Loaners'); await of.many(of.page.locator('tbody tr'), 3); await of.page.keyboard.press('Escape');
  await of.scan('9100001'); await of.scan('DEMO1023'); await of.scan('DEMO1001'); await of.page.locator('[role=dialog]:not(.list-window)').getByRole('button', { name: 'Lend DEMO1023' }).click(); await of.banner('LOANED DEMO1023');
  // Nobody touches IT's screen: it shows by itself.
  await it.tab('Repairs'); await it.row('DEMO1001').waitFor({ timeout: 40000 }); await it.shows(it.row('DEMO1001'), /In repair[^]*DEMO1023/); await it.tab('Loaners'); await it.shows(it.row('DEMO1023'), /Avery Brooks/);
  await sync(of); await of.shows(state(), 'Up to date'); await of.scan('DEMO1023'); await of.banner('LOANER BACK DEMO1023'); await sync(it); await it.tab('Loaners'); await it.many(it.page.locator('tbody tr', { hasText: 'Avery Brooks' }), 0);
});

test('without internet the desk works on, and it all arrives later; both at once is asked', async () => {
  await both(); g.off = true; await of.scan('9100003'); await of.scan('DEMO1023'); if (await of.page.getByRole('button', { name: 'No, just the loaner' }).count()) await of.click('No, just the loaner'); await of.banner('LOANED DEMO1023'); await of.shows(state(), /^Working offline, 1 change waiting, last synced \d/);
  // Meanwhile IT lends the same one to somebody else.
  await it.page.keyboard.press('F2'); await it.scan('9100002'); await it.scan('DEMO1023'); await it.banner('LOANED DEMO1023'); const lent = async (t, who) => { await t.tab('Loaners'); await t.shows(t.row('DEMO1023'), who); };
  g.off = false; await sync(of, it); await it.shows(it.page.getByRole('tab', { name: /Front office/ }), /1 to decide/); await lent(it, /Mateo Alvarez/); await lent(of, /Priya Natarajan/);
  await it.tab('Front office'); await it.page.locator('article', { hasText: 'Priya Natarajan' }).getByText('on loan to Mateo Alvarez').waitFor(); if (process.env.SHOTS) { await it.page.screenshot({ path: `${process.env.SHOTS}/clash.png` }); await sharing(it); await it.page.getByRole('heading', { name: 'Sharing with front offices' }).scrollIntoViewIfNeeded(); await it.page.screenshot({ path: `${process.env.SHOTS}/settings.png` }); await of.page.screenshot({ path: `${process.env.SHOTS}/office.png` }); await it.tab('Front office'); }
  await it.click('Keep what is here...'); await dialog(it).getByText('it is told how things stand').waitFor(); await it.page.keyboard.press('Enter'); await many(dialog(it), 1); await it.click('Yes, keep what is here'); await it.banner('KEPT AS IT IS HERE'); await it.page.getByText('Nothing to decide').waitFor();
  await sync(it, of); await lent(of, /Mateo Alvarez/); await of.shows(state(), 'Up to date');
});

test('a wrong code, a wrong link, and the box left empty on Google\'s page', async () => {
  await allow(it); await it.click('Connect the front office of North High...'); await dialog(it).getByLabel('Link of the Google Sheet').fill('hello');
  await dialog(it).getByRole('button', { name: 'Connect', exact: true }).click(); await dialog(it).getByText('That is not the link of a Google Sheet').waitFor(); await it.page.keyboard.press('Escape');
  await it.click('Connect the front office of North High...'); await dialog(it).getByLabel('Link of the Google Sheet').fill('https://docs.google.com/spreadsheets/d/another-sheet-that-is-not-there/edit'); await dialog(it).getByRole('button', { name: 'Connect', exact: true }).click();
  await it.banner('NOT CONNECTED'); await it.page.getByText('There is no Sheet at that link').waitFor();
  const code = await connectIt();
  g.untick = true; await g.join(of.folder()); await of.page.reload(); await of.page.waitForSelector('section.scan'); await sharing(of); await of.click('Allow Google Sheets...'); await of.page.getByText('tick the box for Google Sheets').waitFor(); g.untick = false;
  await allow(of); await connectOffice(code === '000000' ? '111111' : '000000'); await dialog(of).getByText("That code doesn't open this setup card").waitFor(); await of.page.keyboard.press('Escape'); await many(state(), 0);
  await connectOffice(code); await of.banner('CONNECTED TO IT'); assert.deepEqual(await fs.readdir(usb), []);   // the card is gone from the stick
  // Google takes the permission away: it says so, and what to do.
  g.revoked = true; await of.stopHub(); await of.startHub(['--db', of.folder()]); await of.page.reload(); await of.shows(state(), /^Not shared/); await sharing(of); await of.page.getByText('Allow Google Sheets again').waitFor(); g.revoked = false; await of.click('Use another account...'); await of.banner('GOOGLE SHEETS ALLOWED');
  // What opens it is in a file of its own, for this user only, and in no backup.
  const f = path.join(of.folder(), 'google-sheets.key'); if (process.platform !== 'win32') assert.equal((await fs.stat(f)).mode & 0o777, 0o600);   // on Windows, DPAPI keeps it to this user const db = await fs.readFile(path.join(of.folder(), 'ats.db'), 'latin1'); assert.ok(!db.includes(words)); assert.ok(!(await fs.readFile(f, 'utf8')).includes(words)); assert.ok(!db.includes('refresh'));
  await sharing(of); await of.click('Disconnect...'); await of.page.getByRole('button', { name: 'Yes, disconnect' }).click(); await of.banner('DISCONNECTED'); await many(state(), 0); assert.ok(!(await fs.readFile(f, 'utf8')).includes('keep'));
});
const many = (l, n) => of.many(l, n);

test('a front office is made and connected to IT in one step', async () => {
  await allow(it); const code = await connectIt();
  await of.stopHub(); await of.startHub(['--db', of.folder(), '--leave-office']); await of.page.reload(); await dialog(of).getByRole('button', { name: 'Start' }).click(); await of.banner('WORKING AT: North High');
  await allow(of); await of.part('Office and sharing'); await of.click('Make this the front office desk...'); await dialog(of).getByLabel('The 6-digit code IT read out (to connect to IT)').fill(code);
  await of.click('Make it the front office'); await of.banner('CONNECTED TO IT'); await sync(it, of); await of.shows(state(), 'Up to date');
});
