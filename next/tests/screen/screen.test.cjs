// The screen itself, in a real browser, on the made-up records. Needs Playwright and a built ATS:
//   dotnet build src/Ats.Hub && node --test tests/screen/screen.test.cjs
const { test, before, beforeEach, after, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const path = require('node:path');
const { chromium } = require('playwright');

const port = Number(process.env.ATS_TEST_PORT ?? 5290), at = `http://localhost:${port}/`;
let hub, browser, page, errors;

async function startHub() {
  hub = spawn('dotnet', [path.join(__dirname, '../../src/Ats.Hub/bin/Debug/net10.0/ats.dll'), '--demo', '--no-browser', '--port', String(port)], { stdio: ['ignore', 'pipe', 'inherit'] });
  await new Promise((ok, no) => { hub.stdout.on('data', (d) => { if (String(d).includes('is running')) ok(); }); hub.on('exit', () => no(new Error('ATS did not start'))); });
}
const stopHub = () => new Promise((ok) => { hub.removeAllListeners('exit'); hub.on('exit', ok); hub.kill(); });

before(async () => { browser = await chromium.launch(); });
after(async () => { await browser.close(); });
beforeEach(async () => {
  await startHub();
  page = await browser.newPage({ viewport: { width: 1366, height: 768 } });
  errors = []; page.on('pageerror', (e) => errors.push(e.message));
  await page.goto(at); await page.waitForSelector('.banner');
});
afterEach(async () => { await page.close(); await stopHub(); assert.deepEqual(errors, []); });

const banner = (text) => page.locator('.banner h1', { hasText: text }).waitFor({ timeout: 4000 });
const scan = async (text) => { await page.keyboard.type(text); await page.keyboard.press('Enter'); };          // as fast as a scanner
const type = async (text) => { await page.keyboard.type(text, { delay: 70 }); await page.keyboard.press('Enter'); };
const click = (name) => page.getByRole('button', { name, exact: true }).click();
const row = (asset) => page.locator('tbody tr', { hasText: asset });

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
  await dialog.getByRole('button', { name: 'Yes, swap it' }).click();
  await dialog.getByText('Why is it being swapped?').waitFor();
  await scan('DEMO1009'); await dialog.getByText('A scan was ignored').waitFor();        // a barcode is no reason
  await type('Sticky keys'); await banner('HANDED OUT DEMO1025');
  await scan('DEMO1009'); await banner('SCAN THE STUDENT FIRST');                         // and the scanner is live again
});

test('a serial that is typed is asked for twice, a scanned one is not', async () => {
  await click('Tag new devices'); await banner('TAG NEW DEVICES');
  await scan('5CD0000001'); await banner('DEMO1026');
  await type('5CD0000002'); const dialog = page.getByRole('dialog'); await dialog.waitFor();
  await type('5CD0000002'); await banner('DEMO1027');
  await page.locator('.chips button', { hasText: 'Needs a label' }).click();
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
  await page.locator('.panel h3').click();
  await scan('9100009'); await banner('STUDENT:');
  await page.locator('.panel').getByRole('button', { name: 'Hand out...' }).click(); await banner('HANDED OUT DEMO1007');
  await page.locator('.panel li', { hasText: 'Handed out to' }).first().waitFor();
  await page.getByRole('columnheader', { name: 'Serial' }).getByRole('button').click();
  await scan('DEMO1009'); await banner('SCAN THE STUDENT FIRST');
  await page.getByRole('searchbox').click(); await page.keyboard.type('1009'); assert.equal(await page.locator('tbody tr').count(), 1);
  await page.keyboard.press('Enter'); await scan('9100001'); await banner('ALREADY HAS A DEVICE');
});

test('the duplicate lock', async () => {
  await scan('9100009'); await scan('DEMO1007'); await banner('HANDED OUT');
  await scan('9100009'); await scan('DEMO1009'); await banner('DUPLICATE ASSIGNMENT');
  const keep = page.locator('.banner button', { hasText: 'keep DEMO1007' });
  assert.ok(await keep.isDisabled()); assert.match(await keep.innerText(), /\(1\d\)/);
  await page.keyboard.press('F3'); await page.keyboard.press('Escape'); await scan('9100001'); await page.getByText('A scan was refused.').waitFor();
  await page.reload(); await banner('DUPLICATE ASSIGNMENT');
  await page.waitForFunction(() => [...document.querySelectorAll('.banner button')].every((b) => !b.disabled), null, { timeout: 17000 });
  await keep.click(); await banner('NOT HANDED OUT'); assert.match(await row('DEMO1009').innerText(), /Available/);
});

test('one window at a time', async () => {
  const other = await browser.newPage(); await other.goto(at); await other.waitForSelector('.banner');
  await page.getByText('ATS is open in another window').waitFor();
  await scan('9100009'); await other.waitForTimeout(300); assert.match(await other.locator('.banner h1').innerText(), /HAND OUT/);
  await click('Use ATS here'); await other.getByText('ATS is open in another window').waitFor(); await other.close();
  await scan('9100009'); await banner('STUDENT:');
});

test('it says so when the program is closed', async () => {
  await stopHub(); await page.getByText('ATS is not running').waitFor();
  await startHub(); await click('Try again'); await page.getByText('ATS is not running').waitFor({ state: 'detached' }); await scan('9100009'); await banner('STUDENT:');
});

const tab = (name) => page.getByRole('tab', { name }).click();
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
  await page.getByRole('switch', { name: 'Loans due today' }).click();
  await scan('9100001'); await scan('DEMO1007'); await banner('LOANED DEMO1007');
  await tab(/Loaners/); assert.match(await row('DEMO1007').innerText(), /On loan.*3:30 PM/s);
  await page.locator('.banner button', { hasText: 'Due date...' }).click(); const dialog = page.getByRole('dialog'); await dialog.getByLabel('Due back').fill(''); await dialog.getByRole('button', { name: 'Save' }).click();
  await page.locator('td', { hasText: 'No due date' }).waitFor();
});

test('people: who has what, and who needs nothing', async () => {
  await tab('People'); await page.locator('.chips button', { hasText: 'Needs a device' }).click();
  await page.getByRole('searchbox').fill('9100009'); await page.locator('tbody tr').click();
  await act("Doesn't need a device..."); await page.getByRole('dialog').getByRole('button', { name: 'Family opted out' }).click(); await banner("DOESN'T NEED ONE");
  await panel().getByText('Family opted out').first().waitFor(); assert.equal(await page.locator('tbody tr').count(), 0);
  await page.keyboard.press('Control+z'); await banner('UNDONE'); await page.locator('tbody tr', { hasText: '9100009' }).waitFor();
  await page.getByRole('searchbox').fill('9100001'); await page.locator('.chips button', { hasText: 'Everyone' }).click(); await page.locator('tbody tr').click();
  await panel().locator('ol button').first().click(); await panel().locator('h2.tag').waitFor();
});

test('lost or stolen asks which first, and scanning it says so', async () => {
  await row('DEMO1001').click(); await act('Lost or stolen...'); const dialog = page.getByRole('dialog');
  assert.equal(await dialog.getByRole('button', { name: 'Left on a bus' }).count(), 0); await dialog.getByLabel('Lost').check();
  await dialog.getByRole('button', { name: 'Left on a bus' }).click(); await dialog.getByRole('button', { name: 'Mark it' }).click(); await banner('LOST DEMO1001');
  await scan('DEMO1001'); await banner('REPORTED LOST DEMO1001');
});
