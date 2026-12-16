'use strict';
/* ═════════════════════════════════════════════════════════════════
   THE FOUR · TIER 1 · PUBLIC ARENA — the server side (practice rankings)

   Three routes, all POST, all fire-and-forget for the game:
     POST /four/start      {device, client}                 -> {ok, run, token, tier:1}
     POST /four/station    {run, token, device, station, score}
     POST /four/nickname   CLOSED: always 410 (no names in public play)

   What this file does, and only this:
   - turns the browser's random device id into a keyed hash (the raw id is
     never stored). The caller's address is never stored;
   - signs each run id so only the device that started a run can write to it;
   - a per-address handbrake (in memory);
   - hands everything else to the database functions four_start,
     four_station and four_nickname (sql/four_tier1.sql), where order,
     timing, duplicates, ceilings and the total are decided in one locked
     transaction.

   Off switch: without FOUR_SECRET (32+ characters) every route answers
   503 "four-off" and THE FOUR plays on, unranked. Nothing else in this
   server changes.
   ═════════════════════════════════════════════════════════════════ */
const crypto = require('crypto');

const LIMITE_POR_MINUTO = 40;
const VENTANA = new Map();

function secreto() {
  const s = (process.env.FOUR_SECRET || '').trim();
  return s.length >= 32 ? s : null;
}
function hmac(s, txt) { return crypto.createHmac('sha256', s).update(txt).digest('hex'); }
function hashDevice(s, device) { return hmac(s, 'four:device:' + device); }
/* Championship records are deleted after RETENCION_DIAS (sql/four_privacy.sql), checked at most once an hour. */
const RETENCION_DIAS = 90;
let ultimaPurga = 0;
function purgaPeriodica(base) {
  const ahora = Date.now(); if (ahora - ultimaPurga < 3600 * 1000) return;
  ultimaPurga = ahora;
  Promise.resolve(base.rpc('four_purge', { p_days: RETENCION_DIAS })).catch(() => {});
}
function firmar(s, run, dh) { return hmac(s, 'four:run:' + run + ':' + dh).slice(0, 43); }
function igual(a, b) {
  const x = Buffer.from(String(a || '')), y = Buffer.from(String(b || ''));
  return x.length === y.length && crypto.timingSafeEqual(x, y);
}
const DEVICE = /^[A-Za-z0-9_-]{8,80}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function demasiado(ip) {
  const ahora = Date.now(), v = VENTANA.get(ip) || { t: ahora, n: 0 };
  if (ahora - v.t > 60000) { v.t = ahora; v.n = 0; }
  v.n++; VENTANA.set(ip, v);
  if (VENTANA.size > 20000) VENTANA.clear();
  return v.n > LIMITE_POR_MINUTO;
}
function ipDe(req) {
  const f = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  return f || (req.socket && req.socket.remoteAddress) || '';
}

module.exports = function montar(app, getBase) {
  function previo(req, res) {
    const s = secreto(), base = getBase();
    if (!s || !base) { res.status(503).json({ ok: false, error: 'four-off' }); return null; }
    if (demasiado(ipDe(req))) { res.status(429).json({ ok: false, error: 'slow-down' }); return null; }
    const b = req.body || {};
    if (!DEVICE.test(String(b.device || ''))) { res.status(400).json({ ok: false, error: 'device' }); return null; }
    return { s, base, b, dh: hashDevice(s, String(b.device)) };
  }
  function delRun(c, res) {
    if (!UUID.test(String(c.b.run || '')) || !igual(c.b.token, firmar(c.s, c.b.run, c.dh))) {
      res.status(403).json({ ok: false, error: 'token' }); return false;
    }
    return true;
  }
  async function rpc(c, fn, args, res) {
    try {
      const { data, error } = await c.base.rpc(fn, args);
      if (error || !data) return res.status(500).json({ ok: false, error: 'base' });
      return res.status(data.ok ? 200 : 409).json(data);
    } catch (e) { return res.status(500).json({ ok: false, error: 'base' }); }
  }

  app.post('/four/start', async (req, res) => {
    const c = previo(req, res); if (!c) return;
    try {
      /* Data minimization (Dec 2026): no network-address code and no client label are stored.
         The address is used only in memory, to slow down rapid repeat requests. */
      const { data, error } = await c.base.rpc('four_start', { p_device_hash: c.dh, p_ip_hash: null, p_client: null });
      if (error || !data) return res.status(500).json({ ok: false, error: 'base' });
      if (!data.ok) return res.status(409).json(data);
      purgaPeriodica(c.base);
      return res.json({ ok: true, run: data.run, token: firmar(c.s, data.run, c.dh), tier: 1 });
    } catch (e) { return res.status(500).json({ ok: false, error: 'base' }); }
  });

  app.post('/four/station', async (req, res) => {
    const c = previo(req, res); if (!c || !delRun(c, res)) return;
    const st = Number(c.b.station), sc = Number(c.b.score);
    if (!Number.isInteger(st) || st < 1 || st > 4 || !Number.isInteger(sc) || sc < 0 || sc > 100000)
      return res.status(400).json({ ok: false, error: 'value' });
    return rpc(c, 'four_station', { p_run: c.b.run, p_device_hash: c.dh, p_station: st, p_score: sc }, res);
  });

  /* Names are not collected in public play: the route is closed. (The database function and the
     admin "Remove name" tool stay, so any name already stored can still be removed.) */
  app.post('/four/nickname', (req, res) => res.status(410).json({ ok: false, error: 'gone' }));

  app.get('/four/estado', (req, res) => res.json({ ok: true, on: !!(secreto() && getBase()), tier: 1 }));
};
module.exports.internos = { hashDevice, firmar, LIMITE_POR_MINUTO };
