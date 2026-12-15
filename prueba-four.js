'use strict';
/* THE FOUR Tier 1 routes — run with `node prueba-four.js`. No database, no network:
   the database functions are replaced by a recorder. The rules themselves are tested
   against Postgres in sql/test_four_tier1.sql. */
const http = require('http');
let fallos = 0;
const ok = (t) => console.log('  ok   ' + t), mal = (t) => { fallos++; console.log('  BAD  ' + t) };
const si = (c, t) => c ? ok(t) : mal(t);

const llamadas = [];
const falsa = { rpc: async (fn, args) => {
  llamadas.push({ fn, args });
  if (fn === 'four_start') return { data: { ok: true, run: '11111111-2222-3333-4444-555555555555', tier: 1 }, error: null };
  if (fn === 'four_station') return { data: { ok: true, station: args.p_station, score: args.p_score, status: 'running' }, error: null };
  if (fn === 'four_purge') return { data: 0, error: null };
  if (fn === 'four_nickname') return { data: { ok: false, error: 'format' }, error: null };
  return { data: null, error: 'x' };
} };

delete process.env.FOUR_SECRET;
const { app, usarBase } = require('./server.js');
const srv = http.createServer(app).listen(0);
const port = srv.address().port;
function post(path, body, ip) {
  return new Promise((r) => { const d = JSON.stringify(body);
    const q = http.request({ port, path, method: 'POST', headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(d), 'X-Forwarded-For': ip || '1.1.1.1', Origin: 'https://hooporia.mobi' } },
      (s) => { let t = ''; s.on('data', (c) => t += c); s.on('end', () => r({ status: s.statusCode, body: JSON.parse(t || '{}'), cors: s.headers['access-control-allow-origin'] })); });
    q.end(d); });
}
(async () => {
  console.log('THE FOUR · Tier 1 routes');
  usarBase(falsa);
  let r = await post('/four/start', { device: 'd-abcdefghij12' });
  si(r.status === 503 && r.body.error === 'four-off', 'without FOUR_SECRET the arena is off (503), game plays unranked');
  process.env.FOUR_SECRET = 'x'.repeat(40);
  r = await post('/four/start', { device: 'bad id!' });
  si(r.status === 400, 'malformed device id refused');
  r = await post('/four/start', { device: 'd-abcdefghij12', client: '<script>THE FOUR</script>' });
  si(r.status === 200 && r.body.run && r.body.token && r.body.tier === 1, 'start returns run id + signed token, tier 1');
  si(r.cors === 'https://hooporia.mobi', 'answers hooporia.mobi (existing domain lock)');
  const st = llamadas.filter((x) => x.fn === 'four_start').pop().args;
  si(st.p_device_hash.length === 64 && !st.p_device_hash.includes('abcdefghij'), 'raw device id never sent to the database (keyed hash)');
  si(st.p_client === null, 'no client label is stored, whatever the browser sends');
  si(st.p_ip_hash === null, 'no network-address code is stored');
  await new Promise((q) => setTimeout(q, 50));
  si(llamadas.filter((x) => x.fn === 'four_purge').length === 1 && llamadas.find((x) => x.fn === 'four_purge').args.p_days === 90, 'old championship records are purged after 90 days, checked at most hourly');
  const run = r.body.run, token = r.body.token;
  r = await post('/four/station', { run, token, device: 'd-abcdefghij12', station: 1, score: 21 });
  si(r.status === 200 && r.body.ok, 'station with valid token reaches the database');
  r = await post('/four/station', { run, token, device: 'd-OTHERDEVICE1', station: 1, score: 21 });
  si(r.status === 403, 'same run from another device refused (token bound to device)');
  r = await post('/four/station', { run, token: token.slice(0, -1) + 'x', device: 'd-abcdefghij12', station: 1, score: 21 });
  si(r.status === 403, 'forged token refused');
  r = await post('/four/station', { run, token, device: 'd-abcdefghij12', station: 5, score: 21 });
  si(r.status === 400, 'station outside 1-4 refused');
  r = await post('/four/station', { run, token, device: 'd-abcdefghij12', station: 2, score: 2.5 });
  si(r.status === 400, 'non-whole score refused');
  r = await post('/four/nickname', { run, token, device: 'd-abcdefghij12', nickname: 'Ana' });
  si(r.status === 410 && r.body.error === 'gone', 'name route is closed (410)');
  si(!llamadas.some(x => x.fn === 'four_nickname'), 'name route never reaches the database');
  let n429 = 0; for (let i = 0; i < 45; i++) { const x = await post('/four/start', { device: 'd-abcdefghij12' }, '9.9.9.9'); if (x.status === 429) n429++; }
  si(n429 > 0, 'per-address handbrake (more than 40 a minute)');
  r = await new Promise((res) => http.get({ port, path: '/four/estado' }, (s) => { let t = ''; s.on('data', (c) => t += c); s.on('end', () => res(JSON.parse(t))); }));
  si(r.on === true && r.tier === 1, 'status route reports arena on');
  srv.close();
  console.log(fallos ? '\n' + fallos + ' FAILED' : '\nall passed');
  process.exit(fallos ? 1 : 0);
})();
