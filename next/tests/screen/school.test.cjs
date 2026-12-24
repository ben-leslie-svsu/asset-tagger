// Working at one school, in a real browser on the made-up records: North High, and South High with DEMO1012 to 1015, 1021 and 1022.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(5, true);
const { banner, scan, click, row, tab, shows, many } = t;
let page; beforeEach(() => { page = t.page; });
const dialog = () => page.getByRole('dialog');
const start = async (name) => { await dialog().getByText(name, { exact: true }).click(); await click('Start'); await banner(`WORKING AT: ${name}`); await page.keyboard.press('F2'); await page.locator('.app.mode-HandOut').waitFor(); };   // ATS opens on Manage; these start checking out
const all = () => page.getByLabel('All schools');
const find = (text) => page.getByLabel('Find in the list').fill(text);
// Check out finds with the scan box, typed by hand. Esc empties it.
const findHere = async (text) => { await page.locator('#scan').click(); await page.keyboard.press('Escape'); await page.waitForFunction(() => document.getElementById('scan').value === ''); if (text) await page.keyboard.type(text, { delay: 70 }); };

test('it asks at the start; Enter takes the last one; the lists are this school\'s, and a search finds everything', async () => {
  await dialog().getByText('Which school are you at?').waitFor(); assert.ok(await dialog().getByRole('button', { name: 'Start' }).isDisabled()); assert.equal(await dialog().getByRole('button').count(), 1);
  await page.keyboard.press('Escape'); await scan('DEMO1001'); await dialog().waitFor(); await start('North High');
  const n = await page.locator('tbody tr').count(); await many(row('DEMO1012'), 0); await row('DEMO1001').waitFor();
  await findHere('DEMO101'); await row('DEMO1012').waitFor(); await shows(row('DEMO1012').locator('.away'), 'South High'); await many(row('DEMO1010').locator('.away'), 0);
  await row('DEMO1012').getByRole('button').click(); await page.locator('.panel').getByText('Caleb Novak').first().waitFor(); await page.locator('.panel').getByRole('button', { name: 'Move to North High' }).waitFor();
  await many(page.locator('.panel .buttons button'), 1); await page.locator('.panel').getByRole('button', { name: 'Caleb Novak' }).click(); await page.locator('.panel').getByText('South High').waitFor(); await click('Close this panel');
  await findHere(''); await many(row('DEMO1012'), 0); await all().check(); await row('DEMO1012').waitFor(); await all().uncheck(); await many(page.locator('tbody tr'), n);
  await tab('People'); await many(row('Caleb Novak'), 0); await row('Avery Brooks').waitFor(); await find('caleb'); await row('Caleb Novak').waitFor(); await find(''); await all().check(); await row('Caleb Novak').waitFor();
  await tab('Reports'); await click('Every tagged device'); await row('DEMO1012').waitFor(); await all().uncheck(); await many(row('DEMO1012'), 0); await row('DEMO1001').waitFor();
  await tab('Settings'); await many(all(), 0);
  // Another window isn't asked again. The program started again is, with the last one picked: a scan doesn't answer, and Enter does.
  await page.reload(); await page.waitForSelector('section.scan'); await many(dialog(), 0);
  await t.stopHub(); await t.startHub(['--db', t.folder()]); await page.reload(); await dialog().waitFor(); assert.ok(await dialog().getByLabel('North High').isChecked());
  await scan('DEMO1012'); await dialog().getByText(/A scan was ignored/).waitFor(); await page.keyboard.press('Enter'); await banner('WORKING AT: North High');
});

test('a device from another school: kept, moved, and handed out', async () => {
  await start('North High'); await scan('9100009'); await banner('STUDENT: Grace Okonkwo'); await scan('DEMO1021'); await banner('BELONGS TO South High'); await row('DEMO1021').waitFor();
  await click('Keep in South High'); await banner('KEPT IN South High'); await scan('DEMO1021'); await click('Fixed in SolarWinds: move to North High'); await banner('HANDED OUT DEMO1021'); await shows(row('DEMO1021'), /Grace Okonkwo[^]*North High/); await many(row('DEMO1021').locator('.away'), 0);
  await page.keyboard.press('Control+z'); await banner('UNDONE'); await page.keyboard.press('Control+z'); await banner('UNDONE'); await scan('DEMO1021'); await banner('BELONGS TO South High');
  await scan('9100012'); await banner('STUDENT AT South High');
});

test('changing the school during the day, by keyboard at the start', async () => {
  await start('South High'); await row('DEMO1012').waitFor(); await many(row('DEMO1001'), 0);
  await page.locator('header select').first().selectOption('North High'); await banner('WORKING AT: North High'); await row('DEMO1001').waitFor(); await many(row('DEMO1012'), 0);
  await t.part('Schools'); await page.getByRole('button', { name: 'Take North High off the list' }).click(); await click('Yes, take it off'); await banner('SCHOOL: North High'); await many(page.getByLabel('At', { exact: true }), 0);
});

test('a narrow window leaves out School and Tagged, and the other columns fill the list', async () => {
  await start('North High'); const heads = page.locator('thead th');
  const fit = () => page.evaluate(() => { const t = document.querySelector('table'); return Math.abs([...t.querySelectorAll('thead th')].reduce((n, th) => n + th.getBoundingClientRect().width, 0) - t.getBoundingClientRect().width) < 2; });
  await page.getByRole('columnheader', { name: 'School' }).waitFor(); assert.ok(await fit());
  await page.setViewportSize({ width: 1024, height: 680 }); await many(page.getByRole('columnheader', { name: 'School' }), 0); await many(page.getByRole('columnheader', { name: 'Tagged' }), 0);
  assert.equal(await heads.count(), 5); assert.ok(await fit());
  await page.setViewportSize({ width: 1366, height: 768 }); await page.getByRole('columnheader', { name: 'Tagged' }).waitFor(); assert.ok(await fit());
});
