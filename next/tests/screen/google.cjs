// A stand-in for Google: signs anybody in, and keeps Sheets as the real one does, as far as ATS uses them.
const http = require('node:http');
const fs = require('node:fs/promises');
const path = require('node:path');

module.exports = async function google() {
  const g = { sheets: {}, off: false, revoked: false, untick: false, calls: 0, asked: [] };
  const id = () => { const token = Buffer.from(JSON.stringify({ aud: 'c', email: 'kim@example.org', email_verified: true, exp: Date.now() / 1000 + 600 | 0 })).toString('base64url'); return `e30.${token}.x`; };
  const server = http.createServer(async (q, r) => {
    if (g.off) { q.socket.destroy(); return; }
    let body = ''; for await (const x of q) body += x;
    const u = new URL(q.url, 'http://x'), say = (code, o) => { r.writeHead(code, { 'content-type': 'application/json' }); r.end(JSON.stringify(o)); };
    const no = (code, message) => say(code, { error: { code, message } });
    if (u.pathname === '/auth') { g.asked.push(Object.fromEntries(u.searchParams)); r.writeHead(302, { location: `${u.searchParams.get('redirect_uri')}?state=${encodeURIComponent(u.searchParams.get('state'))}&code=good` }); r.end(); return; }
    if (u.pathname === '/token') {
      const f = new URLSearchParams(body), scope = g.asked.at(-1)?.scope ?? '';
      if (f.get('grant_type') === 'authorization_code') { say(200, { id_token: id(), scope: g.untick ? 'openid email' : scope, ...(scope.includes('spreadsheets') ? { refresh_token: 'keep', access_token: 'now' } : {}) }); return; }
      if (g.revoked || f.get('refresh_token') !== 'keep') { say(400, { error: 'invalid_grant' }); return; }
      say(200, { access_token: 'now', expires_in: 3600 }); return;
    }
    g.calls++;
    if (q.headers.authorization !== 'Bearer now') { no(401, 'Request had invalid authentication credentials.'); return; }
    const [, sheet, rest] = decodeURIComponent(u.pathname).match(/^\/v4\/spreadsheets\/([\w-]+)(.*)$/) ?? [];
    const tabs = g.sheets[sheet]; if (!tabs) { no(404, 'Requested entity was not found.'); return; }
    if (rest === '') { say(200, { sheets: Object.keys(tabs).map((title) => ({ properties: { title } })) }); return; }
    if (rest === ':batchUpdate') { for (const x of JSON.parse(body).requests) { const t = x.addSheet.properties.title; if (tabs[t]) { no(400, `A sheet with the name "${t}" already exists.`); return; } tabs[t] = []; } say(200, {}); return; }
    // A range from column A: A5:B (to the end), A1:D1 (one row), A:C (to append to).
    const m = rest.match(/^\/values\/'([^']+)'!A(\d*):([A-Z])(\d*)(:append)?$/); if (!m || !tabs[m[1]]) { no(400, `Unable to parse range: ${rest}`); return; }
    const rows = tabs[m[1]];
    if (m[5]) { if (u.searchParams.get('valueInputOption') !== 'RAW') { no(400, 'RAW'); return; } rows.push(...JSON.parse(body).values); say(200, {}); return; }
    const from = Number(m[2] || 1);
    if (from > Math.max(1, rows.length)) { no(400, `Range ('${m[1]}'!A${m[2]}:${m[3]}) exceeds grid limits. Max rows: ${rows.length}, max columns: 26`); return; }
    const width = m[3].charCodeAt(0) - 64, values = rows.slice(from - 1, m[4] ? Number(m[4]) : undefined).map((r) => r.slice(0, width));
    say(200, values.length ? { range: 'x', values } : { range: 'x' });
  });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok)); const at = `http://127.0.0.1:${server.address().port}`;
  /** The client file, beside a database. */
  g.join = (folder) => fs.writeFile(path.join(folder, 'client_secret_test.json'), JSON.stringify({ installed: { client_id: 'c', client_secret: 's', auth_uri: `${at}/auth`, token_uri: `${at}/token` } }));
  g.close = () => { server.closeAllConnections(); server.close(); };
  return g;
};
