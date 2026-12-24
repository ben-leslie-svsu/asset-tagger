// Recycling, and bringing in devices that have their labels already, in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(3);
const { banner, scan, type, click, row, tab, shows, many } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.getByRole('dialog');
const chip = (name) => page.locator('.chips button', { hasText: name });
const count = (name) => t.countOf(name);
const list = (name, text) => page.locator('input[type=file]').setInputFiles({ name, mimeType: 'text/csv', buffer: Buffer.from(text) });

test('recycling: scan and paste a pile, tick what is ready, mark it, undo', async () => {
  assert.equal(await page.title(), 'ATS practice');                                                     // made-up records: the window title says so (a live copy says ATS)
  await tab('Recycle'); await click('Start a recycling list...'); await dialog().getByLabel(/^Name/).fill('Summer pile'); await dialog().getByRole('button', { name: 'Start' }).click(); await banner('RECYCLING: Summer pile');
  await scan('DEMO1007'); await banner('ON THE LIST DEMO1007'); await scan('DEMO1001'); await banner('ON THE LIST DEMO1001'); await shows(row('DEMO1001'), /With Avery Brooks/);
  await click('Paste a list...'); const box = dialog().locator('textarea'); assert.ok(await box.evaluate((e) => e === document.activeElement));
  await scan('DEMO1008'); await scan('DEMO1009'); assert.equal(await box.inputValue(), 'DEMO1008\nDEMO1009\n');                 // scanned in, one to a line: nothing is sent yet
  await dialog().getByRole('button', { name: 'Add these' }).click(); await banner('2 ON THE LIST'); await t.counted('All', '4');
  const ready = Number(await count('Ready')); assert.ok(ready >= 2);

  await click('Tick all that are ready'); assert.equal(await page.getByLabel('Tick DEMO1001').isChecked(), false); assert.equal(await page.getByLabel('Tick DEMO1007').isChecked(), true);
  await page.getByLabel('Tick DEMO1001').check(); await many(page.locator('.panel'), 0);                         // a tick doesn't open the device
  await click(`Recycle ${ready + 1}...`); await dialog().getByText(/DEMO1001 is with Avery Brooks/).waitFor(); assert.ok(await dialog().getByRole('button', { name: 'Mark them' }).isDisabled());
  await dialog().getByRole('button', { name: 'Too old to repair' }).click(); await dialog().getByRole('button', { name: 'Mark them' }).click(); await banner(`${ready} DECOMMISSIONED`);
  await shows(row('DEMO1007'), /Decommissioned[\s\S]*Too old to repair/); await t.counted('Recycled', String(ready)); assert.ok(await page.getByLabel('Tick DEMO1007').isDisabled());
  await page.keyboard.press('Control+z'); await banner('UNDONE'); await t.counted('Recycled', '0'); await t.counted('Ready', String(ready));

  await page.getByLabel('Tick DEMO1008').check(); await page.getByRole('button', { name: 'Take 1 off the list' }).click(); await banner('OFF THE LIST'); await row('DEMO1008').waitFor({ state: 'detached' });
  await click('All recycling lists'); await row('Summer pile').click(); await banner('Summer pile'); await t.counted('All', '3');
});

test('an older list of devices: look, import, and take it back', async () => {
  await tab('Records'); await click('Existing devices');
  await list('old sheet.csv', 'Tag No,Serial Number,Student,Notes\nOLD-1,OLDSER001,Avery Brooks,\nOLD-2,OLDSER002,,\nOLD-3,,,\nDEMO1001,OLDSER004,,\nOLD-5,OLDSER005,Nobody Known,\n');
  await page.getByText('4 devices from 5 rows: 3 tagged, 0 handed out, 1 waiting for a scan. 1 left out.').waitFor(); assert.equal(await page.getByLabel(/^Asset ID/).inputValue(), 'Tag No');
  await page.getByText(/Row 5: asset ID DEMO1001 is already on serial/).waitFor(); await page.getByText(/Row 2: OLD-1: Avery Brooks .* already has DEMO1001/).waitFor(); await page.getByText(/'Nobody Known' is not on the student or staff list/).waitFor();
  await page.getByLabel(/^They are all/).selectOption('iPad'); await page.getByLabel(/^They are all/).selectOption('Chromebook'); await page.getByLabel(/^Who has it/).selectOption(''); await page.getByText(/1 left out/).waitFor(); await page.getByText(/Nobody Known/).waitFor({ state: 'detached' });
  await page.getByLabel(/^Who has it/).selectOption('Student'); await page.getByText(/Nobody Known/).waitFor(); await click('Import this list'); await banner('EXISTING DEVICES IMPORTED');
  await tab('Devices'); await t.filter('All devices'); await page.getByPlaceholder(/Find/).first().fill('OLD-'); await shows(row('OLD-1'), /Check import/); await shows(row('OLD-2'), /Available/);
  await tab('Records'); await click('Existing devices'); await click('Undo the last import...'); await dialog().or(page.getByRole('alertdialog')).getByText(/old sheet.csv/).waitFor(); await click('Yes, undo it'); await banner('IMPORT UNDONE');
  await tab('Devices'); await page.getByPlaceholder(/Find/).first().fill('OLD-'); await many(row('OLD-1'), 0);
});

test('one device by hand, and several with only the scanner', async () => {
  await tab('Records'); await click('Existing devices'); await click('Add one device...'); await dialog().waitFor();
  await scan('OLD-77'); await scan('OLDSER077'); assert.equal(await page.evaluate(() => document.activeElement.name), 'who');       // on to who has it, and not sent yet
  await type('Nobody Known'); await dialog().getByText(/not on the student or staff list/).waitFor(); assert.equal(await dialog().locator('[name=asset]').inputValue(), 'OLD-77');
  await dialog().locator('[name=who]').fill(''); await dialog().getByRole('button', { name: 'Add', exact: true }).click(); await banner('ADDED OLD-77');

  await click('Add several by scanning...'); await dialog().waitFor(); await scan('31'); await scan('OLDSER078'); await dialog().getByText(/31 is added: 1 so far/).waitFor();
  await scan('OLD-79'); await scan('OLDSER079'); await dialog().getByText(/OLD-79 is added: 2 so far/).waitFor(); await scan('OLD-79'); await scan('OLDSER080'); await dialog().getByText(/already on serial/).waitFor();
  await click('Done'); await tab('Devices'); await t.filter('All devices'); await page.getByPlaceholder(/Find/).first().fill('OLDSER'); for (const n of ['OLDSER077', 'OLDSER078', 'OLDSER079']) await row(n).waitFor(); await many(page.locator('tbody tr'), 3);
});

test('a lost scan stops the scanning, so no label is saved with the wrong serial', async () => {
  await tab('Records'); await click('Existing devices'); const slow = (path) => page.route(path, async (r) => { await new Promise((ok) => setTimeout(ok, 150)); await r.continue(); });
  const stopped = async () => { await dialog().getByText(/A scan was missed/).waitFor(); await scan('OLDSER099'); assert.ok(await dialog().getByRole('button', { name: 'Start again' }).isVisible()); assert.deepEqual(await dialog().locator('input').evaluateAll((all) => all.map((e) => e.value)), ['', '']); };
  // The form opens in the middle of a scan.
  await slow('**/api/do'); await click('Add several by scanning...'); await page.keyboard.type('OLD-12345678901234567890123456789012345678', { delay: 12 }); await page.keyboard.press('Enter'); await stopped();
  await click('Start again'); await scan('OLD-81'); await scan('OLDSER081'); await dialog().getByText(/OLD-81 is added: 1 so far/).waitFor();
  // The next label is scanned before the one before it is saved.
  await slow('**/api/fill'); await scan('OLD-82'); await page.keyboard.type('OLDSER082'); await page.keyboard.press('Enter'); await page.keyboard.type('OLD-83'); await page.keyboard.press('Enter');
  await dialog().getByText(/OLD-82 is added: 2 so far/).waitFor(); await stopped(); await click('Start again'); await scan('OLD-83'); await scan('OLDSER083'); await dialog().getByText(/OLD-83 is added: 3 so far/).waitFor();
  // The scan before the form is open at all goes nowhere either.
  await click('Done'); await dialog().waitFor({ state: 'detached' }); assert.equal(await page.locator('#scan').inputValue(), ''); await click('Add several by scanning...'); await scan('OLD-84'); await stopped(); await click('Done'); await dialog().waitFor({ state: 'detached' });
  await tab('Devices'); await t.filter('All devices'); await page.getByPlaceholder(/Find/).first().fill('OLDSER08'); await row('OLDSER083').waitFor(); for (const n of [1, 2, 3]) await shows(row(`OLD-8${n}`), new RegExp(`OLDSER08${n}`)); await many(page.locator('tbody tr'), 3);
});

test('a scan into the Batch / PO box is a scan, and typing there still works', async () => {
  await click('Options'); const po = page.locator('.work-options').getByLabel('Batch / PO');   // the switches for a stretch of work, also in Settings
  assert.equal(await page.locator('.work-options').getByLabel(/^Serial must contain/).count(), 0);   // only while tagging
  await po.click(); await scan('DEMO1001');
  await page.waitForFunction(() => document.activeElement?.id === 'scan'); await many(po, 0);   // the scan closed Options
  await click('Options'); assert.equal(await po.inputValue(), '');
  await po.click(); await po.pressSequentially('PO-7', { delay: 150 }); await page.keyboard.press('Enter');
  await page.waitForFunction(() => document.activeElement?.id === 'scan'); assert.equal(await po.inputValue(), 'PO-7');
  await page.locator('.chip-on', { hasText: 'Batch / PO: PO-7' }).click(); await many(page.locator('.chip-on'), 0);   // its chip shows it, and clears it
  await tab('New asset setup'); await page.locator('.app.mode-Tag').waitFor(); await click('Options'); await page.locator('.work-options').getByLabel(/^Serial must contain/).waitFor();
});

test('the device list filters through one Filter button, not a row of chips', async () => {
  for (const key of ['F2', 'F3']) {
    await page.keyboard.press(key); await banner(key === 'F2' ? 'HAND OUT' : 'CHECK IN'); await many(page.locator('.tools .chips'), 0);
    const button = page.locator('.scan .filter-button'); await shows(button, /Filter:\s*All devices/);   // beside the scan box
    await button.click(); await page.getByRole('menu', { name: 'Filter' }).waitFor();
    await page.keyboard.press('ArrowDown'); await page.keyboard.press('Escape'); await many(page.getByRole('menu'), 0);   // Esc closes only the menu
    await t.filter('Assigned'); await shows(button, /Filter:\s*Assigned/); assert.equal(await page.locator('tbody tr').count(), await t.filtered());
    if (key === 'F2') await page.screenshot({ path: require('node:path').join(__dirname, '../../../../ats-next-local/filter.png'), clip: { x: 0, y: 0, width: 1280, height: 420 } });
    await t.filter('All devices');
  }
  await page.locator('.filter-button').click(); await page.screenshot({ path: require('node:path').join(__dirname, '../../../../ats-next-local/filter-open.png'), clip: { x: 0, y: 0, width: 1280, height: 620 } }); await page.keyboard.press('Escape');
});

test('Check out and Check in find in the list with the scan box', async () => {
  const rows = page.locator('tbody tr'), count = page.locator('.foot span').first(), listed = (n) => shows(count, `${n.toLocaleString('en')} listed`), box = page.locator('#scan'), empty = () => page.waitForFunction(() => document.getElementById('scan').value === ''); let all;
  for (const key of ['F3', 'F2']) {
    await page.keyboard.press(key); await banner(key === 'F2' ? 'HAND OUT' : 'CHECK IN'); await many(page.getByRole('searchbox'), 0);   // no second box
    await rows.first().waitFor(); all = Number((await count.innerText()).replace(/\D/g, ''));   // drawn rows depend on the height: count what's listed
    await page.keyboard.type('DEMO100', { delay: 70 }); await shows(rows.first(), /DEMO100/); const n = Number((await count.innerText()).replace(/\D/g, '')); assert.ok(n > 1 && n < all);
    await page.keyboard.press('Enter'); await page.locator('label[for=scan]', { hasText: /devices fit 'DEMO100'/ }).waitFor();   // stays a filter
    assert.equal(await box.inputValue(), 'DEMO100');
    await page.keyboard.press('Escape'); await empty(); await listed(all);
    await scan('DEMO1001'); await listed(all);   // a scan never filters the list
    await page.keyboard.press('Escape');
  }
  await page.keyboard.type('1007', { delay: 70 }); await listed(1);
  await page.keyboard.press('Enter'); await banner('SCAN THE STUDENT FIRST');   // one device fits: Enter scans it
  await empty(); await listed(all);
  await page.keyboard.type('zzzz', { delay: 70 }); await page.getByText('Nothing matches "zzzz"').waitFor();
  await click('Clear the search'); await empty(); await listed(all);
  await page.screenshot({ path: require('node:path').join(__dirname, '../../../../ats-next-local/one-box.png'), clip: { x: 0, y: 0, width: 1280, height: 420 } });
  await tab('Devices'); await page.getByRole('searchbox').waitFor();   // Manage keeps its own Find box
});
