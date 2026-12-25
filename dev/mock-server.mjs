/* =====================================================================
 * Smile Food — local mock server (for development & testing only)
 * ---------------------------------------------------------------------
 * Serves the static site AND a small in-memory imitation of the parts of
 * Supabase the site uses (Auth + PostgREST tables + RPC functions), so the
 * customer site and the admin dashboard can be tested end-to-end on this
 * machine without a real Supabase project.
 *
 *   node dev/mock-server.mjs            -> http://localhost:54321
 *   PORT=6000 node dev/mock-server.mjs
 *   MOCK_STATIC_ONLY=1 PORT=54322 node dev/mock-server.mjs
 *        -> serves the real site with an EMPTY config.js, i.e. offline/WhatsApp mode
 *           (the on-disk config.js is ignored, so this never touches the live database)
 *
 * Admin login: admin@smilefood.test / smilefood123
 * Data resets every time the server restarts.
 * ===================================================================== */
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');
const PORT = Number(process.env.PORT || 54321);
const STATIC_ONLY = process.env.MOCK_STATIC_ONLY === '1'; // serve an empty config.js -> offline mode
const ANON_KEY = 'mock-anon-key';
const ADMIN_EMAIL = 'admin@smilefood.test';
const ADMIN_PASS = 'smilefood123';
const ADMIN_ID = '00000000-0000-4000-8000-000000000001';

const SEED = JSON.parse(fs.readFileSync(path.join(__dirname, 'mock', 'seed.json'), 'utf8'));

/* ---------------- in-memory database ---------------- */
let db, sessions, refreshTokens, seq;
function resetDb() {
  db = {
    labels: structuredClone(SEED.labels),
    categories: structuredClone(SEED.categories),
    menu_groups: structuredClone(SEED.menu_groups),
    menu_items: structuredClone(SEED.menu_items),
    supplements: structuredClone(SEED.supplements),
    delivery_zones: structuredClone(SEED.delivery_zones),
    restaurant_settings: Array.isArray(SEED.restaurant_settings) ? structuredClone(SEED.restaurant_settings) : [structuredClone(SEED.restaurant_settings)],
    orders: [],
    order_items: [],
    customer_messages: [],
    api_rate_limits: []
  };
  sessions = new Map();
  refreshTokens = new Map();
  seq = 0;
}
resetDb();

const TABLES = ['labels', 'categories', 'menu_groups', 'menu_items', 'supplements', 'delivery_zones', 'restaurant_settings', 'orders', 'order_items'];

/* ---------------- http helpers ---------------- */
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PATCH, PUT, DELETE, OPTIONS, HEAD',
  'Access-Control-Allow-Headers': 'apikey, authorization, content-type, prefer, accept, range, x-client-info',
  'Access-Control-Expose-Headers': 'Content-Range, Content-Length'
};
function send(res, status, body, extra) {
  const headers = Object.assign({}, CORS, extra || {});
  let payload = body;
  const isJson = (typeof body === 'object' && body !== null && !Buffer.isBuffer(body)) || typeof body === 'boolean' || typeof body === 'number';
  if (isJson) {
    payload = JSON.stringify(body);
    if (!headers['Content-Type']) headers['Content-Type'] = 'application/json; charset=utf-8';
  }
  if (payload === undefined || payload === null) payload = '';
  res.writeHead(status, headers);
  res.end(payload);
}
function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (c) => { size += c.length; if (size > 2e6) { reject(new Error('too large')); req.destroy(); return; } chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
    req.on('error', reject);
  });
}
function pgError(res, code, message, status) {
  send(res, status || 400, { code: code || 'P0001', message, details: null, hint: null });
}
const nowISO = () => new Date().toISOString();
const normPhone = (raw) => String(raw == null ? '' : raw).replace(/[^0-9+]/g, '').replace(/^(\+|00)?213/, '0');

/* ---------------- auth ---------------- */
function newTokens(email) {
  const access = 'mock.' + crypto.randomBytes(18).toString('hex');
  const refresh = 'refresh.' + crypto.randomBytes(18).toString('hex');
  sessions.set(access, { id: ADMIN_ID, email });
  refreshTokens.set(refresh, { id: ADMIN_ID, email });
  return { access, refresh };
}
function userObj(email) {
  return { id: ADMIN_ID, aud: 'authenticated', role: 'authenticated', email, email_confirmed_at: nowISO(), app_metadata: { provider: 'email' }, user_metadata: {} };
}
function bearer(req) {
  const h = req.headers.authorization || '';
  const m = /^Bearer\s+(.+)$/i.exec(h);
  return m ? m[1].trim() : '';
}
function isAdminReq(req) { return sessions.has(bearer(req)); }

async function handleAuth(req, res, url) {
  const grant = url.searchParams.get('grant_type');
  if (url.pathname === '/auth/v1/token' && req.method === 'POST') {
    let body = {};
    try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
    if (grant === 'password') {
      const email = String(body.email || '').trim().toLowerCase();
      if (email !== ADMIN_EMAIL || body.password !== ADMIN_PASS) {
        return send(res, 400, { error: 'invalid_grant', error_description: 'Invalid login credentials', msg: 'Invalid login credentials' });
      }
      const tk = newTokens(ADMIN_EMAIL);
      return send(res, 200, { access_token: tk.access, token_type: 'bearer', expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: tk.refresh, user: userObj(ADMIN_EMAIL) });
    }
    if (grant === 'refresh_token') {
      const rec = refreshTokens.get(body.refresh_token);
      if (!rec) return send(res, 400, { error: 'invalid_grant', error_description: 'Invalid Refresh Token', msg: 'Invalid Refresh Token' });
      refreshTokens.delete(body.refresh_token);
      const tk = newTokens(rec.email);
      return send(res, 200, { access_token: tk.access, token_type: 'bearer', expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: tk.refresh, user: userObj(rec.email) });
    }
    return send(res, 400, { error: 'unsupported_grant_type', msg: 'Unsupported grant type' });
  }
  if (url.pathname === '/auth/v1/logout' && req.method === 'POST') {
    const t = bearer(req);
    if (sessions.has(t)) sessions.delete(t);
    return send(res, 204, '');
  }
  if (url.pathname === '/auth/v1/user' && req.method === 'GET') {
    const s = sessions.get(bearer(req));
    if (!s) return send(res, 401, { msg: 'invalid claim: missing sub claim' });
    return send(res, 200, userObj(s.email));
  }
  return send(res, 404, { msg: 'not found' });
}

/* ---------------- RPC functions ---------------- */
function rpcIsAdmin(req, res) {
  return send(res, 200, isAdminReq(req));
}

function failCode(code) {
  const e = new Error(code);
  e.code = code;
  throw e;
}
const pgErrCode = (res, e) => pgError(res, 'P0001', String(e && e.code || 'BAD_REQUEST'));

function newTrackToken() { return crypto.randomBytes(32).toString('hex'); }
function normUuid(v) {
  const s = String(v == null ? '' : v).trim().toLowerCase();
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(s) ? s : null;
}
// Same best-effort client IP as public.request_ip().
function requestIp(req) {
  const xff = String(req.headers['x-forwarded-for'] || '').trim();
  if (xff) { const last = xff.split(',').pop().trim(); if (last) return last; }
  const v = String(req.headers['cf-connecting-ip'] || req.headers['x-real-ip'] || '').trim();
  return v || 'unknown';
}
// Same fixed-window buckets as public.rate_limit_hit().
function rateLimitHit(req, bucket, max, windowSecs) {
  const now = Date.now();
  const cutoff = now - windowSecs * 1000;
  let rec = db.api_rate_limits.find((x) => x.bucket === bucket);
  if (!rec) { rec = { bucket, window_start: now, count: 0, expires_at: now }; db.api_rate_limits.push(rec); }
  if (rec.window_start <= cutoff) { rec.window_start = now; rec.count = 0; }
  rec.count += 1;
  rec.expires_at = now + windowSecs * 1000;
  if (rec.count > max) failCode('RATE_LIMITED');
  if (Math.random() < 0.02) db.api_rate_limits = db.api_rate_limits.filter((x) => x.expires_at > now - 3600 * 1000);
}

// 3-day trash purge (same rule as public.purge_trash()).
function purgeTrash() {
  const cutoff = Date.now() - 3 * 24 * 3600 * 1000;
  const gone = new Set(db.orders.filter((o) => o.deleted_at && new Date(o.deleted_at).getTime() < cutoff).map((o) => o.id));
  if (gone.size) {
    db.orders = db.orders.filter((o) => !gone.has(o.id));
    db.order_items = db.order_items.filter((i) => !gone.has(i.order_id));
  }
  return gone.size;
}

// Server-side pricing (same rules as public.price_order_items()).
function priceItems(items) {
  if (!Array.isArray(items) || !items.length) failCode('EMPTY');
  if (items.length > 60) failCode('BAD_REQUEST');
  const lines = [];
  let subtotal = 0;
  for (const ln of items) {
    if (!ln || typeof ln !== 'object' || Array.isArray(ln)) failCode('BAD_REQUEST');
    const variant = ln.variant == null ? 0 : Number(ln.variant);
    const qty = ln.qty == null ? 0 : Number(ln.qty);
    if (!Number.isInteger(variant)) failCode('BAD_REQUEST');
    if (!Number.isInteger(qty) || qty < 1 || qty > 99) failCode('QTY');
    const item = db.menu_items.find((i) => i.id === ln.item_id);
    const cat = item && db.categories.find((c) => c.id === item.category_id);
    if (!item || !cat || cat.is_visible === false || item.is_visible === false) failCode('ITEM_NOT_FOUND');
    if (item.is_available === false) failCode('ITEM_UNAVAILABLE');
    const prices = Array.isArray(item.prices) ? item.prices : [];
    if (variant < 0 || variant >= prices.length) failCode('BAD_REQUEST');
    const base = Number(prices[variant]);
    if (!isFinite(base) || base < 0) failCode('BAD_REQUEST');
    let unit = base;
    const supsOut = [];
    const supIds = ln.supplements == null ? [] : ln.supplements;
    if (!Array.isArray(supIds) || supIds.length > 20) failCode('BAD_REQUEST');
    for (const sid of supIds) {
      const s = db.supplements.find((x) => x.id === sid && x.category_id === item.category_id && x.is_available !== false);
      if (!s) failCode('SUPPLEMENT_NOT_FOUND');
      const sp = Array.isArray(s.prices) && s.prices.length ? s.prices : [0];
      const spPrice = Number(sp[Math.min(variant, sp.length - 1)]);
      if (!isFinite(spPrice) || spPrice < 0) failCode('BAD_REQUEST');
      unit += spPrice;
      supsOut.push({ id: s.id, name: s.name, price: spPrice });
    }
    let label = null;
    if (prices.length > 1) {
      const g = db.menu_groups.find((x) => x.id === item.group_id);
      const cols = g && Array.isArray(g.columns) ? g.columns : [];
      label = String(cols[variant] == null ? '' : cols[variant]).trim() || null;
    }
    const lineTotal = unit * qty;
    subtotal += lineTotal;
    lines.push({ item_id: item.id, variant, position: lines.length, name: structuredClone(item.name), size_label: label, base_price: base, supplements: supsOut, unit_price: unit, qty, line_total: lineTotal });
  }
  return { lines, subtotal };
}
function replaceOrderLines(orderId, lines) {
  db.order_items = db.order_items.filter((i) => i.order_id !== orderId);
  lines.forEach((l) => db.order_items.push({
    id: crypto.randomUUID(), order_id: orderId, item_id: l.item_id, variant: l.variant, position: l.position,
    name: l.name, size_label: l.size_label, base_price: l.base_price, supplements: l.supplements,
    unit_price: l.unit_price, qty: l.qty, line_total: l.line_total
  }));
}
function parseLatLng(p) {
  let lat = null, lng = null;
  if (p && p.location && typeof p.location === 'object') {
    lat = Number(p.location.lat); lng = Number(p.location.lng);
  }
  if (lat == null || !isFinite(lat) || lat < -90 || lat > 90) lat = null;
  if (lng == null || !isFinite(lng) || lng < -180 || lng > 180) lng = null;
  if (lat == null || lng == null) { lat = null; lng = null; }
  return { lat, lng };
}

function orderNumber() {
  const fmt = new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Algiers', year: '2-digit', month: '2-digit', day: '2-digit' });
  const parts = {};
  fmt.formatToParts(new Date()).forEach((p) => { parts[p.type] = p.value; });
  seq += 1;
  return 'SF-' + parts.year + parts.month + parts.day + '-' + String(seq).padStart(4, '0');
}

const placedResult = (o) => ({
  id: o.id, order_number: o.order_number, status: o.status, subtotal: o.subtotal,
  delivery_fee: o.delivery_fee, total: o.total, created_at: o.created_at, track_token: o.track_token
});

async function rpcPlaceOrder(req, res) {
  try {
    let body = {};
    try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) { failCode('BAD_REQUEST'); }
    const p = (body && typeof body === 'object' && body.p && typeof body.p === 'object') ? body.p : null;
    if (!p || typeof p !== 'object' || Array.isArray(p)) failCode('BAD_REQUEST');
    // honeypot: real customers never fill this hidden field
    if (String(p.hp == null ? '' : p.hp) !== '') failCode('BAD_REQUEST');
    // idempotency key
    const clientRef = normUuid(p.client_ref);
    const byRef = () => clientRef ? db.orders.find((o) => o.client_ref === clientRef && !o.deleted_at) : null;
    if (byRef()) return send(res, 200, placedResult(byRef()));

    purgeTrash();
    rateLimitHit(req, 'order:ip:' + requestIp(req), 12, 600);
    const st = db.restaurant_settings[0];
    if (!st || st.ordering_enabled === false) failCode('ORDERING_CLOSED');
    const type = p.type == null ? 'delivery' : String(p.type);
    if (type !== 'delivery' && type !== 'pickup') failCode('BAD_REQUEST');
    const name = String(p.name == null ? '' : p.name).trim();
    if (name.length < 2 || name.length > 80) failCode('NAME');
    const phone = normPhone(p.phone);
    if (!/^0[567][0-9]{8}$/.test(phone)) failCode('PHONE');

    rateLimitHit(req, 'order:phone-burst:' + phone, 1, 20);
    rateLimitHit(req, 'order:phone:' + phone, 5, 600);
    const active = db.orders.filter((o) => !o.deleted_at && o.customer_phone === phone && ['pending', 'approved', 'preparing', 'out_for_delivery'].includes(o.status)).length;
    if (active >= 3) failCode('TOO_MANY_ORDERS');
    const cutoff = Date.now() - 24 * 3600 * 1000;
    const rejected = db.orders.filter((o) => !o.deleted_at && o.customer_phone === phone && o.status === 'rejected' && new Date(o.created_at).getTime() > cutoff).length;
    if (rejected >= 4) failCode('ORDER_BLOCKED');

    const notes = String(p.notes == null ? '' : p.notes).trim() || null;
    if (notes && notes.length > 500) failCode('NOTES');
    let language = String(p.language == null ? 'en' : p.language);
    if (!['en', 'fr', 'ar'].includes(language)) language = 'en';
    let address = null, lat = null, lng = null, zone = null, fee = 0;
    if (type === 'delivery') {
      address = String(p.address == null ? '' : p.address).trim() || null;
      if (address && address.length > 300) failCode('ADDRESS');
      ({ lat, lng } = parseLatLng(p));
      if (!address && lat == null) failCode('ADDRESS');
      zone = db.delivery_zones.find((z) => z.id === p.zone_id && z.is_active !== false);
      if (!zone) failCode('ZONE');
      fee = Number(zone.fee) || 0;
    }
    const { lines, subtotal } = priceItems(p.items);
    const total = subtotal + fee;
    const now = nowISO();
    const orderId = crypto.randomUUID();
    const number = orderNumber();
    const token = newTrackToken();
    const order = {
      id: orderId, order_number: number, status: 'pending', type, customer_name: name, customer_phone: phone,
      address, location_lat: lat, location_lng: lng, zone_id: zone ? zone.id : null, zone_name: zone ? structuredClone(zone.name) : null,
      delivery_fee: fee, subtotal, total, notes, language, status_note: null, created_at: now, updated_at: now,
      approved_at: null, preparing_at: null, out_for_delivery_at: null, delivered_at: null, rejected_at: null,
      track_token: token, client_ref: clientRef, deleted_at: null, edited_at: null, edit_count: 0
    };
    db.orders.push(order);
    replaceOrderLines(orderId, lines);
    return send(res, 200, { id: orderId, order_number: number, status: 'pending', subtotal, delivery_fee: fee, total, created_at: now, track_token: token });
  } catch (e) { if (e && e.code) return pgErrCode(res, e); throw e; }
}

async function rpcTrackOrder(req, res) {
  try {
    let body = {};
    try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
    rateLimitHit(req, 'track:ip:' + requestIp(req), 40, 60);
    const token = String(body.p_token == null ? '' : body.p_token).trim().toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(token)) return send(res, 200, null);
    rateLimitHit(req, 'track:tok:' + token, 30, 60);
    if (Math.random() < 0.05) purgeTrash();
    const o = db.orders.find((x) => x.track_token === token && !x.deleted_at);
    if (!o) return send(res, 200, null);
    const items = db.order_items.filter((i) => i.order_id === o.id).sort((a, b) => (a.position || 0) - (b.position || 0)).map((i) => ({
      item_id: i.item_id, variant: i.variant || 0, name: i.name, size_label: i.size_label, supplements: i.supplements,
      qty: i.qty, unit_price: i.unit_price, line_total: i.line_total
    }));
    return send(res, 200, {
      order_number: o.order_number, status: o.status, type: o.type, customer_name: o.customer_name, address: o.address,
      zone_id: o.zone_id, zone_name: o.zone_name, delivery_fee: o.delivery_fee, subtotal: o.subtotal, total: o.total, notes: o.notes,
      status_note: o.status_note, created_at: o.created_at, updated_at: o.updated_at, edited_at: o.edited_at || null, edit_count: o.edit_count || 0,
      approved_at: o.approved_at, preparing_at: o.preparing_at, out_for_delivery_at: o.out_for_delivery_at,
      delivered_at: o.delivered_at, rejected_at: o.rejected_at,
      can_edit: ['pending', 'approved', 'preparing'].includes(o.status), items
    });
  } catch (e) { if (e && e.code) return pgErrCode(res, e); throw e; }
}

async function rpcEditOrder(req, res) {
  try {
    let body = {};
    try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) { failCode('BAD_REQUEST'); }
    rateLimitHit(req, 'edit:ip:' + requestIp(req), 20, 600);
    const p = body.p;
    if (!p || typeof p !== 'object' || Array.isArray(p)) failCode('BAD_REQUEST');
    const token = String(body.p_token == null ? '' : body.p_token).trim().toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(token)) failCode('NOT_FOUND');
    rateLimitHit(req, 'edit:tok:' + token, 15, 600);
    const o = db.orders.find((x) => x.track_token === token && !x.deleted_at);
    if (!o) failCode('NOT_FOUND');
    if (!['pending', 'approved', 'preparing'].includes(o.status)) failCode('NOT_EDITABLE');
    const notes = String(p.notes == null ? '' : p.notes).trim() || null;
    if (notes && notes.length > 500) failCode('NOTES');
    let address = null, lat = null, lng = null, zone = null, fee = 0;
    if (o.type === 'delivery') {
      address = String(p.address == null ? '' : p.address).trim() || null;
      if (address && address.length > 300) failCode('ADDRESS');
      ({ lat, lng } = parseLatLng(p));
      if (address == null) address = o.address;
      if (lat == null) { lat = o.location_lat; lng = o.location_lng; }
      if (address == null && lat == null) failCode('ADDRESS');
      const zid = String(p.zone_id == null ? '' : p.zone_id) || o.zone_id;
      zone = db.delivery_zones.find((z) => z.id === zid && z.is_active !== false);
      if (!zone) failCode('ZONE');
      fee = Number(zone.fee) || 0;
    }
    const { lines, subtotal } = priceItems(p.items);
    const total = subtotal + fee;
    const now = nowISO();
    Object.assign(o, {
      address, location_lat: lat, location_lng: lng, zone_id: zone ? zone.id : null, zone_name: zone ? structuredClone(zone.name) : null,
      delivery_fee: fee, subtotal, total, notes, edited_at: now, edit_count: (o.edit_count || 0) + 1, updated_at: now
    });
    replaceOrderLines(o.id, lines);
    return send(res, 200, { order_number: o.order_number, status: o.status, subtotal: o.subtotal, delivery_fee: o.delivery_fee, total: o.total, notes: o.notes, edited_at: o.edited_at, edit_count: o.edit_count, can_edit: true });
  } catch (e) { if (e && e.code) return pgErrCode(res, e); throw e; }
}

async function rpcUpdateOrderStatus(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
  const o = db.orders.find((x) => x.id === body.p_order_id);
  if (!o) return pgError(res, 'P0001', 'NOT_FOUND', 400);
  const s = String(body.p_status || '');
  const ok = (o.status === 'pending' && (s === 'approved' || s === 'rejected')) ||
    (o.status === 'approved' && (s === 'preparing' || s === 'rejected')) ||
    (o.status === 'preparing' && (s === 'rejected' || (s === 'out_for_delivery' && o.type === 'delivery') || (s === 'delivered' && o.type === 'pickup'))) ||
    (o.status === 'out_for_delivery' && s === 'delivered');
  if (!ok) return pgError(res, 'P0001', 'BAD_TRANSITION', 400);
  const now = nowISO();
  o.status = s; o.updated_at = now;
  o[s + '_at'] = now;
  o.status_note = s === 'rejected' ? (String(body.p_note == null ? '' : body.p_note).trim().slice(0, 300) || null) : null;
  return send(res, 200, { id: o.id, status: o.status, updated_at: now });
}

async function rpcDeleteOrders(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) { return pgError(res, 'P0001', 'BAD_REQUEST', 400); }
  purgeTrash();
  const active = (o) => ['pending', 'approved', 'preparing', 'out_for_delivery'].includes(o.status);
  let match;
  if (Array.isArray(body.p_ids)) {
    const ids = new Set(body.p_ids.map(String));
    match = (o) => ids.has(o.id);
  } else if (body.p_all === true) {
    match = () => true;
  } else if (body.p_since) {
    const since = new Date(body.p_since).getTime();
    if (!isFinite(since)) return pgError(res, 'P0001', 'BAD_REQUEST', 400);
    match = (o) => new Date(o.created_at).getTime() >= since;
  } else {
    return pgError(res, 'P0001', 'BAD_REQUEST', 400);
  }
  const targets = db.orders.filter((o) => !o.deleted_at && match(o));
  if (body.p_preview === true) {
    return send(res, 200, { count: targets.length, active: targets.filter(active).length });
  }
  const now = nowISO();
  targets.forEach((o) => { o.deleted_at = now; o.updated_at = now; });
  return send(res, 200, { deleted: targets.length });
}

async function rpcTrashList(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  purgeTrash();
  const orders = db.orders.filter((o) => o.deleted_at)
    .sort((a, b) => String(b.deleted_at).localeCompare(String(a.deleted_at)))
    .map((o) => Object.assign({}, o, {
      order_items: db.order_items.filter((i) => i.order_id === o.id).sort((x, y) => (x.position || 0) - (y.position || 0))
    }));
  return send(res, 200, { orders, retention_days: 3 });
}

async function rpcTrashRestore(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
  const ids = new Set(Array.isArray(body.p_ids) ? body.p_ids.map(String) : []);
  purgeTrash();
  const now = nowISO();
  let n = 0;
  db.orders.forEach((o) => { if (o.deleted_at && ids.has(o.id)) { o.deleted_at = null; o.updated_at = now; o.client_ref = null; n += 1; } });
  return send(res, 200, { restored: n });
}

async function rpcTrashDelete(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
  const ids = new Set(Array.isArray(body.p_ids) ? body.p_ids.map(String) : []);
  purgeTrash();
  const gone = new Set(db.orders.filter((o) => o.deleted_at && ids.has(o.id)).map((o) => o.id));
  db.orders = db.orders.filter((o) => !gone.has(o.id));
  db.order_items = db.order_items.filter((i) => !gone.has(i.order_id));
  return send(res, 200, { deleted: gone.size });
}

async function rpcTrashEmpty(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  purgeTrash();
  const gone = new Set(db.orders.filter((o) => o.deleted_at).map((o) => o.id));
  db.orders = db.orders.filter((o) => !gone.has(o.id));
  db.order_items = db.order_items.filter((i) => !gone.has(i.order_id));
  return send(res, 200, { deleted: gone.size });
}

/* ---------------- customer announcements / area messages ---------------- */
// Mirrors supabase/customer-messages.sql (table public.customer_messages + RPCs).
const MSG_WINDOW_MS = 30 * 24 * 3600 * 1000;
function msgCreatedMs(m) { return new Date(m.created_at).getTime(); }
function msgPublic(m) {
  const c = msgCreatedMs(m);
  return {
    id: m.id, kind: m.kind, title: m.title, body: m.body,
    center_lat: m.center_lat, center_lng: m.center_lng,
    area_km2: m.area_km2, radius_m: m.radius_m,
    created_ms: c, expires_ms: c + MSG_WINDOW_MS
  };
}
async function rpcCustomerMessagesFeed(req, res) {
  const now = Date.now();
  const messages = db.customer_messages
    .filter((m) => m.active && msgCreatedMs(m) > now - MSG_WINDOW_MS)
    .sort((a, b) => msgCreatedMs(b) - msgCreatedMs(a))
    .slice(0, 50)
    .map(msgPublic);
  return send(res, 200, { now_ms: now, messages });
}
async function rpcAdminMessagesList(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  const messages = db.customer_messages.slice()
    .sort((a, b) => msgCreatedMs(b) - msgCreatedMs(a))
    .slice(0, 100)
    .map((m) => Object.assign(msgPublic(m), { active: m.active !== false }));
  return send(res, 200, { now_ms: Date.now(), messages });
}
async function rpcAdminMessageCreate(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
  const kind = String(body.p_kind == null ? '' : body.p_kind).trim().toLowerCase();
  const text = String(body.p_body == null ? '' : body.p_body).trim();
  const title = body.p_title == null ? null : (String(body.p_title).trim() || null);
  if (kind !== 'announcement' && kind !== 'geo') return pgError(res, 'P0001', 'BAD_REQUEST', 400);
  if (text.length < 1 || text.length > 500) return pgError(res, 'P0001', 'BAD_BODY', 400);
  if (title !== null && title.length > 80) return pgError(res, 'P0001', 'BAD_TITLE', 400);
  let lat = null, lng = null, area = null, radius = null;
  if (kind === 'geo') {
    if (body.p_lat == null || body.p_lng == null) return pgError(res, 'P0001', 'BAD_LOCATION', 400);
    lat = Number(body.p_lat); lng = Number(body.p_lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      return pgError(res, 'P0001', 'BAD_LOCATION', 400);
    }
    area = body.p_area_km2 == null ? 1 : Number(body.p_area_km2);
    if (!Number.isFinite(area) || area < 0.01 || area > 100) return pgError(res, 'P0001', 'BAD_AREA', 400);
    radius = Math.round(Math.sqrt(area / Math.PI) * 1000 * 10) / 10;
  }
  const row = {
    id: crypto.randomUUID(), kind, title, body: text, active: true,
    center_lat: lat, center_lng: lng, area_km2: area, radius_m: radius,
    created_at: nowISO()
  };
  db.customer_messages.push(row);
  return send(res, 200, Object.assign(msgPublic(row), { active: true }));
}
async function rpcAdminMessageSetActive(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
  const row = db.customer_messages.find((m) => m.id === String(body.p_id || ''));
  if (!row) return pgError(res, 'P0001', 'NOT_FOUND', 400);
  row.active = body.p_active === true;
  return send(res, 200, Object.assign(msgPublic(row), { active: row.active }));
}
async function rpcAdminMessageDelete(req, res) {
  if (!isAdminReq(req)) return pgError(res, 'P0001', 'FORBIDDEN', 400);
  let body = {};
  try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) {}
  const id = String(body.p_id || '');
  const i = db.customer_messages.findIndex((m) => m.id === id);
  if (i < 0) return pgError(res, 'P0001', 'NOT_FOUND', 400);
  db.customer_messages.splice(i, 1);
  return send(res, 200, { deleted: 1 });
}

/* ---------------- REST tables ---------------- */
function visibleRows(table, admin) {
  const rows = db[table] || [];
  if (admin) return rows;
  switch (table) {
    case 'labels': case 'restaurant_settings': return rows;
    case 'categories': return rows.filter((c) => c.is_visible !== false);
    case 'menu_groups': return rows.filter((g) => { const c = db.categories.find((x) => x.id === g.category_id); return c && c.is_visible !== false; });
    case 'menu_items': return rows.filter((i) => { const c = db.categories.find((x) => x.id === i.category_id); return i.is_visible !== false && c && c.is_visible !== false; });
    case 'supplements': return rows.filter((s) => { const c = db.categories.find((x) => x.id === s.category_id); return c && c.is_visible !== false; });
    case 'delivery_zones': return rows.filter((z) => z.is_active !== false);
    default: return [];
  }
}
function matchesFilters(row, params) {
  for (const [k, v] of params.entries()) {
    if (['select', 'order', 'limit', 'offset', 'columns'].includes(k)) continue;
    if (v === 'is.null') { if (row[k] != null) return false; }
    else if (v.startsWith('eq.')) { if (String(row[k] == null ? '' : row[k]) !== v.slice(3)) return false; }
    else if (v.startsWith('neq.')) { if (String(row[k] == null ? '' : row[k]) === v.slice(4)) return false; }
  }
  return true;
}
const DEFAULTS = {
  categories: () => ({ id: crypto.randomUUID(), position: 0, emoji: '🍽', name: null, note: null, is_visible: true, sides_label: false, created_at: nowISO() }),
  menu_groups: () => ({ id: crypto.randomUUID(), position: 0, title: null, columns: [''], created_at: nowISO() }),
  menu_items: () => ({ id: crypto.randomUUID(), position: 0, ingredients: [], prices: [0], is_available: true, is_visible: true, created_at: nowISO() }),
  supplements: () => ({ id: crypto.randomUUID(), position: 0, prices: [0], is_available: true }),
  delivery_zones: () => ({ position: 0, fee: 0, is_active: true }),
  labels: () => ({ position: 0 }),
  restaurant_settings: () => ({}),
  orders: () => ({ id: crypto.randomUUID(), created_at: nowISO(), updated_at: nowISO() }),
  order_items: () => ({ id: crypto.randomUUID() })
};
function sortRows(rows, order) {
  if (!order) return rows;
  const specs = order.split(',').map((s) => { const [col, dir] = s.split('.'); return { col, desc: dir === 'desc' }; });
  return rows.slice().sort((a, b) => {
    for (const sp of specs) {
      const av = a[sp.col], bv = b[sp.col];
      let r = 0;
      if (av == null && bv == null) r = 0; else if (av == null) r = -1; else if (bv == null) r = 1;
      else if (typeof av === 'number' && typeof bv === 'number') r = av - bv; else r = String(av).localeCompare(String(bv));
      if (r) return sp.desc ? -r : r;
    }
    return 0;
  });
}
function hydrate(table, row, select) {
  if (table === 'orders' && select && /order_items\(/.test(select)) {
    return Object.assign({}, row, { order_items: db.order_items.filter((i) => i.order_id === row.id) });
  }
  return row;
}

async function handleRest(req, res, url) {
  const parts = url.pathname.split('/').filter(Boolean); // ['rest','v1', ...]
  if (parts[2] === 'rpc') {
    const fn = parts[3];
    if (fn === 'is_admin') return rpcIsAdmin(req, res);
    if (fn === 'place_order') return rpcPlaceOrder(req, res);
    if (fn === 'track_order') return rpcTrackOrder(req, res);
    if (fn === 'update_order_status') return rpcUpdateOrderStatus(req, res);
    if (fn === 'delete_orders') return rpcDeleteOrders(req, res);
    if (fn === 'edit_order') return rpcEditOrder(req, res);
    if (fn === 'trash_list') return rpcTrashList(req, res);
    if (fn === 'trash_restore') return rpcTrashRestore(req, res);
    if (fn === 'trash_delete') return rpcTrashDelete(req, res);
    if (fn === 'trash_empty') return rpcTrashEmpty(req, res);
    if (fn === 'customer_messages_feed') return rpcCustomerMessagesFeed(req, res);
    if (fn === 'admin_messages_list') return rpcAdminMessagesList(req, res);
    if (fn === 'admin_message_create') return rpcAdminMessageCreate(req, res);
    if (fn === 'admin_message_set_active') return rpcAdminMessageSetActive(req, res);
    if (fn === 'admin_message_delete') return rpcAdminMessageDelete(req, res);
    return pgError(res, 'PGRST202', 'Could not find the function ' + fn, 404);
  }
  const table = parts[2];
  if (!TABLES.includes(table)) return pgError(res, 'PGRST205', 'Could not find the table public.' + table, 404);
  const admin = isAdminReq(req);
  const method = req.method;

  if (method === 'GET' || method === 'HEAD') {
    if ((table === 'orders' || table === 'order_items') && !admin) {
      return send(res, 403, { code: '42501', message: 'permission denied for table ' + table, details: null, hint: null });
    }
    let rows = visibleRows(table, admin).filter((r) => matchesFilters(r, url.searchParams));
    rows = sortRows(rows, url.searchParams.get('order'));
    const limit = Number(url.searchParams.get('limit'));
    if (Number.isFinite(limit) && limit > 0) rows = rows.slice(0, limit);
    const sel = url.searchParams.get('select') || '*';
    rows = rows.map((r) => hydrate(table, r, sel));
    return send(res, 200, rows, { 'Content-Range': '0-' + Math.max(rows.length - 1, 0) + '/' + rows.length });
  }

  if (method === 'POST') {
    let body;
    try { body = JSON.parse((await readBody(req)) || 'null'); } catch (e) { return pgError(res, 'PGRST102', 'Invalid JSON', 400); }
    if (!admin) return pgError(res, '42501', 'new row violates row-level security policy for table "' + table + '"', 403);
    const list = Array.isArray(body) ? body : [body];
    const inserted = [];
    for (const raw of list) {
      const row = Object.assign(DEFAULTS[table](), structuredClone(raw || {}));
      if (table === 'restaurant_settings') row.id = row.id || 1;
      if (table === 'categories' && (!row.name || typeof row.name !== 'object')) return pgError(res, '23502', 'null value in column "name" violates not-null constraint', 400);
      if (table === 'menu_items' && (!row.name || !Array.isArray(row.prices))) return pgError(res, '23502', 'null value in column violates not-null constraint', 400);
      db[table].push(row);
      inserted.push(row);
    }
    return send(res, 201, inserted);
  }

  if (method === 'PATCH') {
    let body;
    try { body = JSON.parse((await readBody(req)) || '{}'); } catch (e) { return pgError(res, 'PGRST102', 'Invalid JSON', 400); }
    if (!admin) return send(res, 200, []); // RLS: 0 rows updated
    const changed = [];
    for (const row of db[table]) {
      if (!matchesFilters(row, url.searchParams)) continue;
      Object.assign(row, structuredClone(body || {}));
      changed.push(row);
    }
    return send(res, 200, changed);
  }

  if (method === 'DELETE') {
    if (!admin) return send(res, 200, []);
    const removed = [];
    const keep = [];
    for (const row of db[table]) {
      if (matchesFilters(row, url.searchParams)) removed.push(row); else keep.push(row);
    }
    db[table] = keep;
    if (table === 'categories') {
      const ids = new Set(removed.map((c) => c.id));
      db.menu_groups = db.menu_groups.filter((g) => !ids.has(g.category_id));
      db.menu_items = db.menu_items.filter((i) => !ids.has(i.category_id));
      db.supplements = db.supplements.filter((s) => !ids.has(s.category_id));
    } else if (table === 'menu_groups') {
      const ids = new Set(removed.map((g) => g.id));
      db.menu_items = db.menu_items.filter((i) => !ids.has(i.group_id));
    } else if (table === 'menu_items') {
      const ids = new Set(removed.map((i) => i.id));
      db.order_items.forEach((oi) => { if (ids.has(oi.item_id)) oi.item_id = null; });
    }
    return send(res, 200, removed);
  }
  return send(res, 405, { message: 'Method not allowed' });
}

/* ---------------- static files ---------------- */
const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.webp': 'image/webp', '.txt': 'text/plain; charset=utf-8', '.md': 'text/plain; charset=utf-8' };

function serveStatic(req, res, url) {
  if (req.method !== 'GET' && req.method !== 'HEAD') return send(res, 405, 'Method not allowed');
  if (url.pathname === '/config.js') {
    // mock mode -> point at this local server; static-only mode -> empty config (offline behaviour)
    // either way, ignore the real on-disk config.js so local tests never touch the live database
    const cfg = STATIC_ONLY
      ? { SUPABASE_URL: '', SUPABASE_ANON_KEY: '' }
      : { SUPABASE_URL: 'http://' + (req.headers.host || ('localhost:' + PORT)), SUPABASE_ANON_KEY: ANON_KEY };
    const js = 'window.SMILEFOOD_CONFIG = ' + JSON.stringify(cfg) + ';\n';
    return send(res, 200, js, { 'Content-Type': MIME['.js'], 'Cache-Control': 'no-store' });
  }
  let rel = decodeURIComponent(url.pathname);
  if (rel === '/') rel = '/index.html';
  if (rel === '/admin' || rel === '/admin/') rel = '/admin/index.html';
  else if (/^\/[^/]+\/?$/.test(rel) && !path.extname(rel) && fs.existsSync(path.join(ROOT, rel, 'index.html'))) rel = rel.replace(/\/?$/, '/index.html');
  const file = path.normalize(path.join(ROOT, rel));
  if (!file.startsWith(ROOT + path.sep) && file !== ROOT) return send(res, 403, 'Forbidden');
  // do not serve the dev folder or sql files as static content (not needed by the site)
  fs.readFile(file, (err, fileBuf) => {
    if (err) return send(res, 404, 'Not found', { 'Content-Type': 'text/plain; charset=utf-8' });
    let buf = fileBuf;
    // index.html inlines its Supabase config (for first paint on the live site);
    // in mock/static-only mode swap it for this server's config just like /config.js.
    if (file === path.join(ROOT, 'index.html')) {
      const cfg = STATIC_ONLY
        ? { SUPABASE_URL: '', SUPABASE_ANON_KEY: '' }
        : { SUPABASE_URL: 'http://' + (req.headers.host || ('localhost:' + PORT)), SUPABASE_ANON_KEY: ANON_KEY };
      const html = buf.toString('utf8').replace(/window\.SMILEFOOD_CONFIG\s*=\s*\{[^;]*\};/, 'window.SMILEFOOD_CONFIG=' + JSON.stringify(cfg) + ';');
      buf = Buffer.from(html, 'utf8');
    }
    const ext = path.extname(file).toLowerCase();
    send(res, 200, buf, { 'Content-Type': MIME[ext] || 'application/octet-stream', 'Cache-Control': 'no-store' });
  });
}

/* ---------------- server ---------------- */
const server = http.createServer(async (req, res) => {
  let url;
  try { url = new URL(req.url, 'http://localhost:' + PORT); } catch (e) { return send(res, 400, 'Bad request'); }
  if (req.method === 'OPTIONS') return send(res, 204, '');
  try {
    if (url.pathname === '/__mock/reset' && req.method === 'POST') { resetDb(); return send(res, 200, { ok: true }); }
    if (url.pathname === '/__mock/state' && req.method === 'GET') return send(res, 200, { orders: db.orders.filter((o) => !o.deleted_at).length, trashed: db.orders.filter((o) => o.deleted_at).length, items: db.menu_items.length, messages: db.customer_messages.length, sessions: sessions.size });
    if (url.pathname.startsWith('/auth/v1/')) return await handleAuth(req, res, url);
    if (url.pathname.startsWith('/rest/v1/')) return await handleRest(req, res, url);
    return serveStatic(req, res, url);
  } catch (e) {
    console.error('mock-server error:', e);
    if (!res.headersSent) send(res, 500, { message: 'Mock server error: ' + (e && e.message) });
  }
});
server.listen(PORT, () => {
  if (STATIC_ONLY) { console.log('Smile Food static-only server (empty config.js -> offline mode): http://localhost:' + PORT + '/'); return; }
  console.log('Smile Food mock server running:');
  console.log('  Customer site : http://localhost:' + PORT + '/');
  console.log('  Admin         : http://localhost:' + PORT + '/admin/');
  console.log('  Admin login   : ' + ADMIN_EMAIL + ' / ' + ADMIN_PASS);
  console.log('  Reset data    : POST http://localhost:' + PORT + '/__mock/reset');
});
