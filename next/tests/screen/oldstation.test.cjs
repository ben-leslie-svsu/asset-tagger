// Hand-outs and check-ins done in ATS-Next go to the old station's shared Sheet, as the old station's own record lines.
const { test, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const google = require('./google.cjs');
const it = require('./desk.cjs')(10, true, ['--office']);
const sheet = 'old-station-sheet-for-tests', words = 'old station test words';
const dialog = (t) => t.page.locator('[role=dialog]:not(.list-window)');
const win = () => it.page.getByRole('dialog', { name: 'Office and sharing', exact: true }).locator('section[aria-label="The old station"]');
let g;

// The old station's encryption (lib\station\47-SheetSync.ps1): a 64-byte key from the passphrase and the Sheet's ID, AES-256-CBC
// with an HMAC-SHA256 check.
const key = crypto.pbkdf2Sync(Buffer.from(words, 'utf8'), Buffer.from(`ATS shared sheet|${sheet}`, 'utf8'), 150000, 64, 'sha1');
const mac = (b) => crypto.createHmac('sha256', key.subarray(32)).update(b).digest();
const lock = (text) => { const iv = crypto.randomBytes(16), c = crypto.createCipheriv('aes-256-cbc', key.subarray(0, 32), iv); const body = Buffer.concat([iv, c.update(text, 'utf8'), c.final()]); return 'v1:' + Buffer.concat([body, mac(body)]).toString('base64'); };
const open = (text) => { const all = Buffer.from(text.slice(3), 'base64'), body = all.subarray(0, -32); assert.ok(mac(body).equals(all.subarray(-32)), 'the check fails'); const d = crypto.createDecipheriv('aes-256-cbc', key.subarray(0, 32), body.subarray(0, 16)); return Buffer.concat([d.update(body.subarray(16)), d.final()]).toString('utf8'); };
const rowKey = (line) => mac(Buffer.from(`key|${line}`, 'utf8')).toString('hex').slice(0, 24);
const parse = (line) => [...line.matchAll(/"((?:[^"]|"")*)"/g)].map((x) => x[1].replace(/""/g, '"'));
// The old station's column order, with one column ATS-Next doesn't know: lines follow the tab's own columns.
const heads = { issues: 'Notes,AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Extra', 'device-places': 'AssetID,Serial,StudentID,Action,School,Location,OU,TimestampUtc,Operator', 'return-reasons': 'EntryUtc,AssetID,StudentID,Reason,TimestampUtc,Operator' };
const records = (tab) => g.sheets[sheet][tab].slice(1).map(([k, station, data]) => { const line = open(data); assert.equal(k, rowKey(line)); const cols = heads[tab].split(','); return { station, ...Object.fromEntries(parse(line).map((v, i) => [cols[i], v])) }; });

beforeEach(async () => {
  g = await google();
  g.sheets[sheet] = { 'Read me': [], _ats: [['Check', mac(Buffer.from('ATS shared sheet check')).toString('hex')]] };
  for (const [tab, h] of Object.entries(heads)) g.sheets[sheet][tab] = [['Key', 'Station', 'Data', lock(h.split(',').map((c) => `"${c}"`).join(','))]];
  await it.stopHub(); await it.startHub(['--db', it.folder(), '--leave-office']); await it.page.reload(); await dialog(it).getByRole('button', { name: 'Start' }).click(); await it.banner('WORKING AT: North High');
  await g.join(it.folder()); await it.page.reload(); await it.page.waitForSelector('section.scan'); await it.part('Office and sharing'); await it.click('Allow Google Sheets...'); await it.banner('GOOGLE SHEETS ALLOWED');
});
afterEach(() => g.close());

async function connect(link, passphrase, test = true, press = true) {
  await it.part('Office and sharing'); await it.click("Connect to the old station's Sheet...");
  const d = win(); await d.getByLabel('Sheet link').fill(link); await d.getByLabel('Passphrase').fill(passphrase);
  if (test) await d.getByLabel("This is a test Sheet, not the old station's real one").check();
  if (press) await d.getByRole('button', { name: 'Connect', exact: true }).click();
}

test('a hand-out and a check-in reach the old station\'s Sheet in its own columns', async () => {
  // A wrong passphrase, or a Sheet the old station never started, is refused.
  await connect(`https://docs.google.com/spreadsheets/d/${sheet}/edit`, 'not the right words');
  await win().getByText("That isn't the Sheet's passphrase").waitFor();
  g.sheets['some-other-sheet-for-tests'] = { Sheet1: [] };
  await win().getByLabel('Sheet link').fill('https://docs.google.com/spreadsheets/d/some-other-sheet-for-tests/edit'); await win().getByLabel('Passphrase').fill(words);
  await win().getByRole('button', { name: 'Connect', exact: true }).click(); await win().getByText('it has no _ats tab').waitFor();
  await win().getByLabel('Sheet link').fill(`https://docs.google.com/spreadsheets/d/${sheet}/edit`); await win().getByRole('button', { name: 'Connect', exact: true }).click();
  await win().getByText('Connected. From now on').waitFor();
  await it.page.keyboard.press('Escape');

  await it.page.keyboard.press('F2'); await it.page.locator('.app.mode-HandOut').waitFor(); await it.scan('9100009'); await it.scan('DEMO1007'); await it.banner('HANDED OUT DEMO1007');
  await it.page.keyboard.press('F3'); await it.scan('DEMO1007'); await it.scan('9100009'); await it.banner('CHECKED IN DEMO1007'); await it.page.getByRole('dialog').waitFor(); await it.page.keyboard.press('Escape'); await it.many(it.page.getByRole('dialog'), 0);
  for (let i = 0; i < 60 && (g.sheets[sheet].issues.length < 3 || g.sheets[sheet]['device-places'].length < 3); i++) await new Promise((ok) => setTimeout(ok, 500));

  const issues = records('issues');
  assert.deepEqual(issues.map((r) => [r.AssetID, r.StudentID, r.Action, r.Extra]), [['DEMO1007', '9100009', 'Issued', ''], ['DEMO1007', '9100009', 'Returned', '']]);
  assert.match(issues[0].station, /^ATS-Next/); assert.match(issues[0].TimestampUtc, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/); assert.notEqual(issues[0].StudentName, ''); assert.notEqual(issues[0].Serial, '');
  assert.deepEqual(records('device-places').map((r) => [r.AssetID, r.Action, r.StudentID, r.OU]), [['DEMO1007', 'Issued', '9100009', ''], ['DEMO1007', 'Returned', '', '']]);
  // Only added: the column names stay where the old station put them.
  assert.equal(open(g.sheets[sheet].issues[0][3]), heads.issues.split(',').map((c) => `"${c}"`).join(','));

  await it.part('Office and sharing'); await win().getByText('nothing', { exact: true }).waitFor();
  await it.click('Disconnect...'); await it.page.locator('.ask-inline').getByRole('button', { name: 'Disconnect', exact: true }).click(); await win().getByText('Disconnected: nothing more goes').waitFor();
  await it.page.keyboard.press('Escape'); await it.page.keyboard.press('F2'); await it.scan('9100009'); await it.scan('DEMO1007'); await it.banner('HANDED OUT DEMO1007');
  await new Promise((ok) => setTimeout(ok, 5000)); assert.equal(g.sheets[sheet].issues.length, 3);
});

test('a practice copy only connects to a Sheet it is told is a test one', async () => {
  await connect(`https://docs.google.com/spreadsheets/d/${sheet}/edit`, words, false, false);
  assert.equal(await win().getByRole('button', { name: 'Connect', exact: true }).isDisabled(), true);
});
