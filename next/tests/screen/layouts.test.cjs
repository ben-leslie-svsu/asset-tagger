// The three screen layouts (Settings > Screen layout), in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(9);
const { banner, scan, tab, many, shows } = t;
let page; beforeEach(() => { page = t.page; });
const station = () => page.locator('.settings-menu button', { has: page.locator('b', { hasText: /^General$/ }) }).first().click();   // Settings, General: the layout is in its window
const pick = async (name) => { await page.keyboard.press('F4'); await tab('Settings'); await station(); await page.getByRole('radio', { name: new RegExp(`^${name}`) }).check(); };

test('Jobs: a home of jobs, one job at a time, and F4 goes back', async () => {
  await pick('Jobs'); await page.keyboard.press('F4'); await page.locator('.jobshome .tile').first().waitFor(); await page.locator('.mode-Look').waitFor();
  await many(page.getByRole('tab'), 0);
  await page.locator('.jobshome .tile', { hasText: 'Hand out' }).click(); await page.locator('.jobsnav .crumb', { hasText: 'Hand out' }).waitFor();
  await scan('DEMO1007'); await banner('SCAN THE STUDENT FIRST');
  await page.keyboard.press('Escape'); await page.keyboard.press('F4'); await page.locator('.jobshome .tile').first().waitFor(); await page.locator('.mode-Look').waitFor();
  await page.reload(); await page.locator('.jobshome .tile').first().waitFor();   // the choice is kept
});

test('Jobs: a job\'s list is tiles, a search cuts it down, and Rows is one click away (kept)', async () => {
  await pick('Jobs'); await page.keyboard.press('F4'); await page.locator('.jobshome .tile', { hasText: 'People' }).click(); await page.locator('.jobsnav .crumb', { hasText: 'People' }).waitFor();
  const tiles = page.locator('.rowtile'); await tiles.first().waitFor(); assert.ok(await tiles.count() > 5); await many(page.locator('main tbody tr'), 0);
  await page.getByLabel('Find in the list').fill('Grace'); await many(tiles, 1);
  await shows(tiles.first(), /Grace Okonkwo[\s\S]*Needs a device[\s\S]*Grade/);
  await tiles.first().click(); await page.locator('.panel h2', { hasText: 'Grace Okonkwo' }).waitFor();   // the same panel as a row
  await page.getByLabel('Find in the list').fill(''); await page.getByLabel('Sort by').selectOption({ label: 'Name' });
  await page.getByRole('button', { name: /sort high to low/ }).click(); await shows(tiles.first(), /^Zara Haddad/);
  await page.getByRole('button', { name: 'Show as rows' }).click(); await page.locator('main tbody tr').first().waitFor(); await many(tiles, 0);
  await page.reload(); await page.locator('.jobshome .tile', { hasText: 'People' }).click(); await page.locator('main tbody tr').first().waitFor();   // kept, for this job
  await page.getByRole('button', { name: 'Show as tiles' }).click(); await tiles.first().waitFor();
});

test('Desk: the scan fills the screen, and Manage has the lists', async () => {
  await pick('Jobs'); await page.keyboard.press('F4'); await page.locator('.jobshome .links').getByText('Settings').click(); await station(); await page.getByRole('radio', { name: /^Desk/ }).check();   // from the Jobs layout too
  await page.keyboard.press('F2'); await page.locator('.deskview').waitFor(); await many(page.locator('main tbody tr'), 0);
  await page.getByRole('button', { name: /^Desk/ }).first().click(); await page.locator('.mode-Auto').waitFor(); await banner('DESK');
  await scan('DEMO1007'); await banner('AVAILABLE DEMO1007'); await page.getByText('Scan a student\'s card to hand out DEMO1007').waitFor();
  await scan('9100009'); await banner('HANDED OUT DEMO1007');
  await scan('DEMO1001'); await banner('ASSET DEMO1001');   // somebody has it: only its details
  await page.keyboard.press('F2'); await page.locator('.mode-HandOut').waitFor(); await page.keyboard.press('Escape'); await page.locator('.mode-Auto').waitFor();
  await page.keyboard.press('F4'); await page.locator('main tbody tr').first().waitFor(); await many(page.locator('.deskview'), 0);
});

test('Lists: back to the list screen everyone knows', async () => {
  await pick('Lists'); await page.keyboard.press('F2'); await page.locator('main tbody tr').first().waitFor(); await many(page.locator('.deskview'), 0);
  assert.deepEqual((await page.locator('nav[aria-label="Scan mode"] button').allInnerTexts()).map((x) => x.replace(/\s+/g, '')), ['ManageF4', 'CheckingoutF2F3']);
});

test('Lists opens on Manage > Devices, and Check in/out is one box', async () => {
  await pick('Lists'); await t.stopHub(); await t.startHub(); await page.reload(); await page.waitForSelector('section.scan'); await page.locator('.app.mode-Look').waitFor(); await page.getByRole('tablist', { name: 'Manage' }).waitFor();
  assert.equal(await page.getByRole('tab', { name: 'Devices', exact: true }).getAttribute('aria-selected'), 'true');
  await page.getByRole('button', { name: /^Check in\/out/ }).click(); await page.locator('.app.mode-Auto').waitFor(); await many(page.getByRole('tablist', { name: 'Manage' }), 0);
  await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT DEMO1007'); await page.keyboard.press('Escape'); await scan('DEMO1001'); await banner('ASSET DEMO1001'); await page.locator('.banner').getByRole('button', { name: 'Check in...', exact: true }).click(); await banner('RETURNING DEMO1001'); await scan('9100001'); await banner('CHECKED IN DEMO1001'); await page.getByRole('dialog').waitFor(); await page.keyboard.press('Escape'); await many(page.getByRole('dialog'), 0);
  await page.keyboard.press('F4'); await page.locator('.app.mode-Look').waitFor();
});
