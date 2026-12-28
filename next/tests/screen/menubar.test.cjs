// The menu bar laid out like the original ATS (File, Reports, Fix, Setup, Help), in a real browser on the made-up records.
const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const t = require('./desk.cjs')(11);
const { many } = t;
let page; beforeEach(() => { page = t.page; });
const bar = () => page.getByRole('menubar', { name: 'Menu' });
const menu = (name) => page.getByRole('menu', { name });
const item = (name) => page.getByRole('menuitem', { name: new RegExp(`^${name}`) });

test('menus: the original five, opened by click or Alt, closed by Escape, and they lead to the right places', async () => {
  assert.equal(await bar().innerText(), 'File\nReports\nFix\nSetup\nHelp');
  await bar().getByRole('menuitem', { name: 'Fix' }).click(); await item('Reprint a label').waitFor();
  await page.keyboard.press('Escape'); await many(menu('Fix'), 0);
  await page.keyboard.press('Alt+s'); await item('Station settings').click();
  await page.locator('.settings-menu').waitFor(); await many(menu('Setup'), 0);
  await page.keyboard.press('Alt+s'); await item('Jamf sign-in').click();
  await page.getByRole('dialog', { name: 'Jamf', exact: true }).locator('section[aria-label="Jamf sign-in"]').waitFor();
  await page.keyboard.press('Escape'); await many(page.locator('.veil.window'), 0);
  await bar().getByRole('menuitem', { name: 'Reports' }).click(); await item('Grade report').click();
  await t.shows(page.locator('nav[aria-label="Reports"] button[aria-pressed=true]'), /grade/i);
});

test('shortcuts: Ctrl+R reprints without reloading, Ctrl+L is labels, Ctrl+H is the day, F1 lists them', async () => {
  await page.evaluate(() => { window.stillHere = true; });
  await page.keyboard.press('Control+r'); const win = page.getByRole('dialog', { name: 'Reprint a label' }); await win.waitFor();
  await win.getByLabel('Asset ID or serial').fill('NOSUCH1'); await win.getByRole('button', { name: 'Print', exact: true }).click();
  await win.getByText(/No device/i).waitFor(); await win.getByRole('button', { name: 'Cancel' }).click(); await many(win, 0);
  assert.equal(await page.evaluate(() => window.stillHere), true);
  await page.keyboard.press('Control+l'); await page.getByRole('dialog', { name: 'Labels', exact: true }).waitFor(); await page.keyboard.press('Escape');
  await page.keyboard.press('Control+h'); await t.shows(page.locator('nav[aria-label="Reports"] button[aria-pressed=true]'), /activ|day/i);
  await page.keyboard.press('F1'); await page.getByRole('dialog', { name: 'Keyboard shortcuts' }).getByText('Ctrl+R').waitFor();
});
