// The screen itself, in a real browser, on the made-up records. Needs Playwright and a built ATS:
//   dotnet build src/Ats.Hub && node --test tests/screen/
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(0);
const { at, startHub, stopHub, banner, scan, type, click, row } = t;
let page; beforeEach(() => { page = t.page; });

test('hand out, undo, and check in again without touching the mouse', async () => {
  await scan('9100009'); await banner('STUDENT:');
  await scan('DEMO1007'); await banner('HANDED OUT DEMO1007');
  assert.match(await row('DEMO1007').innerText(), /Assigned/);
  await page.keyboard.press('Control+z'); await banner('UNDONE DEMO1007');
  assert.match(await row('DEMO1007').innerText(), /Available/);
  await page.keyboard.press('F3'); await banner('CHECK IN');
  await scan('DEMO1001'); await banner('RETURNING DEMO1001');
  await page.keyboard.press('Escape'); await banner('CHECK IN');
});

test('quick scans one after another are all taken, in order', async () => {
  await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT DEMO1007');
});

test('a scan cannot answer a question; a click can', async () => {
  await scan('9100001'); await scan('DEMO1025');
  const dialog = page.getByRole('dialog'); await dialog.waitFor();
  await scan('yes'); await page.keyboard.press('Space'); await page.keyboard.press('Tab'); await page.keyboard.press('Enter');
  await dialog.getByText('A scan was ignored').waitFor();
  await dialog.getByRole('button', { name: 'Yes, hand out DEMO1025' }).click();
  await dialog.getByText('Why another device?').waitFor();
  await scan('DEMO1009'); await dialog.getByText('A scan was ignored').waitFor();        // a barcode is no reason
  await type('Sticky keys'); await banner('HANDED OUT DEMO1025');
  await scan('DEMO1009'); await banner('SCAN THE STUDENT FIRST');                         // and the scanner is live again
});

test('a serial that is typed is asked for twice, a scanned one is not', async () => {
  await tab('New asset setup'); await banner('TAG NEW DEVICES');
  await scan('5CD0000001'); await banner('DEMO1026');
  await type('5CD0000002'); const dialog = page.getByRole('dialog'); await dialog.waitFor();
  await type('5CD0000002'); await banner('DEMO1027');
  await t.filter('Needs a label');
  assert.equal(await page.locator('tbody tr').count(), 2);
});

test('names are offered while typing', async () => {
  await page.keyboard.type('nat', { delay: 70 });
  await page.getByRole('option', { name: /Priya Natarajan/ }).waitFor();
  await page.keyboard.press('ArrowDown'); await page.keyboard.press('Enter');
  await banner('ALREADY HAS A DEVICE');
});

test('a scan goes to the scan box after any click', async () => {
  await row('DEMO1007').click(); await page.locator('.panel h2', { hasText: 'DEMO1007' }).waitFor();
  await page.locator('.panel dl').click();
  await scan('9100009'); await banner('STUDENT:');
  await page.locator('.panel').getByRole('button', { name: 'Hand out...' }).click(); await banner('HANDED OUT DEMO1007');
  await page.locator('.panel').getByRole('button', { name: /^History/ }).click(); await page.locator('.window li', { hasText: 'Handed out to' }).first().waitFor();
  await page.keyboard.press('Escape'); await t.many(page.locator('.window'), 0); await page.locator('.panel h2', { hasText: 'DEMO1007' }).waitFor();   // Esc closes the history, and not the device
  await page.getByRole('columnheader', { name: 'Serial' }).getByRole('button').click();
  await scan('DEMO1009'); await banner('SCAN THE STUDENT FIRST');
  await page.keyboard.type('1009', { delay: 70 }); await t.many(page.locator('tbody tr'), 1);   // typed in the scan box: it finds in the list
  await page.keyboard.press('Enter'); await scan('9100001'); await banner('ALREADY HAS A DEVICE');
});

test('the duplicate lock', async () => {
  await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT');
  await scan('9100009'); await scan('DEMO1009'); await banner('DUPLICATE ASSIGNMENT');
  const keep = page.locator('.banner button', { hasText: 'Keep current (DEMO1007)' });
  assert.ok(await keep.isDisabled()); assert.match(await keep.innerText(), /\(1\d\)/);
  await page.keyboard.press('F3'); await page.keyboard.press('Escape'); await scan('9100001'); await page.getByText('A scan was refused.').waitFor();
  await page.reload(); await banner('DUPLICATE ASSIGNMENT');
  await page.waitForFunction(() => [...document.querySelectorAll('.banner button')].every((b) => !b.disabled), null, { timeout: 17000 });
  await keep.click(); await banner('NOT HANDED OUT'); assert.match(await row('DEMO1009').innerText(), /Available/);
});

test('one window at a time', async () => {
  const other = await t.browser.newPage(); await other.goto(at); await other.waitForSelector('section.scan');
  await page.getByText('ATS is open in another window').waitFor();
  await scan('9100009'); await other.waitForTimeout(300); assert.match(await other.locator('.banner h1').innerText(), /HAND OUT/i);
  await click('Use ATS here'); await other.getByText('ATS is open in another window').waitFor(); await other.close();
  await scan('9100009'); await banner('STUDENT:');
});

test('it says so when the program is closed', async () => {
  await stopHub(); await page.getByText('ATS is not running').waitFor();
  await startHub(); await click('Try again'); await page.getByText('ATS is not running').waitFor({ state: 'detached' }); await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); await scan('9100009'); await banner('STUDENT:');
});

const tab = t.tab;
const panel = () => page.locator('.panel');
const act = async (name) => { await panel().locator('.now').waitFor(); const b = panel().getByRole('button', { name, exact: true }); if (!(await b.isVisible())) await panel().getByRole('button', { name: 'More', exact: true }).click(); await b.click(); };

test('a repair: sent with a loaner, listed, and swapped back', async () => {
  await row('DEMO1001').click(); await act('Send for repair...');
  const dialog = page.getByRole('dialog'); await dialog.waitFor();
  const send = dialog.getByRole('button', { name: 'Send for repair', exact: true }); assert.ok(await send.isDisabled());
  await scan('DEMO1009'); await dialog.getByText('A scan was ignored').waitFor(); assert.equal(await dialog.getByLabel('What is wrong').inputValue(), '');
  await dialog.getByRole('button', { name: 'Cracked screen' }).click();
  await dialog.getByLabel(/^Loaner for/).click(); await scan('DEMO1009'); assert.ok(await dialog.isVisible());        // the scan fills the box, a person sends it
  await send.focus(); await scan('DEMO1007'); assert.ok(await dialog.isVisible());                                    // and can't press the button
  await send.click(); await banner('IN REPAIR DEMO1001');
  await tab(/Repairs/); await row('DEMO1001').click(); await act('Back from repair...'); await page.getByRole('dialog').getByRole('button', { name: 'Done' }).click();
  await banner('BACK TO STUDENT DEMO1001');
});

test('a refused form keeps what was filled in', async () => {
  await row('DEMO1001').click(); await act('Send for repair...');
  const dialog = page.getByRole('dialog'); await dialog.getByLabel('What is wrong').click(); await page.keyboard.type('Dropped', { delay: 60 });
  await dialog.getByLabel(/ticket/).click(); await page.keyboard.type('INC5', { delay: 60 }); await page.keyboard.press('Enter');
  await dialog.getByRole('alert').getByText('digits only').waitFor(); assert.equal(await dialog.getByLabel('What is wrong').inputValue(), 'Dropped');
  await page.keyboard.press('Escape'); await dialog.waitFor({ state: 'detached' }); await scan('9100009'); await banner('STUDENT:');
});

test('loaners and their due dates', async () => {
  await row('DEMO1007').click(); await act('Make it a loaner'); await banner('LOANER DEMO1007');
  await click('Options'); await page.getByRole('switch', { name: 'Loans due today' }).click(); await page.locator('.chip-on', { hasText: 'Loans due today' }).waitFor();
  await scan('9100001'); await scan('DEMO1007'); await banner('LOANED DEMO1007'); await t.shows(page.locator('.banner'), /3:30 PM/);
  await page.locator('.banner button', { hasText: 'Due date...' }).click(); const dialog = page.getByRole('dialog'); await dialog.getByLabel('Due back').fill(''); await dialog.getByRole('button', { name: 'Save' }).click();
  await tab(/Loaners/); await page.locator('td', { hasText: 'No due date' }).waitFor(); await t.many(page.getByRole('tab', { name: /Loaners/, selected: true }), 1);
});

test('people: who has what, and who needs nothing', async () => {
  await tab('People'); await t.filter('Needs a device');
  await page.getByRole('searchbox').fill('9100009'); await page.locator('tbody tr').click();
  await act("Doesn't need a device..."); await page.getByRole('dialog').getByRole('button', { name: 'Family opted out' }).click(); await banner("DOESN'T NEED ONE");
  await panel().getByText('Family opted out').first().waitFor(); assert.equal(await page.locator('tbody tr').count(), 0);
  await page.keyboard.press('Control+z'); await banner('UNDONE'); await page.locator('tbody tr', { hasText: '9100009' }).waitFor();
  await page.keyboard.press('Escape'); await t.many(panel(), 0); await page.getByRole('searchbox').fill('9100001'); await t.filter('Everyone'); await page.locator('tbody tr').click();
  await panel().locator('ol button').first().click(); await panel().locator('h2.tag').waitFor();
});

test('lost or stolen asks which first, and scanning it says so', async () => {
  await row('DEMO1001').click(); await act('Lost or stolen...'); const dialog = page.getByRole('dialog');
  assert.equal(await dialog.getByRole('button', { name: 'Left on a bus' }).count(), 0); await dialog.getByLabel('Lost').check();
  await dialog.getByRole('button', { name: 'Left on a bus' }).click(); await dialog.getByRole('button', { name: 'Mark it' }).click(); await banner('LOST DEMO1001');
  await scan('DEMO1001'); await banner('REPORTED LOST DEMO1001');
});

test('Manage looks a device or person up, and a scan there changes nothing', async () => {
  await t.page.keyboard.press('F4'); await t.page.getByRole('tablist', { name: 'Manage' }).waitFor(); await t.page.locator('.app.mode-Look').waitFor(); assert.equal(await t.page.locator('.banner').count(), 0);   // nothing new: the scan bar says Look up
  await scan('DEMO1007'); await banner('ASSET DEMO1007'); await t.page.locator('.panel h2', { hasText: 'DEMO1007' }).waitFor();
  assert.equal(await t.page.locator('.undo').isDisabled(), true);
  await scan('NOPE-123'); await banner('NOT FOUND');
  await t.page.keyboard.press('F2'); await t.page.locator('.app.mode-HandOut').waitFor(); await t.many(t.page.getByRole('tab'), 0);
});
