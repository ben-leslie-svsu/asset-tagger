// Collection days, audits, settings and signing in, in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const google = require('./google.cjs');
const path = require('node:path');
const t = require('./desk.cjs')(2);
const { at, banner, scan, type, click, row, tab, shows, many } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.getByRole('dialog');
const chip = (name) => page.locator('.chips button', { hasText: name });

test('a collection day: start it, scan devices in, see who is left', async () => {
  await tab('Collection day'); await click('Start a collection day...'); await dialog().waitFor();
  await dialog().getByRole('checkbox', { name: '9', exact: true }).check(); await dialog().getByRole('checkbox', { name: '10', exact: true }).check();
  await many(dialog().getByRole('checkbox', { name: 'Rivera, Ana' }), 0);              // homerooms, only when it goes by homeroom
  await dialog().getByLabel(/^Name/).fill('Ninth and tenth'); await scan('DEMO1001'); await dialog().getByText('A scan was ignored').waitFor();
  await dialog().getByRole('button', { name: 'Start' }).click(); await banner('COLLECTING: Ninth and tenth');
  const left = Number(await chip('Still out').locator('b').innerText()); assert.ok(left > 2); await many(page.locator('tbody tr'), left);
  await scan('DEMO1001'); await banner('BACK DEMO1001'); await row('DEMO1001').waitFor({ state: 'detached' }); await shows(chip('Still out').locator('b'), String(left - 1));
  await chip('Scans').click(); await shows(row('DEMO1001'), /Avery Brooks[\s\S]*Checked in/);
  await page.keyboard.press('Control+z'); await banner('UNDONE DEMO1001'); await page.getByText('Nothing has been scanned yet.').waitFor();
  await chip('Groups').click(); await row('Grade 9 / Rivera, Ana').click(); await row('Avery Brooks').waitFor(); await many(row('Grade 10'), 0);
  await click('Print'); await page.locator('.sheet h1', { hasText: 'Ninth and tenth, still out' }).waitFor(); await page.keyboard.press('Escape');
  await click('All collection days'); await row('Ninth and tenth').click(); await banner('Ninth and tenth');
});

test('an audit: what is expected, flagged, and missing', async () => {
  await tab('Audit'); await click('Start an audit...'); await dialog().getByRole('radio', { name: 'Devices handed out to homerooms' }).check(); await dialog().getByRole('checkbox', { name: 'Rivera, Ana' }).check();
  await dialog().getByLabel(/^Name/).fill('Room 9'); await dialog().getByRole('button', { name: 'Start' }).click(); await banner('AUDIT: Room 9');
  const missing = Number(await t.countOf('Missing')); assert.ok(missing > 0);
  await scan('DEMO1001'); await banner('DEMO1001 IS FINE'); await t.counted('Missing', String(missing - 1));
  await scan('DEMO1020'); await banner('CHECK DEMO1020'); await t.filter('Flagged'); await shows(row('DEMO1020'), /decommissioned/i); await many(page.locator('tbody tr'), 1);
  await scan('DEMO1001'); await banner('ALREADY SCANNED');

  await click('Options'); await page.getByRole('switch', { name: 'Check labels' }).click(); await scan('DEMO1002'); await page.locator('.hold b', { hasText: 'DEMO1002' }).waitFor();
  await scan('DMX24103D'); await banner('WRONG LABEL DEMO1002'); await row('DEMO1003').waitFor();
  await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); await row('DEMO1001').waitFor();
});

test('two audits side by side', async () => {
  await tab('Audit');
  for (const [name, ...devices] of [['Before', 'DEMO1001', 'DEMO1002'], ['After', 'DEMO1001', 'DEMO1003']]) {
    if (name === 'After') await click('All audits');
    await click('Start an audit...'); await dialog().getByLabel(/^Name/).fill(name); await dialog().getByRole('button', { name: 'Start' }).click(); await banner(`AUDIT: ${name}`);
    for (const d of devices) { await scan(d); await banner(`${d} IS FINE`); }
  }
  await tab('Reports'); await page.getByRole('button', { name: 'Compare two audits' }).click();
  await shows(row('DEMO1002'), /Not found the second time/); await shows(row('DEMO1003'), /New the second time/); await many(row('DEMO1001'), 0);
});

test('settings: a window saves all of its part or none of it, and its lists are edited a line at a time', async () => {
  await t.part('Backups'); const win = page.getByRole('dialog', { name: 'Backups' }), save = win.getByRole('button', { name: 'Save', exact: true }); assert.ok(await save.isDisabled());
  // The bar behind rests in grey, and a scan still goes to it.
  await page.locator('.scan.resting').getByText('A window is open. A scan still works').waitFor(); await many(page.locator('.scan.away'), 0);
  await win.getByRole('button', { name: 'Cancel', exact: true }).focus(); await scan('9100009'); await banner('Grace Okonkwo'); await many(win, 1);
  const every = win.getByLabel(/^Back up every/), keep = win.getByLabel(/^Copies to keep/);
  await every.fill('20'); await keep.fill('0'); await save.click(); await banner('SETTINGS NOT SAVED'); await win.getByText(/^Nothing was saved/).waitFor(); assert.equal(await every.inputValue(), '20');
  await keep.fill('50'); await save.click(); await banner('SETTINGS SAVED'); await many(win, 0);
  await page.locator('.settings-menu', { hasText: 'Every 20 minutes when something changed, 50 copies kept' }).waitFor();

  await t.part('Check out and check in'); const w = page.getByRole('dialog', { name: 'Check out and check in' }), add = w.getByLabel('Add to Check-in reasons');
  await add.fill('Moved'); await page.keyboard.press('Enter'); await w.getByRole('button', { name: 'Take Moved off' }).waitFor();
  await add.fill('moved'); await w.getByText('That is in the list already.').waitFor(); assert.ok(await w.getByRole('button', { name: 'Add', exact: true }).isDisabled());   // the same, in other letters
  await add.fill(''); await w.getByRole('button', { name: 'Move Moved up' }).click(); assert.ok(await w.getByRole('button', { name: 'Move Moved down' }).isEnabled());
  const first = w.getByLabel('Check-in reasons 1', { exact: true }); await first.fill(''); await first.fill('Cracked screen'); assert.equal(await first.inputValue(), 'Cracked screen');   // emptied to be typed again, it stays
  const why = w.getByLabel(/^Ask why each device came back/); await why.focus(); await page.keyboard.press('Space'); assert.equal(await why.isChecked(), false);   // the keyboard works in a window
  await page.keyboard.press('F2'); await w.getByText('2 settings changed and not saved. Close anyway?').waitFor();   // another screen waits for the question
  await page.keyboard.press('Escape'); await page.keyboard.press('Escape'); await w.getByText(/2 settings changed and not saved/).waitFor();   // Esc twice loses nothing
  await click('Close without saving'); await many(w, 0);
  await t.part('Check out and check in'); await many(w.getByRole('button', { name: 'Take Moved off' }), 0);
  await add.fill('Moved'); await page.keyboard.press('Enter'); await w.getByRole('button', { name: 'Save', exact: true }).click(); await banner('SETTINGS SAVED'); await many(w, 0);
  await page.reload(); await page.waitForSelector('section.scan'); await t.part('Backups'); assert.equal(await every.inputValue(), '20');
  await t.part('Check out and check in'); await w.getByRole('button', { name: 'Take Moved off' }).waitFor();
});

test('signing in, by way of Google and back', async () => {
  const g = await google();
  const file = path.join(t.folder(), 'client_secret_test.json');
  try {
    await many(page.getByRole('button', { name: 'Sign in with Google' }), 0);
    await g.join(t.folder());
    await page.reload(); await page.waitForSelector('section.scan'); await scan('9100009'); await banner('SIGN IN FIRST');
    await click('Sign in with Google'); await banner('SIGNED IN'); await page.locator('.operator', { hasText: 'kim@example.org' }).waitFor(); assert.equal(page.url(), at);
    await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT DEMO1007');
    await click('Sign out'); await banner('SIGNED OUT'); await scan('9100001'); await banner('SIGN IN FIRST');
  } finally { g.close(); await fs.rm(file, { force: true }); }
});

test('labels: checked, a test print, printed after tagging, and reprinted (made-up records never reach a printer)', async () => {
  await t.part('Tagging and labels'); const save = page.getByRole('button', { name: 'Save', exact: true }), template = page.locator('[name=LabelTemplate]');
  await template.fill('label.txt'); await save.click(); await banner('SETTINGS NOT SAVED');
  await template.fill('templates\\Brother\\made-up.lbx'); await page.locator('[name=LabelAfterTag]').check(); await save.click(); await banner('SETTINGS SAVED');
  await page.locator('.settings-menu', { hasText: 'Labels from made-up.lbx, printed when tagged' }).waitFor(); await t.part('Tagging and labels');
  await page.locator('select[name=LabelPrinter] option', { hasText: 'Made-up label printer' }).waitFor({ state: 'attached' });
  await click('Print a test label'); await banner('TEST LABEL PRINTED');
  await tab('New asset setup'); await t.scan('5CD0000091'); await banner(/^LABEL PRINTED DEMO\d+/);
  const asset = (await page.locator('.banner h1').innerText()).replace('LABEL PRINTED ', '');
  await tab('Devices'); await click('Reprint label'); await banner(`LABEL PRINTED ${asset}`); await page.getByText('Last: Label printed').waitFor();   // its window is open await banner(`LABEL PRINTED ${asset}`);
});
