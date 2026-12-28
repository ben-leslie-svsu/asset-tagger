// The front office's desk, in a real browser on the made-up records: loaners DEMO1023 to 1025 (1025 is late, with Malik Thompson), DEMO1003 in repair, DEMO1011 repaired and kept for Isla Fernandez, DEMO1007 marked missing.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(6, true, ['--office']);
const { banner, scan, click, row, tab, shows, many } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.locator('[role=dialog]:not(.list-window)');   // a question, not a Settings window
const tabs = () => page.getByRole('tab').allInnerTexts();

test('it opens with the late loaners, and shows only what the front office does', async () => {
  await banner('1 OVERDUE LOANER'); await many(dialog(), 0); await page.getByRole('heading', { name: 'Front office North High' }).waitFor();
  assert.deepEqual((await tabs()).map((x) => x.replace(/\d.*/s, '').trim()), ['Loaners', 'Repairs', 'Missing', 'Settings']);
  await many(page.locator('nav[aria-label="Scan mode"]'), 0); await many(page.locator('header select'), 0); await many(page.getByLabel('Batch / PO'), 0); await many(page.getByLabel('All schools'), 0); await many(page.locator('tbody tr'), 3);
  await page.locator('.overdue-note').getByText('1 loaner is overdue.').waitFor(); await many(page.locator('tr.late'), 1); await many(page.locator('tr.late .overdue'), 1);
  await page.keyboard.press('F2'); await banner('1 OVERDUE LOANER'); await page.reload(); await banner('1 OVERDUE LOANER');
});

test('lending: card, loaner, device; taking back; and undo', async () => {
  await scan('9100001'); await banner('STUDENT: Avery Brooks'); await page.getByText('Now scan a loaner for Avery Brooks').waitFor(); await scan('DEMO1023'); await banner('LOANER DEMO1023 FOR Avery Brooks'); await page.getByText('Is Avery Brooks handing in a device for repair?', { exact: false }).waitFor(); await shows(page.locator('.hold small'), 'loaner DEMO1023');
  await scan('DEMO1002'); await banner('NOT THEIR DEVICE'); await scan('DEMO1001'); await dialog().getByRole('heading', { name: 'What is wrong with it?' }).waitFor(); await dialog().getByLabel('What is wrong').fill('Cracked screen'); await dialog().getByRole('button', { name: 'Lend DEMO1023' }).click();
  await banner('LOANED DEMO1023'); await shows(row('DEMO1023'), /On loan[^]*Avery Brooks[^]*No due date/); await tab('Repairs'); await shows(row('DEMO1001'), /In repair[^]*Avery Brooks[^]*Cracked screen[^]*DEMO1023/); await many(page.getByRole('columnheader', { name: 'Ticket' }), 0);
  await scan('DEMO1023'); await banner('LOANER BACK DEMO1023'); await page.keyboard.press('Control+z'); await banner('UNDONE'); await page.keyboard.press('Control+z'); await banner('UNDONE'); await many(row('DEMO1001'), 0); await tab('Loaners'); await shows(row('DEMO1023'), /\bIn\b/);
});

test('Hand out device, no device handed in; and what IT marked missing is only shown', async () => {
  await click('Hand out device'); await banner('HAND OUT A LOANER');
  await page.keyboard.type('priy', { delay: 70 }); await page.getByRole('option', { name: /Priya/ }).click(); await banner('STUDENT: Priya Natarajan'); await scan('DEMO1023'); await banner('LOANED DEMO1023');
  await scan('9100002'); await scan('DEMO1024'); await banner('LOANER DEMO1024 FOR Mateo Alvarez'); await click('No, just the loaner'); await banner('LOANED DEMO1024');
  await tab('Missing'); await row('DEMO1007').waitFor(); await many(page.locator('tbody tr'), 1); await scan('DEMO1007'); await banner('MARKED MISSING DEMO1007'); await many(page.locator('tbody tr'), 1); await click('Send for repair'); await dialog().getByRole('button', { name: 'Send for repair' }).click(); await banner('IN REPAIR DEMO1007'); await page.getByText('Nothing is marked missing.').waitFor();
});

test('a repaired device is for IT, only a loaner is lent, and the panel', async () => {
  await tab('Repairs'); await shows(row('DEMO1011'), /Ready/); await scan('DEMO1011'); await banner('READY FOR PICKUP DEMO1011'); await shows(row('DEMO1011'), /Ready/);
  await scan('9100005'); await scan('DEMO1018'); await banner('DEMO1018 IS NOT A LOANER'); await many(page.getByText('Lend once...'), 0); await page.keyboard.press('Escape');
  await tab('Loaners'); await many(row('DEMO1018'), 0); await row('DEMO1024').click(); const panel = page.locator('.panel'); await panel.getByRole('button', { name: 'Lend...' }).click(); await banner('LOANER DEMO1024'); assert.deepEqual(await panel.locator('.buttons button').allInnerTexts(), ['Lend...', 'Send for repair...']); await page.keyboard.press('Escape'); await banner('FRONT OFFICE');
});

test('nothing about labels', async () => {
  // Made at the tech desk, and still without a label.
  await tab('Settings'); await click('Change it back...'); await dialog().getByRole('button', { name: 'Change it back', exact: true }).click(); await banner('TECH DESK');
  await tab('New asset setup'); await scan('DMX24999A'); await banner('DEMO1026');
  await page.keyboard.press('F2'); await banner('HAND OUT'); await tab('Devices'); await row('DMX24999A').getByRole('button').click(); const panel = page.locator('.panel'); await panel.getByText('No label printed yet').waitFor();
  await t.part('Office and sharing'); await click('Make this the front office desk...'); await click('Make it the front office'); await banner('FRONT OFFICE'); assert.match(await page.title(), /^Front office/); await page.locator('header h1.desk').waitFor(); await many(panel, 0); await many(page.getByText(/label/i), 0);   // going to another page closes the device
});

test('changing it back with the PIN, and to the front office again', async () => {
  await tab('Settings'); await many(page.locator('.foot'), 0); await click('Back up now'); await banner('BACKED UP'); await click('Change it back...'); await dialog().getByRole('button', { name: 'Change it back', exact: true }).click(); await banner('TECH DESK');
  await many(page.getByRole('tab'), 0); await many(page.locator('nav[aria-label="Scan mode"] button'), 2); await t.part('Office and sharing'); await click('Make this the front office desk...');
  const pins = dialog().locator('input'); await many(pins, 2); assert.equal(await pins.first().getAttribute('type'), 'password'); await pins.nth(0).fill('2468'); await pins.nth(1).fill('2469'); await click('Make it the front office'); await dialog().getByText('The two PINs are not the same.').waitFor(); await pins.nth(1).fill('2468'); await click('Make it the front office'); await banner('FRONT OFFICE');
  await tab('Settings'); await page.getByText('to a tech desk takes the PIN').waitFor(); await click('Change it back...'); await dialog().locator('input').fill('0000'); await dialog().getByRole('button', { name: 'Change it back', exact: true }).click(); await dialog().getByText('That is not the PIN.').waitFor(); await click('Cancel');
  // It stays the front office when ATS is started again; IT gets past a lost PIN at the computer itself.
  await t.stopHub(); await t.startHub(['--db', t.folder()]); await page.reload(); await page.getByRole('heading', { name: /Front office/ }).waitFor(); await many(dialog(), 0); assert.equal((await tabs()).length, 4);
  await t.stopHub(); await t.startHub(['--db', t.folder(), '--leave-office']); await page.reload(); await dialog().getByText('Which school are you at?').waitFor(); await many(page.locator('nav[aria-label="Scan mode"] button'), 2);
});
