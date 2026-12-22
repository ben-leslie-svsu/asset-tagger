// Carts, reports, lists and backups, in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const t = require('./desk.cjs')(1);
const { banner, scan, type, click, row, tab } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.getByRole('dialog');
const saved = async (act) => { const [d] = await Promise.all([page.waitForEvent('download'), act()]); return { name: d.suggestedFilename(), text: await fs.readFile(await d.path(), 'utf8') }; };
const list = async (name, text) => { await page.locator('input[type=file]').setInputFiles({ name, mimeType: 'text/csv', buffer: Buffer.from(text) }); };

test('a new cart: add it, fill it, count it, print its labels', async () => {
  await click('Carts'); await click('Add a cart'); await dialog().waitFor();
  await dialog().getByLabel(/^Cart ID/).fill('T1'); await dialog().getByLabel(/^Name/).fill('Test cart');
  if (await dialog().getByRole('radio').count()) await dialog().getByRole('radio').first().check();
  await dialog().getByLabel(/^Slots/).fill('4'); await dialog().getByRole('button', { name: 'Save' }).or(dialog().locator('button.main')).first().click(); await banner('CART T1');
  await scan('DEMO1007'); await banner('SLOT 1: DEMO1007');
  await page.locator('.slot.empty', { hasText: '3' }).click(); await page.getByText('Scan the device for slot 3', { exact: true }).waitFor();
  await scan('DEMO1008'); await banner('SLOT 3: DEMO1008');
  await page.locator('.slotgrid').getByText('DEMO1008').waitFor(); assert.match(await page.locator('.slotgrid').innerText(), /1\s+DEMO1007[\s\S]*3\s+DEMO1008/);

  await click('Count'); await banner('COUNTING T1'); await scan('DEMO1007'); await banner('SLOT 1: DEMO1007'); assert.equal(await page.locator('.slot.seen').count(), 1); assert.equal(await page.locator('.slot.unseen').count(), 1);
  await scan('DEMO1001'); await page.locator('.strays').getByText('DEMO1001').waitFor();
  await click('Finish count'); await banner('CART T1: 1 MISSING');

  await click('Print labels'); await page.locator('.sheet .bars').waitFor();
  assert.ok(await page.locator('.sheet .bars').evaluate((i) => i.naturalWidth > 100)); assert.equal(await page.locator('.labels .slots > div').count(), 4);
  await scan('DEMO1009'); assert.equal(await page.locator('.sheet').count(), 1);                      // a scan here does nothing
  await click('Close'); await banner('CART T1: 1 MISSING'); await click('All carts'); assert.match(await row('T1').innerText(), /2 of 4[\s\S]*1 missing/);
});

test('daily activity shows what was just done, saves and prints', async () => {
  await tab('Reports'); await page.getByRole('button', { name: 'Daily activity' }).click(); await page.getByText('Nothing to list.').waitFor();
  await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT DEMO1007'); await row('DEMO1007').waitFor();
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
  await page.getByRole('button', { name: /^Assigned/ }).click(); const n = Number(await page.locator('.chips button[aria-pressed=true] b').innerText());
  const f = await saved(() => click('Save as CSV')); const lines = f.text.trim().split('\r\n'); assert.equal(lines.length, n + 1); assert.ok(lines.slice(1).every((l) => l.includes('"Assigned"')));
});

test('a new student list: look, change a column, bring it in, and go back', async () => {
  await tab('Records'); const rows = Array.from({ length: 5 }, (_, i) => `980000${i},Lark,Student${i},6`).join('\n');
  await list('sis.csv', `Student Number,Last,First,Grade\n${rows}\n`); await page.getByText(/^5 students: 5 new/).waitFor();
  await page.getByText(/NOT in this file/).first().waitFor();                                         // devices still with students who left
  await page.getByLabel(/^Student ID/).selectOption(''); await page.getByText('Pick the column with the Student ID.').waitFor(); await page.getByLabel(/^Student ID/).selectOption('Student Number');
  await click('Import this list'); await banner('STUDENT LIST IMPORTED');
  await scan('9800001'); await banner('STUDENT: '); await page.keyboard.press('Escape');

  await page.locator('.records li').last().getByRole('button').click(); await dialog().waitFor(); await scan('yes'); await dialog().getByText('A scan was ignored').waitFor();
  await dialog().getByRole('button', { name: 'Yes, put them back' }).click(); await banner('RECORDS PUT BACK'); await scan('9100009'); await banner('STUDENT:');
});

test('a file that is not a list says so', async () => {
  await tab('Records'); await list('x.csv', 'only one line'); await page.getByRole('alert').getByText('at least one row').waitFor(); assert.equal(await page.getByRole('button', { name: 'Import this list' }).count(), 0);
});

test('more asset IDs, and one staff member', async () => {
  await tab('Records'); await click('Make asset IDs'); await page.getByLabel('Starts with').fill('ZZ-'); await page.getByLabel('How many').fill('3'); await page.getByText(/ZZ-00001 to ZZ-00003: 3 new/).waitFor();
  await click('Add these asset IDs'); await banner('ASSET IDS ADDED'); await tab('Devices'); await page.getByRole('button', { name: /^Asset IDs left/ }).click(); await row('ZZ-00002').waitFor();
  await tab('People'); await click('Add staff'); await dialog().getByLabel('Email').fill('kai@example.org'); await dialog().getByLabel('Name').fill('Kai Poe'); await dialog().locator('button.main').click(); await banner('STAFF MEMBER ADDED');
  await page.getByLabel('Find in the list').fill('Kai Poe'); await row('Kai Poe').waitFor();
});

test("students' IDs print as barcodes", async () => {
  await tab('People'); await click('Print ID barcodes'); await page.locator('.cards .bars').first().waitFor(); assert.ok(await page.locator('.room').count() >= 1);
});
