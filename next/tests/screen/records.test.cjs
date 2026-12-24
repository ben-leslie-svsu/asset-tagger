// Carts, reports, lists and backups, in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const t = require('./desk.cjs')(1);
const { banner, scan, type, click, row, tab, shows, many } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.getByRole('dialog');
const saved = async (act) => { const [d] = await Promise.all([page.waitForEvent('download'), act()]); return { name: d.suggestedFilename(), text: await fs.readFile(await d.path(), 'utf8') }; };
const list = async (name, text) => { await page.locator('input[type=file]').setInputFiles({ name, mimeType: 'text/csv', buffer: Buffer.from(text) }); };

test('a new cart: add it, fill it, count it, print its labels', async () => {
  await tab('Carts'); await click('Add a cart'); await dialog().waitFor();
  await dialog().getByLabel(/^Cart ID/).fill('T1'); await dialog().getByLabel(/^Name/).fill('Test cart');
  if (await dialog().getByRole('radio').count()) await dialog().getByRole('radio').first().check();
  await dialog().getByLabel(/^Slots/).fill('4'); await dialog().getByRole('button', { name: 'Save' }).or(dialog().locator('button.main')).first().click(); await banner('CART T1');
  await scan('DEMO1007'); await banner('SLOT 1: DEMO1007');
  await page.locator('.slot.empty', { hasText: '3' }).click(); await page.getByText('Scan the device for slot 3', { exact: true }).waitFor();
  await scan('DEMO1008'); await banner('SLOT 3: DEMO1008');
  await page.locator('.slotgrid .slot', { hasText: 'DEMO1007' }).click({ button: 'right' });   // a slot has the right-click menu too
  await page.getByRole('menu', { name: /^DEMO1007/ }).getByRole('menuitem', { name: 'Copy serial', exact: true }).waitFor(); await page.keyboard.press('Escape');
  await page.locator('.slotgrid').getByText('DEMO1008').waitFor(); await shows(page.locator('.slotgrid'), /1\s+DEMO1007[\s\S]*3\s+DEMO1008/);

  await click('Count'); await banner('COUNTING T1'); await scan('DEMO1007'); await banner('SLOT 1: DEMO1007'); await many(page.locator('.slot.seen'), 1); await many(page.locator('.slot.unseen'), 1);
  await scan('DEMO1001'); await page.locator('.strays').getByText('DEMO1001').waitFor();
  await click('Finish count'); await banner('CART T1: 1 MISSING');

  await click('Print labels'); await page.locator('.sheet .bars').waitFor();
  assert.ok(await page.locator('.sheet .bars').evaluate((i) => i.naturalWidth > 100)); await many(page.locator('.labels .slots > div'), 4);
  await scan('DEMO1009'); await many(page.locator('.sheet'), 1); await page.locator('.sheet .bar').getByText('A scan was ignored').waitFor();   // a scan here does nothing, and says so
  await click('Close'); await banner('CART T1: 1 MISSING'); await click('All carts'); await shows(row('T1'), /2 of 4[\s\S]*1 missing/);
});

test('daily activity shows what was just done, saves and prints', async () => {
  await tab('Reports'); await page.getByRole('button', { name: 'Daily activity' }).click(); await page.getByText('Nothing to list.').waitFor();
  await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT DEMO1007');
  await tab('Reports'); await page.getByRole('button', { name: 'Daily activity' }).click(); await row('DEMO1007').waitFor();
  const f = await saved(() => click('Save as CSV')); assert.match(f.name, /^Daily activity \d{4}-\d\d-\d\d\.csv$/);
  const [head, line] = f.text.split('\r\n'); assert.match(head, /^\uFEFF?"Time","What","Asset ID"/); assert.match(line, /^"\d{4}-\d\d-\d\d \d+:\d\d [AP]M","Handed out","DEMO1007"/);
  await click('Print'); await page.locator('.sheet td', { hasText: 'DEMO1007' }).waitFor(); await page.emulateMedia({ media: 'print' });
  assert.equal(await page.locator('.app').isVisible(), false); assert.equal(await page.locator('.sheet .bar').isVisible(), false); assert.equal(await page.locator('.sheet table').isVisible(), true);
  await page.emulateMedia({ media: 'screen' }); await page.keyboard.press('Escape'); await page.locator('.sheet').waitFor({ state: 'detached' });
  await row('DEMO1007').click(); await page.locator('.panel h2', { hasText: 'DEMO1007' }).waitFor();
});

test('every report opens', async () => {
  await tab('Reports');
  const names = await page.locator('.reports nav button').allInnerTexts(); assert.ok(names.length > 10);
  for (const n of names) { await page.getByRole('button', { name: n, exact: true }).click(); await page.locator('.report h2', { hasText: n }).waitFor(); await page.locator('.report .foot').waitFor(); }
});

test('what is listed can be saved, all of it and only it', async () => {
  await t.filter('Assigned'); const n = await t.filtered();
  const f = await saved(() => click('Save as CSV')); const lines = f.text.trim().split('\r\n'); assert.equal(lines.length, n + 1); assert.ok(lines.slice(1).every((l) => l.includes('"Assigned"')));
});

test('a new student list: look, change a column, bring it in, and go back', async () => {
  await tab('Records'); const rows = Array.from({ length: 5 }, (_, i) => `980000${i},Lark,Student${i},6`).join('\n');
  await list('sis.csv', `Student Number,Last,First,Grade\n${rows}\n`); await page.getByText(/^5 students: 5 new/).waitFor();
  await page.getByText(/NOT in this file/).first().waitFor();                                         // devices still with students who left
  await page.getByLabel(/^Student ID/).selectOption(''); await page.getByText('Pick the column with the Student ID.').waitFor(); await page.getByLabel(/^Student ID/).selectOption('Student Number');
  await click('Import this list'); await banner('STUDENT LIST IMPORTED');
  await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); await scan('9800001'); await banner('STUDENT: '); await page.keyboard.press('Escape');

  await tab('Records'); await page.locator('.records li').last().getByRole('button').click(); await dialog().waitFor(); await scan('yes'); await dialog().getByText('A scan was ignored').waitFor();
  await dialog().getByRole('button', { name: 'Yes, put them back' }).click(); await banner('RECORDS PUT BACK'); await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); await scan('9100009'); await banner('STUDENT:');
});

test('a file that is not a list says so', async () => {
  await tab('Records'); await list('x.csv', 'only one line'); await page.getByRole('alert').getByText('at least one row').waitFor(); await many(page.getByRole('button', { name: 'Import this list' }), 0);
});

test('more asset IDs, and one staff member', async () => {
  await tab('Records'); await click('Make asset IDs'); await page.getByLabel('Starts with').fill('ZZ-'); await page.getByLabel('How many').fill('3'); await page.getByText(/ZZ-00001 to ZZ-00003: 3 new/).waitFor();
  await click('Add these asset IDs'); await banner('ASSET IDS ADDED'); await tab('Devices'); await t.filter('Asset IDs left'); await row('ZZ-00002').waitFor();
  await tab('People'); await click('Add staff'); await dialog().getByLabel('Email').fill('kai@example.org'); await dialog().getByLabel('Name').fill('Kai Poe'); await dialog().locator('button.main').click(); await banner('STAFF MEMBER ADDED');
  await page.getByLabel('Find in the list').fill('Kai Poe'); await row('Kai Poe').waitFor();
});

test("students' IDs print as barcodes", async () => {
  await tab('People'); await click('Print ID barcodes'); await page.locator('.cards .bars').first().waitFor(); assert.ok(await page.locator('.room').count() >= 1);
});

test('name labels: any name and ID, only on paper', async () => {
  await tab('People'); await click('Print name labels...'); const sheet = page.locator('.sheet'), print = sheet.getByRole('button', { name: 'Print', exact: true }); await sheet.waitFor(); await sheet.locator('button:disabled', { hasText: /^Print$/ }).waitFor();
  const sent = []; page.on('request', (r) => { if (r.method() === 'POST') sent.push(r.url().split('/api/')[1]); });
  await type('Sammy Example'); await scan('NOT-ON-THE-LIST-9'); await sheet.locator('.cards b', { hasText: 'Sammy Example' }).waitFor(); await many(sheet.locator('.cards .bars'), 1); assert.equal(await sheet.locator('[name=name]').inputValue(), '');
  await scan('9100001'); assert.equal(await sheet.locator('[name=id]').inputValue(), '9100001'); await sheet.locator('[name=name]').fill('Alex Example'); await sheet.locator('[name=copies]').fill('3'); await click('Add label'); await page.waitForFunction(() => document.querySelectorAll('.sheet .cards > div').length === 4);
  // The list of them is above the labels, not over them.
  assert.ok(await sheet.evaluate((e) => e.querySelector('.make ul').getBoundingClientRect().bottom <= e.querySelector('.cards').getBoundingClientRect().top));
  // Every barcode is inside its label, however long the ID.
  assert.ok(await sheet.locator('.cards .bars').evaluateAll((all) => all.every((b) => { const a = b.getBoundingClientRect(), c = b.parentElement.getBoundingClientRect(); return a.width > 0 && a.left >= c.left && a.right <= c.right; })));
  await page.emulateMedia({ media: 'print' }); assert.equal(await sheet.locator('form').isVisible(), false); assert.ok(await sheet.locator('.cards').isVisible()); await page.emulateMedia({ media: 'screen' });
  await sheet.getByRole('button', { name: 'Remove Alex Example' }).click(); await many(sheet.locator('.cards > div'), 1); assert.ok(await print.isEnabled());
  await page.keyboard.press('Escape'); await sheet.waitFor({ state: 'detached' }); assert.deepEqual([...new Set(sent)], ['name-label']);          // nothing recorded
  await click('Print name labels...'); await sheet.waitFor(); await many(sheet.locator('.cards > div'), 0);
});

test('a name label straight to the Brother: nothing kept', async () => {
  await tab('People'); await click('Print name labels...'); const sheet = page.locator('.sheet'); await sheet.waitFor();
  await click('Print on the Brother'); await sheet.getByText('Type the name and the ID first.').waitFor();
  await sheet.locator('[name=name]').fill('Sammy Example'); await sheet.locator('[name=id]').fill('9100002'); await sheet.locator('[name=copies]').fill('2');
  await click('Print on the Brother'); await sheet.getByText('2 labels for Sammy Example went to the Brother.').waitFor();
  assert.equal(await sheet.locator('[name=name]').inputValue(), ''); await many(sheet.locator('.cards > div'), 0);
  await page.keyboard.press('Escape');
});

test('the Jamf list: check an iPad Jamf has and add it to ATS', async () => {
  await tab('Records'); const s = page.getByRole('region', { name: 'iPads and Macs in Jamf' });
  await s.getByRole('cell', { name: 'DMX29001A', exact: true }).waitFor();
  assert.equal(await s.getByRole('button', { name: 'Add checked to ATS' }).isDisabled(), true);   // nothing checked yet
  await s.getByLabel('Check DMX29001A').check(); await s.getByLabel('Check DMX29002B').check();
  assert.equal(await s.getByRole('button', { name: 'Edit checked...' }).isDisabled(), true);   // not in ATS, and no Jamf sign-in here
  await s.getByRole('button', { name: 'Add checked to ATS' }).click();
  const ask = s.getByRole('group', { name: 'Add checked to ATS' }); await ask.getByText(/1 of the 2 checked fits/).waitFor();
  await ask.getByRole('button', { name: 'Add checked to ATS' }).click();
  await s.getByRole('status').getByText(/^Added 1 to ATS/).waitFor();
  await s.getByRole('cell', { name: 'DMX29001A', exact: true }).waitFor({ state: 'detached' });   // in ATS now: no longer needs a look
  await s.getByRole('cell', { name: 'DMX29002B', exact: true }).waitFor(); await s.getByText('0 checked').waitFor();
});

test('right-click on a row: the panel\'s actions, copying, Esc, and the menu key', async () => {
  await tab('Devices'); await row('DEMO1001').click({ button: 'right' });
  const menu = page.getByRole('menu', { name: /^DEMO1001/ }); await menu.waitFor();
  for (const item of ['Open', 'Copy asset ID', 'Copy serial', 'Mark missing']) await menu.getByRole('menuitem', { name: item, exact: true }).waitFor();
  assert.equal(await menu.getByRole('menuitem').first().evaluate((b) => b === document.activeElement), true);   // keys work at once
  await page.locator('.scan.resting').waitFor();   // the scan bar rests, as for a window
  await page.keyboard.press('Escape'); await menu.waitFor({ state: 'detached' });
  await row('DEMO1001').click({ button: 'right' }); await menu.waitFor(); await scan('DEMO1002'); await menu.waitFor({ state: 'detached' });   // a scan closes it and goes to the scan box
  await page.locator('.panel').getByText('DEMO1002').first().waitFor(); await page.keyboard.press('Escape');
  await row('DEMO1001').click({ button: 'right' }); await menu.getByRole('menuitem', { name: 'Open', exact: true }).click();
  await page.locator('.panel').getByText('DEMO1001').first().waitFor();
  await page.keyboard.press('Escape');
  await row('DEMO1001').focus(); await page.keyboard.press('Shift+F10'); await menu.waitFor();
  await menu.getByRole('menuitem', { name: 'Mark missing', exact: true }).click(); await banner('DEMO1001'); await menu.waitFor({ state: 'detached' });
  await tab('People'); await page.locator('tbody tr').first().click({ button: 'right' });
  await page.getByRole('menu').getByRole('menuitem', { name: 'Open', exact: true }).waitFor(); await page.keyboard.press('Escape');
});

test('an ad hoc report: start from the Jamf copy, filter, save, delete', async () => {
  await tab('Reports'); await click('New ad hoc report'); const r = page.locator('.adhoc');
  await r.getByLabel('Start from').selectOption('jamf'); await r.getByLabel('Add a column').selectOption({ label: 'Jamf serial' });
  await r.getByText(/Jamf copy: read/).waitFor();
  await click('Add a filter'); await r.getByLabel('Filter 1 column').selectOption({ label: 'In ATS' }); await r.getByLabel('Filter 1 test').selectOption('is'); await r.getByLabel('Filter 1 value').fill('No');
  await r.getByRole('cell', { name: 'DMX29002B', exact: true }).waitFor();
  await r.getByRole('textbox', { name: 'Name' }).fill('Jamf, not in ATS'); await r.getByRole('button', { name: 'Save as a report' }).click();
  await page.locator('.reports nav').getByRole('button', { name: 'Jamf, not in ATS' }).waitFor();
  await page.locator('.adhoc h2', { hasText: 'Jamf, not in ATS' }).waitFor(); await r.getByRole('cell', { name: 'DMX29002B', exact: true }).waitFor();
  page.once('dialog', (d) => d.accept()); await r.getByRole('button', { name: 'Delete saved report' }).click();
  await page.locator('.reports nav').getByRole('button', { name: 'Jamf, not in ATS' }).waitFor({ state: 'detached' });
});
