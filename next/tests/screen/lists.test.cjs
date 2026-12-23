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
  const missing = Number(await chip('Missing').locator('b').innerText()); assert.ok(missing > 0);
  await scan('DEMO1001'); await banner('DEMO1001 IS FINE'); await shows(chip('Missing').locator('b'), String(missing - 1));
  await scan('DEMO1020'); await banner('CHECK DEMO1020'); await chip('Flagged').click(); await shows(row('DEMO1020'), /decommissioned/i); await many(page.locator('tbody tr'), 1);
  await scan('DEMO1001'); await banner('ALREADY SCANNED');

  await click('Options'); await page.getByRole('switch', { name: 'Check labels' }).click(); await tab('Audit'); await scan('DEMO1002'); await page.locator('.hold b', { hasText: 'DEMO1002' }).waitFor();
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

test('settings: changed together, refused together', async () => {
  await tab('Settings'); const save = page.getByRole('button', { name: 'Save settings' }); assert.ok(await save.isDisabled());
  const days = page.getByLabel(/^Suspected missing/), keep = page.getByLabel(/^Copies to keep/), reasons = page.getByLabel(/^Reasons to pick from/);
  await days.fill('30'); await keep.fill('0'); await save.click(); await banner('SETTINGS NOT SAVED'); assert.equal(await days.inputValue(), '30');
  await keep.fill('50'); await reasons.fill('Moved\nBroken hinge'); await save.click(); await banner('SETTINGS SAVED'); await page.getByText('Everything is saved.').waitFor(); assert.equal(await days.inputValue(), '30');
  await reasons.click(); await page.keyboard.type('x'); assert.match(await reasons.inputValue(), /x/);           // writing here stays here
  await click('Put back'); assert.equal(await reasons.inputValue(), 'Moved\nBroken hinge');
  await page.reload(); await page.waitForSelector('.banner'); await tab('Settings'); assert.equal(await days.inputValue(), '30');
});

test('signing in, by way of Google and back', async () => {
  const g = await google();
  const file = path.join(t.folder(), 'client_secret_test.json');
  try {
    await many(page.getByRole('button', { name: 'Sign in with Google' }), 0);
    await g.join(t.folder());
    await page.reload(); await page.waitForSelector('.banner'); await scan('9100009'); await banner('SIGN IN FIRST');
    await click('Sign in with Google'); await banner('SIGNED IN'); await page.locator('.operator', { hasText: 'kim@example.org' }).waitFor(); assert.equal(page.url(), at);
    await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT DEMO1007');
    await click('Sign out'); await banner('SIGNED OUT'); await scan('9100001'); await banner('SIGN IN FIRST');
  } finally { g.close(); await fs.rm(file, { force: true }); }
});

test('labels: checked, a test print, printed after tagging, and reprinted (made-up records never reach a printer)', async () => {
  await tab('Settings'); const save = page.getByRole('button', { name: 'Save settings' }), template = page.locator('[name=LabelTemplate]');
  await template.fill('label.txt'); await save.click(); await banner('SETTINGS NOT SAVED');
  await template.fill('templates\\Brother\\made-up.lbx'); await page.locator('[name=LabelAfterTag]').check(); await save.click(); await banner('SETTINGS SAVED');
  await click('Check printers'); await page.getByText('Made-up label printer: on').waitFor();
  await click('Print a test label'); await banner('TEST LABEL PRINTED');
  await tab('New asset setup'); await t.scan('5CD0000091'); await banner(/^LABEL PRINTED DEMO\d+/);
  const asset = (await page.locator('.banner h1').innerText()).replace('LABEL PRINTED ', '');
  await tab('Devices'); await click('Reprint label'); await banner(`LABEL PRINTED ${asset}`); await page.getByText('Last: Label printed').waitFor();   // its window is open await banner(`LABEL PRINTED ${asset}`);
});
