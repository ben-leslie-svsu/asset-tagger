// Batch, and the list of schools, in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(4);
const { banner, scan, click, row, tab, shows, many } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.getByRole('dialog').or(page.getByRole('alertdialog'));
const chip = (name) => page.locator('.chips button', { hasText: name });
const answer = async (name) => { await dialog().getByRole('button', { name, exact: true }).click(); };
const school = async (name, ou = '') => { await tab('Settings'); await click('Add a school...'); await dialog().locator('[name=name]').fill(name); await dialog().locator('[name=ou]').fill(ou); await answer('Save'); await banner(`SCHOOL: ${name}`); };
const cart = async (code, slots) => {
  await tab('Carts'); await click('Add a cart'); for (const [n, v] of [['code', code], ['name', `Cart ${code}`], ['slots', slots]]) await dialog().locator(`[name=${n}]`).fill(v);
  await answer('Save'); await banner(`CART ${code}`);
};

test('a list goes in a cart, in the order scanned; what is left says why; undo', async () => {
  await cart('Z9', '2'); await tab('Batch'); await banner('BATCH');
  await scan('DEMO1009'); await scan('DEMO1007'); await scan('DEMO1001'); await banner('3: DEMO1001'); await many(page.locator('tbody tr'), 3); await shows(row('DEMO1001'), /Avery Brooks/);
  await click('Put in a cart...'); assert.ok(await dialog().getByRole('button', { name: 'Next' }).isDisabled()); await dialog().getByText(/Cart Z9.*2 empty/).click(); await answer('Next');
  await dialog().getByText(/1 will be left as it is: DEMO1001 doesn't fit/).waitFor(); await scan('DEMO1012'); await dialog().waitFor(); await many(page.locator('tbody tr'), 3);      // a scan answers nothing
  await answer('Yes, do it'); await banner('IN CART Z9: 2 DEVICES'); await shows(row('DEMO1009'), /Z9 slot 1/); await shows(row('DEMO1007'), /Z9 slot 2/); await shows(row('DEMO1001'), /doesn't fit/);
  await chip('Left as they were').click(); await many(page.locator('tbody tr'), 1); await page.getByRole('button', { name: 'Take DEMO1001 off the list' }).click(); await banner('OFF THE LIST'); await many(page.locator('tbody tr'), 2); await many(page.locator('.panel'), 0);
  await page.keyboard.press('Control+z'); await banner('UNDONE'); await many(page.locator('tbody tr', { hasText: 'Z9 slot' }), 0); assert.ok(await page.getByRole('button', { name: 'Take out of carts...' }).isDisabled());
  await click('Clear the list'); await page.getByText(/Nothing is on the list/).waitFor();
});

test('a list from Devices, a report and a paste; school and type', async () => {
  await school('North'); await tab('Devices'); await t.filter('Available'); const n = await t.filtered(); assert.ok(n > 2);
  await click('Put these in Batch'); await banner(`BATCH: ${n} devices`); await many(page.locator('tbody tr'), n); assert.equal(await page.getByRole('tab', { name: 'Batch' }).getAttribute('aria-selected'), 'true');
  await click('School...'); await dialog().getByText('North', { exact: true }).click(); await answer('Next'); await answer('Yes, do it'); await banner(`SCHOOL: ${n} DEVICES`); await shows(row('DEMO1007'), /North/);

  await tab('Reports'); await click('Every tagged device'); await click('Put these in Batch'); await page.locator('.banner', { hasText: 'BATCH: 25 devices' }).waitFor();
  await click('Clear the list'); await click('Paste a list...'); await dialog().locator('textarea').fill('DEMO1007 DEMO1009\nNOPE'); await answer('Add these'); await banner('BATCH: 2 devices'); await page.locator('.banner', { hasText: 'NOPE is not on any device here' }).waitFor();
  await click('Type...'); await dialog().getByText('iPad', { exact: true }).click(); await answer('Next'); await answer('Yes, do it'); await banner('TYPE: 2 DEVICES');
  await tab('Devices'); await t.filter('All devices'); await many(row('DEMO1007'), 0); await page.getByLabel('Working on').selectOption('iPad'); await row('DEMO1007').waitFor(); await many(page.locator('tbody tr'), 2);

  // From Check out, Batch is under Manage, and scans there go onto the list.
  await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); await page.getByLabel('Working on').selectOption('Chromebook'); await many(page.getByRole('tab'), 0); await tab('Batch'); await scan('DEMO1004'); await banner('3: DEMO1004');
});

test('schools: add, change, take off, undo', async () => {
  const line = (name) => page.locator('section[aria-label="Schools"] li', { hasText: name });
  await school('North', '/Students/North'); await school('South'); await many(page.locator('section[aria-label="Schools"] li'), 2); await shows(line('North'), /\/Students\/North, 0 devices/);
  await page.getByRole('spinbutton').or(page.locator('.settings .number input')).first().fill('90');                      // not saved yet: a school saved meanwhile doesn't lose it
  await page.getByRole('button', { name: 'Change North' }).click(); await dialog().locator('[name=name]').fill('South'); await answer('Save'); await dialog().getByText(/There is a school called South already/).waitFor();
  await dialog().locator('[name=name]').fill('North Academy'); await dialog().locator('[name=grades]').fill('3 = /Students/North/3\n4 = /Students/North/4'); await answer('Save'); await banner('SCHOOL: North Academy'); await shows(line('North Academy'), /2 grades have their own/);
  assert.equal(await page.locator('.settings .number input').first().inputValue(), '90');
  await tab('New asset setup'); await banner('TAG NEW DEVICES'); await click('Options'); await many(page.getByLabel('School').locator('option'), 3); assert.deepEqual(await page.getByLabel('School').locator('option').allInnerTexts().then((x) => x.slice(1)), ['North Academy', 'South']);
  await click('Options');   // closes the menu, which sits over the tabs
  await tab('Settings'); await page.getByRole('button', { name: 'Take South off the list' }).click(); await answer('Yes, take it off'); await banner('SCHOOL: South'); await many(page.locator('section[aria-label="Schools"] li'), 1);
  await page.keyboard.press('Control+z'); await banner('UNDONE South'); await many(page.locator('section[aria-label="Schools"] li'), 2);
});
