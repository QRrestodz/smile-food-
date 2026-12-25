/* =====================================================================
 * Smile Food — admin dashboard (core: auth, chrome, orders)
 * Plain JS, no build step, no libraries. Talks to Supabase through its
 * REST + Auth endpoints (see ../config.js and ../SETUP-GUIDE.md).
 * ===================================================================== */
'use strict';

const CFG = window.SMILEFOOD_CONFIG || {};
const SURL = String(CFG.SUPABASE_URL || '').trim().replace(/\/+$/, '');
const SKEY = String(CFG.SUPABASE_ANON_KEY || '').trim();
const CONFIGURED = !!(SURL && SKEY);

const SK = 'smilefood-admin-session-v1';
const LK = 'smilefood-admin-lang';
const SDK = 'smilefood-admin-sound';
const TK = 'smilefood-admin-tab';
const OSK = 'smilefood-admin-order-sort';
const OTK = 'smilefood-admin-order-type';

function store(k, v) { try { if (v == null) localStorage.removeItem(k); else localStorage.setItem(k, v); } catch (e) {} }
function load(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }

// True when the page runs inside the Smile Food Admin Android app (window.AndroidApp bridge).
const NATIVE = !!(window.AndroidApp && typeof window.AndroidApp.testAlert === 'function');

let L = (function () {
  const saved = load(LK);
  if (saved === 'en' || saved === 'fr' || saved === 'ar') return saved;
  return ({ ar: 'ar', fr: 'fr' })[String(navigator.language || 'en').slice(0, 2).toLowerCase()] || 'en';
})();

let session = null;
try { session = JSON.parse(load(SK) || 'null'); } catch (e) { session = null; }
if (session && (!session.access_token || !session.refresh_token)) session = null;

const S = {
  dash: false,
  tab: (function () { const v = load(TK); return (v === 'orders' || v === 'menu' || v === 'messages' || v === 'settings' || v === 'trash') ? v : 'orders'; })(),
  filter: 'active', search: '',
  sort: (function () { const v = load(OSK); return (v === 'old' || v === 'region') ? v : 'new'; })(),
  otype: (function () { const v = load(OTK); return (v === 'delivery' || v === 'pickup') ? v : 'all'; })(),
  orders: [], ordersLoaded: false, ordersErr: '', ordersSig: '', pendingCount: 0,
  seen: {}, freshIds: {}, busyOrder: null,
  trash: [], trashLoaded: false, trashErr: '', trashSig: '', trashBusy: false, trashDel: null, trashRetention: 3,
  msgs: [], msgsLoaded: false, msgsErr: '', msgBusy: false, geoBusy: false, msgRowBusy: null,
  menu: { cats: [], groups: [], items: [], sups: [], labels: [], loaded: false },
  selCat: null, labelsOpen: false,
  settings: null, zones: [],
  sound: load(SDK) !== '0',
  loginErr: '',
  del: null, delBusy: false
};

/* ---------------- helpers ---------------- */
const $ = function (id) { return document.getElementById(id); };
function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
  });
}
function t(k) { return (D[L] && D[L][k]) || D.en[k] || k; }
function tf(k, vars) {
  let s = t(k);
  Object.keys(vars || {}).forEach(function (v) { s = s.split('{' + v + '}').join(vars[v]); });
  return s;
}
function tx(o) {
  if (o == null) return '';
  if (typeof o === 'string') return o;
  return o[L] || o.en || o.fr || o.ar || '';
}
function byPos(a, b) { return (Number(a.position) || 0) - (Number(b.position) || 0); }
function sortPos(list) { return (list || []).slice().sort(byPos); }
function money(n) {
  n = Number(n) || 0;
  return Math.abs(n - Math.round(n)) < 0.005 ? String(Math.round(n)) : n.toFixed(2);
}
function cur() { return (S.settings && S.settings.currency) || 'DA'; }
function fmtDT(ts) {
  if (!ts) return '';
  const d = new Date(ts);
  if (isNaN(d.getTime())) return '';
  try {
    return d.toLocaleString(L === 'ar' ? 'ar-DZ' : L === 'fr' ? 'fr-DZ' : 'en-GB',
      { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
  } catch (e) { return d.toLocaleString(); }
}
function ago(ts) {
  const s = (Date.now() - new Date(ts).getTime()) / 1000;
  if (!isFinite(s) || s < 60) return t('justNow');
  const m = Math.floor(s / 60);
  if (m < 60) return tf('agoMin', { m: m });
  const h = Math.floor(m / 60);
  if (h < 24) return tf('agoHr', { h: h });
  return '';
}
function errText(e) {
  if (e && e.code === 'NETWORK') return t('netErr');
  return t('loadErr');
}

/* ---------------- toasts ---------------- */
function toast(msg, isErr) {
  const box = $('toasts');
  if (!box || !msg) return;
  const el = document.createElement('div');
  el.className = 'toast' + (isErr ? ' err' : '');
  el.textContent = msg;
  box.appendChild(el);
  setTimeout(function () { try { box.removeChild(el); } catch (e) {} }, isErr ? 4200 : 2200);
}

/* ---------------- API ---------------- */
async function api(path, opts) {
  const o = opts || {};
  const headers = { 'apikey': SKEY, 'Content-Type': 'application/json' };
  const tok = o.token !== undefined ? o.token : (session ? session.access_token : SKEY);
  if (tok) headers['Authorization'] = 'Bearer ' + tok;
  if (o.prefer) headers['Prefer'] = o.prefer;
  let res, text;
  try {
    res = await fetch(SURL + path, {
      method: o.method || 'GET', headers: headers,
      body: o.body !== undefined ? JSON.stringify(o.body) : undefined
    });
    text = await res.text();
  } catch (e) {
    const err = new Error('NETWORK'); err.code = 'NETWORK'; throw err;
  }
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch (e) {}
  if (!res.ok) {
    if (res.status === 401 && !o.noRefresh && !o._retried && session && session.refresh_token) {
      const ok = await refreshSession();
      if (ok) { const o2 = Object.assign({}, o, { _retried: true }); return api(path, o2); }
    }
    const raw = String((data && (data.message || data.error_description || data.msg || data.error || data.hint)) || ('HTTP ' + res.status));
    const err = new Error(raw);
    err.code = raw.split('\n')[0].trim();
    err.pgcode = (data && data.code) || '';
    err.status = res.status;
    throw err;
  }
  return data;
}
function rest(table, method, query, body, prefer) {
  return api('/rest/v1/' + table + (query ? ('?' + query) : ''), { method: method, body: body, prefer: prefer });
}
function patchRow(table, idCol, id, patch) {
  return rest(table, 'PATCH', idCol + '=eq.' + encodeURIComponent(id), patch, 'return=representation');
}
function insertRow(table, row) {
  return rest(table, 'POST', '', row, 'return=representation');
}
function deleteRow(table, idCol, id) {
  return rest(table, 'DELETE', idCol + '=eq.' + encodeURIComponent(id), undefined, 'return=representation');
}

/* ---------------- session ---------------- */
function saveSession(s) {
  session = (s && s.access_token && s.refresh_token) ? s : null;
  store(SK, session ? JSON.stringify(session) : null);
}
async function refreshSession() {
  if (!session || !session.refresh_token) return false;
  try {
    const data = await api('/auth/v1/token?grant_type=refresh_token', {
      method: 'POST', body: { refresh_token: session.refresh_token }, token: SKEY, noRefresh: true
    });
    if (!data || !data.access_token) throw new Error('bad refresh');
    saveSession({
      access_token: data.access_token,
      refresh_token: data.refresh_token || session.refresh_token,
      expires_at: Date.now() + (Number(data.expires_in) || 3600) * 1000,
      email: (data.user && data.user.email) || session.email || ''
    });
    return true;
  } catch (e) {
    saveSession(null);
    return false;
  }
}
function onAuthLost() {
  saveSession(null);
  closeModal();
  showLogin(t('sessionExpired'));
}

/* ---------------- language ---------------- */
function applyLang() {
  document.documentElement.lang = L;
  document.documentElement.dir = L === 'ar' ? 'rtl' : 'ltr';
}
function langsHTML() {
  return ['en', 'fr', 'ar'].map(function (k) {
    return '<button type="button" class="' + (L === k ? 'on' : '') + '" data-lang="' + k + '" onclick="setLang(\'' + k + '\')" aria-pressed="' + (L === k) + '">' + (k === 'ar' ? 'عربي' : k.toUpperCase()) + '</button>';
  }).join('');
}
function setLang(l) {
  if (l !== 'en' && l !== 'fr' && l !== 'ar') return;
  L = l;
  store(LK, L);
  applyLang();
  if (S.dash) {
    closeModal();
    applyChrome();
    renderView();
  } else {
    renderLogin();
  }
  if (!NATIVE && S.sound && actx) chime();
}

/* ---------------- sound ---------------- */
let actx = null;
function unlockAudio() {
  try {
    if (!actx) actx = new (window.AudioContext || window.webkitAudioContext)();
    if (actx.state === 'suspended') actx.resume();
  } catch (e) {}
}
function chime() {
  if (!S.sound) return;
  try {
    if (!actx) return;
    const now = actx.currentTime;
    [[880, 0], [1318.5, 0.16], [1760, 0.34]].forEach(function (p) {
      const o = actx.createOscillator(), g = actx.createGain();
      o.type = 'sine'; o.frequency.value = p[0];
      g.gain.setValueAtTime(0.0001, now + p[1]);
      g.gain.exponentialRampToValueAtTime(0.22, now + p[1] + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, now + p[1] + 0.6);
      o.connect(g); g.connect(actx.destination);
      o.start(now + p[1]); o.stop(now + p[1] + 0.65);
    });
  } catch (e) {}
}
function toggleSound() {
  S.sound = !S.sound;
  store(SDK, S.sound ? '1' : '0');
  applyChrome();
  if (S.sound) {
    unlockAudio();
    if (!NATIVE) chime();
    try {
      if (!NATIVE && 'Notification' in window && Notification.permission === 'default') Notification.requestPermission();
    } catch (e) {}
  }
}
function nativeTestAlert() {
  try { if (NATIVE) window.AndroidApp.testAlert(); } catch (e) {}
}
// Unlock WebAudio on the first tap/keypress (mobile browsers block audio until a gesture).
['pointerdown', 'keydown', 'touchstart'].forEach(function (ev) {
  try { document.addEventListener(ev, unlockAudio, { passive: true }); } catch (e) {}
});

/* ---------------- modal ---------------- */
function openModal(title, body, footer) {
  $('ovl').innerHTML = '<div class="sheet" role="dialog" aria-modal="true" aria-label="' + esc(title) + '">' +
    '<div class="sheet-h"><div class="sheet-t">' + esc(title) + '</div><button type="button" class="x" onclick="closeModal()" aria-label="' + esc(t('close')) + '">✕</button></div>' +
    '<div class="sheet-b">' + body + '</div>' +
    '<div class="sheet-f">' + (footer || '') + '</div></div>';
  $('ovl').hidden = false;
  document.body.style.overflow = 'hidden';
  const f = $('ovl').querySelector('input:not([type=checkbox]):not([readonly]),textarea,select');
  if (f) setTimeout(function () { try { f.focus(); } catch (e) {} }, 30);
}
function closeModal() {
  holdEnd();
  S.del = null;
  S.delBusy = false;
  S.trashDel = null;
  delPreviewSeq++;
  const o = $('ovl');
  if (!o) return;
  o.hidden = true; o.innerHTML = '';
  document.body.style.overflow = '';
}
function trioHTML(prefix, obj) {
  return '<div class="frow">' + ['en', 'fr', 'ar'].map(function (k) {
    return '<div class="f"><label for="' + prefix + '_' + k + '">' + esc(t(k === 'en' ? 'lEn' : k === 'fr' ? 'lFr' : 'lAr')) + '</label>' +
      '<input id="' + prefix + '_' + k + '" dir="' + (k === 'ar' ? 'rtl' : 'ltr') + '" lang="' + k + '" value="' + esc((obj && obj[k]) || '') + '"></div>';
  }).join('') + '</div>';
}
function readTrio(prefix) {
  const en = ($(prefix + '_en').value || '').trim();
  const fr = ($(prefix + '_fr').value || '').trim();
  const ar = ($(prefix + '_ar').value || '').trim();
  if (!en && !fr && !ar) return null;
  const base = en || fr || ar;
  return { en: base, fr: fr || base, ar: ar || base };
}

/* ---------------- login / boot ---------------- */
function showLogin(msg) {
  S.dash = false;
  stopPolling();
  $('boot').hidden = true;
  $('app').hidden = true;
  $('login').hidden = false;
  S.loginErr = msg || '';
  renderLogin();
}
function renderLogin() {
  applyLang();
  $('loginLangs').innerHTML = langsHTML();
  $('lgSub').textContent = t('lgSub');
  $('lgEmailL').textContent = t('email');
  $('lgPassL').textContent = t('password');
  $('lgBtn').textContent = t('signIn');
  $('lgNote').textContent = t('loginNote');
  $('lgApp').textContent = t('getApp');
  const off = !CONFIGURED;
  const fields = $('loginForm').querySelectorAll('.f, #lgBtn');
  for (let i = 0; i < fields.length; i++) fields[i].hidden = off;
  let msg = S.loginErr || '';
  if (off) msg = t('notConfigured') + '\n' + t('setupNote');
  const box = $('lgErr');
  box.textContent = msg;
  box.hidden = !msg;
  box.style.whiteSpace = 'pre-line';
}
function showLoginErr(msg) {
  S.loginErr = msg || '';
  const box = $('lgErr');
  box.textContent = S.loginErr;
  box.hidden = !S.loginErr;
}
function loginReset() {
  const b = $('lgBtn');
  b.disabled = false;
  b.textContent = t('signIn');
}
async function onLoginSubmit(ev) {
  ev.preventDefault();
  if (!CONFIGURED) return;
  const email = $('lgEmail').value.trim(), pass = $('lgPass').value;
  if (!email || !pass) { showLoginErr(t('loginErr')); return; }
  const btn = $('lgBtn');
  if (btn.disabled) return;
  btn.disabled = true; btn.textContent = t('signingIn');
  showLoginErr('');
  unlockAudio();
  try {
    if (!NATIVE && 'Notification' in window && Notification.permission === 'default') Notification.requestPermission();
  } catch (e) {}
  try {
    const data = await api('/auth/v1/token?grant_type=password', {
      method: 'POST', body: { email: email, password: pass }, token: SKEY, noRefresh: true
    });
    if (!data || !data.access_token) throw Object.assign(new Error('bad'), { status: 400 });
    saveSession({
      access_token: data.access_token, refresh_token: data.refresh_token || '',
      expires_at: Date.now() + (Number(data.expires_in) || 3600) * 1000,
      email: (data.user && data.user.email) || email
    });
    if (!session) throw Object.assign(new Error('bad'), { status: 400 });
    let admin = false;
    try { admin = (await api('/rest/v1/rpc/is_admin')) === true; } catch (e) { admin = false; }
    if (!admin) { saveSession(null); showLoginErr(t('notAdmin')); loginReset(); return; }
    $('lgPass').value = '';
    loginReset();
    enterDash();
  } catch (e) {
    showLoginErr(e && e.code === 'NETWORK' ? t('netErr') : t('loginErr'));
    loginReset();
  }
}
function enterDash() {
  $('boot').hidden = true;
  $('login').hidden = true;
  $('app').hidden = false;
  S.dash = true;
  S.orders = []; S.ordersLoaded = false; S.ordersErr = ''; S.ordersSig = '';
  S.seen = {}; S.freshIds = {}; S.pendingCount = 0; S.busyOrder = null;
  S.trash = []; S.trashLoaded = false; S.trashErr = ''; S.trashSig = ''; S.trashBusy = false; S.trashDel = null;
  S.msgs = []; S.msgsLoaded = false; S.msgsErr = ''; S.msgBusy = false; S.geoBusy = false; S.msgRowBusy = null;
  S.menu = { cats: [], groups: [], items: [], sups: [], labels: [], loaded: false };
  S.selCat = null; S.settings = null; S.zones = []; S.loginErr = '';
  S.del = null; S.delBusy = false;
  applyChrome();
  loadSettings(true);
  loadOrders();
  loadTrash();
  loadMessages(true);
  startPolling();
  openTab(S.tab, true);
}

/* ---------------- chrome / tabs ---------------- */
function applyChrome() {
  if (!S.dash) return;
  $('hdSub').textContent = t('brandSub');
  const tabs = [['orders', 'tabOrders'], ['menu', 'tabMenu'], ['messages', 'tabMessages'], ['settings', 'tabSettings'], ['trash', 'tabTrash']];
  $('tabs').innerHTML = tabs.map(function (x) {
    let badge = '';
    if (x[0] === 'orders') badge = '<span class="badge" id="tabBadge"' + (S.pendingCount ? '' : ' hidden') + '>' + S.pendingCount + '</span>';
    if (x[0] === 'trash') {
      const n = (S.trash || []).length;
      badge = '<span class="badge trash" id="trashBadge"' + (n ? '' : ' hidden') + '>' + n + '</span>';
    }
    return '<button type="button" class="tab' + (S.tab === x[0] ? ' on' : '') + '" data-tab="' + x[0] + '" onclick="setTab(\'' + x[0] + '\')">' + esc(t(x[1])) + badge + '</button>';
  }).join('');
  $('langs').innerHTML = langsHTML();
  const sb = $('sndBtn');
  sb.className = 'ico' + (S.sound ? ' on' : '');
  sb.textContent = S.sound ? '🔔' : '🔕';
  sb.title = t(S.sound ? 'soundOn' : 'soundOff');
  sb.setAttribute('aria-label', t(S.sound ? 'soundOn' : 'soundOff'));
  sb.setAttribute('aria-pressed', S.sound ? 'true' : 'false');
  const tb = $('tstBtn');
  if (tb) { tb.hidden = !NATIVE; tb.textContent = t('testAlert'); }
  $('outBtn').textContent = t('logout');
  updateTitle();
}
function updateBadge() {
  const b = $('tabBadge');
  if (b) { b.textContent = S.pendingCount; b.hidden = !S.pendingCount; }
  const tb = $('trashBadge');
  if (tb) { const n = (S.trash || []).length; tb.textContent = n; tb.hidden = !n; }
}
function updateTitle() {
  document.title = (S.pendingCount ? '(' + S.pendingCount + ') ' : '') + 'Smile Food — ' + t('brandSub');
}
function setTab(tab) {
  if (tab !== 'orders' && tab !== 'menu' && tab !== 'messages' && tab !== 'settings' && tab !== 'trash') return;
  store(TK, tab);
  openTab(tab, false);
}
function openTab(tab, initial) {
  if (!S.dash) return;
  S.tab = tab;
  closeModal();
  applyChrome();
  renderView();
  if (tab === 'orders') loadOrders();
  if (tab === 'trash') loadTrash();
  if (tab === 'messages') loadMessages();
  if (tab === 'menu' && !S.menu.loaded) loadMenu();
  if (tab === 'settings' && !S.settings) loadSettings();
  if (initial) window.scrollTo(0, 0);
}
function renderView() {
  if (!S.dash) return;
  const v = $('view');
  if (S.tab === 'orders') {
    v.innerHTML = ordersViewHTML();
    S.ordersSig = ordersSig();
  } else if (S.tab === 'trash') {
    v.innerHTML = trashViewHTML();
    S.trashSig = trashSig();
  } else if (S.tab === 'messages') {
    v.innerHTML = messagesHTML();
  } else if (S.tab === 'menu') {
    v.innerHTML = menuHTML();
  } else {
    v.innerHTML = settingsHTML();
  }
}

/* ---------------- orders polling ---------------- */
let pollTimer = null, pollInFlight = false, pollQueued = false;
function startPolling() {
  stopPolling();
  pollTimer = setInterval(function () {
    if (S.dash && session) loadOrders();
  }, 4000);
}
function stopPolling() {
  if (pollTimer) { clearInterval(pollTimer); pollTimer = null; }
}
function ordersSig() {
  return (S.orders || []).map(function (o) { return o.id + ':' + o.status + ':' + (o.updated_at || '') + ':' + (Number(o.edit_count) || 0); }).join('|');
}
async function loadOrders() {
  if (!session || !S.dash) return;
  if (pollInFlight) { pollQueued = true; return; }
  pollInFlight = true;
  try {
    const rows = await api('/rest/v1/orders?select=*,order_items(*)&deleted_at=is.null&order=created_at.desc&limit=200');
    if (!session || !S.dash) return;
    const prevEdit = {};
    (S.orders || []).forEach(function (o) { prevEdit[o.id] = Number(o.edit_count) || 0; });
    const fresh = [], editedNow = [];
    (rows || []).forEach(function (o) {
      if (!S.seen[o.id]) { if (S.ordersLoaded) fresh.push(o); S.seen[o.id] = true; }
      else if (S.ordersLoaded && (o.id in prevEdit) && (Number(o.edit_count) || 0) > (prevEdit[o.id] || 0)) editedNow.push(o);
    });
    S.orders = rows || [];
    S.ordersLoaded = true;
    S.ordersErr = '';
    S.pendingCount = S.orders.filter(function (o) { return o.status === 'pending'; }).length;
    updateBadge();
    updateTitle();
    if (fresh.length) notifyNew(fresh);
    if (editedNow.length) toast(tf('orderEdited', { n: editedNow[0].order_number }));
    if (S.tab === 'orders') {
      const sig = ordersSig();
      if (sig !== S.ordersSig) renderOrdersList();
    }
    if (S.tab === 'trash') loadTrash();
  } catch (e) {
    if (!session) return;
    if (e && e.status === 401) { onAuthLost(); return; }
    S.ordersErr = errText(e);
    if (!S.ordersLoaded && S.tab === 'orders') renderView();
  } finally {
    pollInFlight = false;
    if (pollQueued) { pollQueued = false; if (S.dash && session) loadOrders(); }
  }
}
function notifyNew(list) {
  if (!NATIVE) chime();
  list.forEach(function (o) { S.freshIds[o.id] = 1; });
  const first = list[0];
  const msg = tf('newOrder', { n: first.order_number, name: first.customer_name, total: money(first.total) });
  toast(msg);
  // Inside the Android app the native background service rings/vibrates + posts the
  // system notification; the page only shows the toast so there is no double sound.
  if (NATIVE) return;
  try {
    if ('Notification' in window && Notification.permission === 'granted') {
      const n = new Notification(t('newOrderTitle'), { body: msg, tag: 'sf-' + first.id });
      n.onclick = function () { try { window.focus(); n.close(); } catch (e) {} };
    }
  } catch (e) {}
}

/* ---------------- orders view ---------------- */
function statsHTML() {
  const now = new Date();
  const start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const o = S.orders || [];
  const today = o.filter(function (x) { return new Date(x.created_at).getTime() >= start; });
  const rev = today.filter(function (x) { return x.status === 'delivered'; }).reduce(function (a, x) { return a + (Number(x.total) || 0); }, 0);
  const pen = o.filter(function (x) { return x.status === 'pending'; }).length;
  const prog = o.filter(function (x) { return x.status === 'approved' || x.status === 'preparing' || x.status === 'out_for_delivery'; }).length;
  const cnt = today.filter(function (x) { return x.status !== 'rejected'; }).length;
  return '<div class="stat hot"><b>' + pen + '</b><span>' + esc(t('statPending')) + '</span></div>' +
    '<div class="stat"><b>' + prog + '</b><span>' + esc(t('statProgress')) + '</span></div>' +
    '<div class="stat"><b>' + cnt + '</b><span>' + esc(t('statToday')) + '</span></div>' +
    '<div class="stat ok"><b>' + money(rev) + ' <small class="cur">' + esc(cur()) + '</small></b><span>' + esc(t('statRevenue')) + '</span></div>';
}
function ordersViewHTML() {
  const chips = [['active', 'fActive'], ['pending', 'fPending'], ['history', 'fHistory'], ['all', 'fAll']];
  const tchips = [['all', 'typeAll'], ['delivery', 'type_delivery'], ['pickup', 'type_pickup']];
  const sorts = [['new', 'sortNewest'], ['old', 'sortOldest'], ['region', 'sortRegion']];
  return '<div class="stats" id="ostats">' + (S.ordersLoaded ? statsHTML() : '') + '</div>' +
    '<div class="filters">' +
      '<div class="chips" id="fchips" role="group">' + chips.map(function (c) {
        return '<button type="button" class="chip' + (S.filter === c[0] ? ' on' : '') + '" data-f="' + c[0] + '" onclick="setFilter(\'' + c[0] + '\')">' + esc(t(c[1])) + '</button>';
      }).join('') + '</div>' +
      '<div class="chips" id="tchips" role="group">' + tchips.map(function (c) {
        return '<button type="button" class="chip' + (S.otype === c[0] ? ' on' : '') + '" data-t="' + c[0] + '" onclick="setOType(\'' + c[0] + '\')">' + esc(t(c[1])) + '</button>';
      }).join('') + '</div>' +
      '<label class="sortbox"><span>' + esc(t('sortBy')) + '</span>' +
        '<select class="inp sortsel" id="osort" aria-label="' + esc(t('sortBy')) + '" onchange="setSort(this.value)">' +
          sorts.map(function (c) {
            return '<option value="' + c[0] + '"' + (S.sort === c[0] ? ' selected' : '') + '>' + esc(t(c[1])) + '</option>';
          }).join('') +
        '</select></label>' +
      '<input class="inp" id="osearch" type="search" placeholder="' + esc(t('searchPh')) + '" aria-label="' + esc(t('searchPh')) + '" value="' + esc(S.search) + '" oninput="S.search=this.value;renderOrdersList()">' +
      '<button type="button" class="btn sm" onclick="manualRefresh()">' + esc(t('refresh')) + '</button>' +
      '<button type="button" class="btn sm danger" onclick="openDeletePanel()">' + esc(t('delHistory')) + '</button>' +
    '</div>' +
    '<div id="olist" class="orders">' + ordersListHTML() + '</div>';
}
function setFilter(f) {
  S.filter = f;
  const chips = document.querySelectorAll('#fchips .chip');
  for (let i = 0; i < chips.length; i++) chips[i].classList.toggle('on', chips[i].getAttribute('data-f') === f);
  renderOrdersList();
}
function setOType(v) {
  if (v !== 'delivery' && v !== 'pickup') v = 'all';
  S.otype = v;
  store(OTK, v);
  const chips = document.querySelectorAll('#tchips .chip');
  for (let i = 0; i < chips.length; i++) chips[i].classList.toggle('on', chips[i].getAttribute('data-t') === v);
  renderOrdersList();
}
function setSort(v) {
  if (v !== 'old' && v !== 'region') v = 'new';
  S.sort = v;
  store(OSK, v);
  renderOrdersList();
}
function manualRefresh() {
  loadOrders();
  loadTrash();
  if (S.tab === 'messages') loadMessages();
  if (S.tab === 'menu') loadMenu();
  if (S.tab === 'settings') loadSettings();
}
function renderOrdersList() {
  if (S.tab !== 'orders' || !S.dash) return;
  const st = $('ostats'), ol = $('olist');
  if (!st || !ol) return;
  st.innerHTML = S.ordersLoaded ? statsHTML() : '';
  ol.innerHTML = ordersListHTML();
  S.freshIds = {};
  S.ordersSig = ordersSig();
}
function ordersListHTML() {
  if (!S.ordersLoaded) {
    return S.ordersErr ? '<div class="empty">' + esc(S.ordersErr) + '</div>' : '<div class="empty"><span class="spin"></span></div>';
  }
  const q = (S.search || '').trim().toLowerCase();
  let list = S.orders.filter(function (o) {
    const f = S.filter;
    if (f === 'active' && !(o.status === 'pending' || o.status === 'approved' || o.status === 'preparing' || o.status === 'out_for_delivery')) return false;
    if (f === 'pending' && o.status !== 'pending') return false;
    if (f === 'history' && !(o.status === 'delivered' || o.status === 'rejected')) return false;
    if (S.otype !== 'all' && o.type !== S.otype) return false;
    if (q) {
      const hay = (o.order_number + ' ' + o.customer_name + ' ' + (o.customer_phone || '') + ' ' + (o.address || '')).toLowerCase();
      if (hay.indexOf(q) === -1) return false;
    }
    return true;
  });
  const ts = function (o) { const v = new Date(o.created_at).getTime(); return isNaN(v) ? 0 : v; };
  list = list.slice();
  if (S.sort === 'old') {
    list.sort(function (a, b) { return ts(a) - ts(b); });
  } else if (S.sort === 'region') {
    // Group by delivery zone (pickup / no zone goes last); newest first inside each region.
    const zone = function (o) { return o.type === 'delivery' ? tx(o.zone_name || '') : ''; };
    list.sort(function (a, b) {
      const za = zone(a).trim(), zb = zone(b).trim();
      if (!za && zb) return 1;
      if (za && !zb) return -1;
      const c = za.localeCompare(zb, L === 'ar' ? 'ar' : undefined);
      if (c !== 0) return c;
      return ts(b) - ts(a);
    });
  } else {
    // Default: newest orders on top, oldest at the bottom.
    list.sort(function (a, b) { return ts(b) - ts(a); });
  }
  if (!list.length) return '<div class="empty">' + esc(t('emptyOrders')) + '</div>';
  return list.map(function (o) { return orderCardHTML(o, false); }).join('');
}
function orderCardHTML(o, trashed) {
  const items = (o.order_items || []).slice().sort(byPos);
  const active = o.status === 'pending' || o.status === 'approved' || o.status === 'preparing' || o.status === 'out_for_delivery';
  const c = esc(cur());
  let h = '<article class="ocard s-' + esc(o.status) + (trashed ? ' trashed' : '') + (S.freshIds && S.freshIds[o.id] ? ' fresh' : '') + '" data-oid="' + esc(o.id) + '">';
  h += '<div class="ohead"><span class="ono">' + esc(o.order_number) + '</span>' +
    '<span class="pill st-' + esc(o.status) + '">' + esc(t('st_' + o.status)) + '</span>' +
    '<span class="pill type">' + esc(t('type_' + o.type)) + '</span>' +
    (Number(o.edit_count) > 0 ? '<span class="pill edited" title="' + esc(t('editedHint')) + '">✎ ' + esc(t('editedTag')) + (o.edited_at ? ' · ' + esc(fmtDT(o.edited_at)) : '') + '</span>' : '') +
    (trashed
      ? '<span class="otime deltime">' + esc(fmtDT(o.created_at)) + ' · 🗑 ' + esc(t('trashDeletedOn')) + ' ' + esc(fmtDT(o.deleted_at)) + '</span>'
      : '<span class="otime">' + esc(fmtDT(o.created_at)) + (active ? ' · ' + esc(ago(o.created_at)) : '') + '</span>') + '</div>';
  h += '<div class="ocust"><b>' + esc(o.customer_name) + '</b>' +
    '<a href="tel:' + esc(o.customer_phone) + '">📞 ' + esc(o.customer_phone) + '</a>' +
    (o.language ? '<span class="pillo">' + esc(String(o.language).toUpperCase()) + '</span>' : '') + '</div>';
  if (o.type === 'delivery') {
    let loc = '';
    if (o.address) loc += '<span>' + esc(o.address) + '</span>';
    if (o.zone_name) loc += '<span class="pillo">' + esc(t('lblZone')) + ': ' + esc(tx(o.zone_name)) + '</span>';
    if (o.location_lat != null && o.location_lng != null) {
      loc += '<a class="lnk" target="_blank" rel="noopener" href="https://www.google.com/maps/search/?api=1&query=' +
        encodeURIComponent(o.location_lat + ',' + o.location_lng) + '">📍 ' + esc(t('map')) + '</a>';
    }
    if (!loc) loc = '<span class="muted">' + esc(t('noAddr')) + '</span>';
    h += '<div class="oline addr">' + loc + '</div>';
  }
  if (o.notes) h += '<div class="onotes"><b>' + esc(t('lblNotes')) + '</b>' + esc(o.notes) + '</div>';
  h += '<div class="oitems">' + items.map(function (it) {
    const sup = (it.supplements || []).map(function (s) { return tx(s.name); }).filter(Boolean).join(', ');
    return '<div class="oitem"><span class="oq">' + it.qty + '×</span>' +
      '<span class="onm">' + esc(tx(it.name)) + (it.size_label ? ' <em>(' + esc(it.size_label) + ')</em>' : '') +
      (sup ? '<small>+ ' + esc(sup) + '</small>' : '') + '</span>' +
      '<b>' + money(it.line_total) + ' ' + c + '</b></div>';
  }).join('') + '</div>';
  h += '<div class="otot">' +
    '<span>' + esc(t('lblSub')) + ': <b>' + money(o.subtotal) + '</b></span>' +
    (o.type === 'delivery' ? '<span>' + esc(t('lblFee')) + ': <b>' + money(o.delivery_fee) + '</b></span>' : '') +
    '<span class="grand">' + esc(t('lblTotal')) + ': ' + money(o.total) + ' ' + c + '</span></div>';
  if (o.status === 'rejected' && o.status_note) h += '<div class="orej"><b>' + esc(t('lblReason')) + ':</b> ' + esc(o.status_note) + '</div>';
  h += '<div class="oacts">' + (trashed ? trashActionsHTML(o) : orderActionsHTML(o)) + '</div></article>';
  return h;
}
function trashActionsHTML(o) {
  const busy = S.trashBusy ? ' disabled' : '';
  return '<button type="button" class="btn prim"' + busy + ' onclick="trashRestore(\'' + esc(o.id) + '\')">↩ ' + esc(t('trashRestore')) + '</button>' +
    '<button type="button" class="btn danger"' + busy + ' onclick="openTrashPurge(\'' + esc(o.id) + '\')">' + esc(t('trashDeleteForever')) + '</button>';
}
function orderActionsHTML(o) {
  const busy = S.busyOrder === o.id ? ' disabled' : '';
  const out = [];
  function add(st, cls, key) {
    out.push('<button type="button" class="btn ' + cls + '"' + busy + ' onclick="orderAct(\'' + esc(o.id) + '\',\'' + st + '\')">' + esc(t(key)) + '</button>');
  }
  if (o.status === 'pending') { add('approved', 'prim', 'actApprove'); add('rejected', 'danger', 'actReject'); }
  else if (o.status === 'approved') { add('preparing', 'prim', 'actPrepare'); add('rejected', 'danger', 'actReject'); }
  else if (o.status === 'preparing') {
    if (o.type === 'pickup') add('delivered', 'prim', 'actDeliver'); else add('out_for_delivery', 'prim', 'actOut');
    add('rejected', 'danger', 'actReject');
  } else if (o.status === 'out_for_delivery') { add('delivered', 'prim', 'actDeliver'); }
  out.push('<button type="button" class="btn sm" onclick="printOrder(\'' + esc(o.id) + '\')">🖨 ' + esc(t('actPrint')) + '</button>');
  out.push('<a class="btn sm wa" href="' + esc(waLink(o)) + '" target="_blank" rel="noopener">' + esc(t('actWa')) + '</a>');
  return out.join('');
}
function waLink(o) {
  const p = String(o.customer_phone || '').replace(/\D/g, '');
  const intl = p.charAt(0) === '0' ? '213' + p.slice(1) : p;
  return 'https://wa.me/' + intl + '?text=' + encodeURIComponent(waMsg(o));
}
function waMsg(o) {
  const items = (o.order_items || []).slice().sort(byPos).map(function (it) {
    return it.qty + ' × ' + tx(it.name) + (it.size_label ? ' (' + it.size_label + ')' : '');
  });
  return tf('waMsg', { name: o.customer_name, number: o.order_number }) +
    items.join('\n') + '\n' + t('lblTotal') + ': ' + money(o.total) + ' ' + cur() + '\n' + t('waThanks');
}
function orderAct(id, status) {
  if (status === 'rejected') { openRejectModal(id); return; }
  setOrderStatus(id, status);
}
function openRejectModal(id) {
  const o = S.orders.find(function (x) { return x.id === id; });
  if (!o) return;
  const body = '<p class="muted" style="margin:0 0 12px">' + esc(o.order_number) + ' — ' + esc(o.customer_name) + ' · ' + money(o.total) + ' ' + esc(cur()) + '</p>' +
    '<div class="f"><label for="rejNote">' + esc(t('rejectHint')) + '</label><textarea id="rejNote" maxlength="300" placeholder="' + esc(t('rejectPh')) + '"></textarea></div>';
  openModal(t('rejectTitle'), body,
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn danger" id="rejBtn" onclick="doReject(\'' + esc(id) + '\')">' + esc(t('rejectConfirm')) + '</button>');
}
function doReject(id) {
  const ta = $('rejNote');
  const note = ta ? ta.value.trim() : '';
  const btn = $('rejBtn');
  if (btn) btn.disabled = true;
  setOrderStatus(id, 'rejected', note);
}
function setOrderStatus(id, status, note) {
  if (S.busyOrder) return;
  const o = S.orders.find(function (x) { return x.id === id; });
  if (!o) return;
  S.busyOrder = id;
  renderOrdersList();
  api('/rest/v1/rpc/update_order_status', {
    method: 'POST', body: { p_order_id: id, p_status: status, p_note: note || null }
  }).then(function (res) {
    S.busyOrder = null;
    closeModal();
    const now = (res && res.updated_at) || new Date().toISOString();
    o.status = status; o.updated_at = now; o[status + '_at'] = now;
    o.status_note = status === 'rejected' ? ((note || '').trim() || null) : null;
    S.pendingCount = S.orders.filter(function (x) { return x.status === 'pending'; }).length;
    updateBadge(); updateTitle();
    toast(t('orderUpdated'));
    renderOrdersList();
    loadOrders();
  }).catch(function (e) {
    S.busyOrder = null;
    closeModal();
    if (e && (e.code === 'BAD_TRANSITION' || e.code === 'NOT_FOUND')) toast(t('orderChanged'), true);
    else toast(e && e.code === 'NETWORK' ? t('netErr') : t('saveErr'), true);
    renderOrdersList();
    loadOrders();
  });
}

/* ---------------- delete orders / history ---------------- */
const DEL_ACTIVE = { pending: 1, approved: 1, preparing: 1, out_for_delivery: 1 };
const HOLD_MS = 3000;
let delPreviewSeq = 0;
let hold = null;

function delIsActive(o) { return !!(o && DEL_ACTIVE[o.status]); }
function delRangeSince(r) {
  if (r === 'today') {
    const n = new Date();
    return new Date(n.getFullYear(), n.getMonth(), n.getDate()).toISOString();
  }
  if (r === 'week') return new Date(Date.now() - 7 * 24 * 3600 * 1000).toISOString();
  return null;
}
function delErrText(e) {
  if (e && (e.pgcode === 'PGRST202' || /could not find the function/i.test(String(e.message || '')))) return t('delNeedSql');
  if (e && e.code === 'NETWORK') return t('netErr');
  return t('delErr');
}
function openDeletePanel() {
  if (!session) return;
  S.delBusy = false;
  delPreviewSeq++;
  S.del = { range: null, ids: {}, preview: null, previewLoading: false, previewErr: '', target: null };
  const rows = (S.orders || []).slice().sort(function (a, b) {
    return new Date(b.created_at).getTime() - new Date(a.created_at).getTime();
  });
  const ranges = [
    ['today', 'delRangeToday', 'delRangeTodaySub'],
    ['week', 'delRangeWeek', 'delRangeWeekSub'],
    ['all', 'delRangeAll', 'delRangeAllSub']
  ];
  const listHTML = rows.length
    ? rows.map(function (o) {
        return '<label class="del-row"><input type="checkbox" data-oid="' + esc(o.id) + '" onchange="delToggleOrder(this)">' +
          '<span class="del-row-main"><b class="del-no" dir="ltr">' + esc(o.order_number) + '</b>' +
          '<span class="pill st-' + esc(o.status) + '">' + esc(t('st_' + o.status)) + '</span>' +
          '<span class="del-row-sub">' + esc(o.customer_name) + ' · ' + esc(fmtDT(o.created_at)) + ' · ' + money(o.total) + ' ' + esc(cur()) + '</span></span></label>';
      }).join('')
    : '<div class="del-empty">' + esc(t('delNoOrders')) + '</div>';
  const body =
    '<p class="muted del-lead">' + esc(t('delLead')) + '</p>' +
    '<div class="del-sec">' +
      '<div class="del-h">' + esc(t('delByRange')) + '</div>' +
      '<div class="del-ranges" role="group" aria-label="' + esc(t('delByRange')) + '">' +
        ranges.map(function (r) {
          return '<button type="button" class="del-range" data-range="' + r[0] + '" aria-pressed="false" onclick="delPickRange(\'' + r[0] + '\')">' +
            '<b>' + esc(t(r[1])) + '</b><small>' + esc(t(r[2])) + '</small></button>';
        }).join('') +
      '</div>' +
    '</div>' +
    '<div class="del-sec">' +
      '<div class="del-h-row"><div class="del-h">' + esc(t('delByOrders')) + '</div>' +
        (rows.length ? '<label class="chk del-all"><input type="checkbox" id="delAll" onchange="delToggleAll(this.checked)"><span>' + esc(t('delSelectAll')) + '</span></label>' : '') +
      '</div>' +
      (rows.length ? '<div class="del-list" id="delList" role="group" aria-label="' + esc(t('delByOrders')) + '">' + listHTML + '</div>' : listHTML) +
    '</div>' +
    '<div class="del-count" id="delCount" aria-live="polite"></div>';
  const foot =
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn danger" id="delNext" onclick="delToConfirm()" disabled>' + esc(t('del')) + '</button>';
  openModal(t('delHistory'), body, foot);
  delSync();
}
function delSync() {
  const d = S.del;
  if (!d) return;
  const rangeBtns = document.querySelectorAll('#ovl .del-range');
  for (let i = 0; i < rangeBtns.length; i++) {
    const on = rangeBtns[i].getAttribute('data-range') === d.range;
    rangeBtns[i].classList.toggle('on', on);
    rangeBtns[i].setAttribute('aria-pressed', on ? 'true' : 'false');
  }
  const boxes = document.querySelectorAll('#delList input[type=checkbox]');
  for (let i = 0; i < boxes.length; i++) {
    const id = boxes[i].getAttribute('data-oid');
    const on = !!d.ids[id];
    boxes[i].checked = on;
    const row = boxes[i].closest ? boxes[i].closest('.del-row') : boxes[i].parentNode;
    if (row && row.classList) row.classList.toggle('sel', on);
  }
  const total = boxes.length;
  const picked = Object.keys(d.ids).length;
  const all = $('delAll');
  if (all) {
    all.checked = total > 0 && picked >= total;
    all.indeterminate = picked > 0 && picked < total;
  }
  let active = 0;
  if (!d.range && picked) {
    (S.orders || []).forEach(function (o) { if (d.ids[o.id] && delIsActive(o)) active++; });
  }
  const box = $('delCount');
  const next = $('delNext');
  let text = '', can = false, warn = false;
  if (d.range) {
    if (d.previewErr) text = d.previewErr;
    else if (d.previewLoading || !d.preview) text = t('delCounting');
    else if (d.preview.count > 0) {
      can = true;
      text = d.preview.count === 1 ? t('delCountOne') : tf('delCount', { n: d.preview.count });
      if (d.preview.active > 0) { warn = true; text += ' ' + tf('delActiveWarn', { n: d.preview.active }); }
    } else text = t('delNone');
  } else if (picked > 0) {
    can = true;
    text = picked === 1 ? t('delSelCountOne') : tf('delSelCount', { n: picked });
    if (active > 0) { warn = true; text += ' ' + tf('delActiveWarn', { n: active }); }
  } else {
    text = t('delPickHint');
  }
  if (box) { box.textContent = text; box.classList.toggle('warn', warn); }
  if (next) next.disabled = !can || S.delBusy;
}
function delClearRange() {
  const d = S.del;
  if (!d) return;
  delPreviewSeq++;
  d.range = null;
  d.preview = null;
  d.previewLoading = false;
  d.previewErr = '';
  d.target = null;
}
function delPreviewLoad() {
  const d = S.del;
  if (!d || !d.range) return;
  const range = d.range;
  const seq = ++delPreviewSeq;
  d.preview = null;
  d.previewLoading = true;
  d.previewErr = '';
  const body = { p_ids: null, p_since: delRangeSince(range), p_all: range === 'all', p_preview: true };
  api('/rest/v1/rpc/delete_orders', { method: 'POST', body: body }).then(function (res) {
    if (!S.del || seq !== delPreviewSeq || S.del.range !== range) return;
    S.del.preview = { count: Number(res && res.count) || 0, active: Number(res && res.active) || 0 };
    S.del.previewLoading = false;
    delSync();
  }).catch(function (e) {
    if (!S.del || seq !== delPreviewSeq || S.del.range !== range) return;
    S.del.previewLoading = false;
    S.del.previewErr = delErrText(e);
    delSync();
  });
}
function delPickRange(r) {
  const d = S.del;
  if (!d || S.delBusy) return;
  if (r !== 'today' && r !== 'week' && r !== 'all') return;
  if (d.range === r) {
    delClearRange();
    delSync();
    return;
  }
  d.range = r;
  d.ids = {};
  d.target = null;
  delSync();
  delPreviewLoad();
}
function delToggleOrder(input) {
  const d = S.del;
  if (!d || S.delBusy) return;
  const id = input.getAttribute('data-oid');
  if (!id) return;
  if (d.range) delClearRange();
  if (input.checked) d.ids[id] = 1; else delete d.ids[id];
  d.target = null;
  delSync();
}
function delToggleAll(on) {
  const d = S.del;
  if (!d || S.delBusy) return;
  if (d.range) delClearRange();
  d.ids = {};
  d.target = null;
  if (on) {
    const boxes = document.querySelectorAll('#delList input[type=checkbox]');
    for (let i = 0; i < boxes.length; i++) {
      const id = boxes[i].getAttribute('data-oid');
      if (id) d.ids[id] = 1;
    }
  }
  delSync();
}
function delToConfirm() {
  const d = S.del;
  if (!d || S.delBusy) return;
  let target = null;
  if (d.range) {
    if (!d.preview || !d.preview.count) return;
    target = { type: 'range', range: d.range, since: delRangeSince(d.range), count: d.preview.count, active: d.preview.active || 0 };
  } else {
    const ids = [];
    let active = 0;
    (S.orders || []).forEach(function (o) {
      if (d.ids[o.id]) { ids.push(o.id); if (delIsActive(o)) active++; }
    });
    Object.keys(d.ids).forEach(function (id) { if (ids.indexOf(id) === -1) ids.push(id); });
    if (!ids.length) return;
    target = { type: 'ids', ids: ids, count: ids.length, active: active };
  }
  d.target = target;
  renderDeleteConfirm(target);
}
function renderDeleteConfirm(target) {
  const where = target.type === 'ids'
    ? tf('delTargetIds', { n: target.count })
    : target.range === 'today' ? t('delTargetToday') : target.range === 'week' ? t('delTargetWeek') : t('delTargetAll');
  const body =
    '<div class="del-confirm">' +
      '<div class="del-warn" role="alert">' + esc(target.count === 1 ? t('delConfirmMsgOne') : tf('delConfirmMsg', { n: target.count })) + '</div>' +
      '<div class="del-target">' + esc(where) + '</div>' +
      (target.active > 0 ? '<div class="del-active">' + esc(tf('delActiveWarn', { n: target.active })) + '</div>' : '') +
      '<p class="del-hold-hint" id="holdHint">' + esc(t('holdHint')) + '</p>' +
    '</div>';
  const foot =
    '<button type="button" class="btn" id="delNo" onclick="closeModal()">' + esc(t('no')) + '</button>' +
    '<button type="button" class="btn hold-btn" id="holdDel" ' +
      'onpointerdown="holdStart(event)" onpointerup="holdEnd(event)" onpointercancel="holdEnd(event)" ' +
      'onkeydown="holdKey(event)" onkeyup="holdKey(event)" onblur="holdEnd(event)" oncontextmenu="return false">' +
      '<span class="hold-fill" id="holdFill" aria-hidden="true"></span>' +
      '<span class="hold-txt">' + esc(t('holdBtn')) + '</span>' +
    '</button>';
  openModal(t('delConfirmTitle'), body, foot);
  setTimeout(function () {
    const btn = $('holdDel');
    if (!btn) return;
    try { btn.focus({ preventScroll: true }); } catch (e) { try { btn.focus(); } catch (e2) {} }
  }, 30);
}
function holdStart(ev) {
  if (ev && ev.type === 'pointerdown') {
    if (ev.pointerType === 'mouse' && ev.button !== 0) return;
    try { ev.currentTarget.setPointerCapture(ev.pointerId); } catch (e) {}
    ev.preventDefault();
  }
  if (hold || S.delBusy) return;
  const btn = $('holdDel');
  if (!btn) return;
  btn.classList.add('holding');
  const hint = $('holdHint');
  if (hint) hint.textContent = tf('holdCountdown', { s: 3 });
  hold = { start: performance.now(), raf: 0, lastSec: 3 };
  function step(now) {
    if (!hold) return;
    const elapsed = Math.max(0, now - hold.start);
    const p = Math.min(1, elapsed / HOLD_MS);
    const fill = $('holdFill');
    if (fill) fill.style.width = (p * 100).toFixed(1) + '%';
    const sec = Math.max(1, Math.ceil((HOLD_MS - elapsed) / 1000));
    if (sec !== hold.lastSec) {
      hold.lastSec = sec;
      const h = $('holdHint');
      if (h) h.textContent = tf('holdCountdown', { s: sec });
    }
    if (p >= 1) {
      hold = null;
      btn.classList.remove('holding');
      btn.classList.add('done');
      if (fill) fill.style.width = '100%';
      if (S.trashDel) doTrashPurge(); else doDeleteOrders();
      return;
    }
    hold.raf = requestAnimationFrame(step);
  }
  hold.raf = requestAnimationFrame(step);
}
function holdEnd() {
  if (!hold) return;
  if (hold.raf) cancelAnimationFrame(hold.raf);
  hold = null;
  const btn = $('holdDel');
  if (btn) btn.classList.remove('holding');
  const fill = $('holdFill');
  if (fill) fill.style.width = '0%';
  const hint = $('holdHint');
  if (hint && !S.delBusy) hint.textContent = t('holdHint');
}
function holdKey(ev) {
  if (!ev) return;
  if (ev.key !== ' ' && ev.key !== 'Spacebar' && ev.key !== 'Enter') return;
  if (ev.type === 'keydown') {
    ev.preventDefault();
    if (!ev.repeat) holdStart();
  } else if (ev.type === 'keyup') {
    ev.preventDefault();
    holdEnd();
  }
}
async function doDeleteOrders() {
  const d = S.del;
  if (!d || !d.target || S.delBusy) return;
  const target = d.target;
  S.delBusy = true;
  const btn = $('holdDel'), no = $('delNo'), fill = $('holdFill'), hint = $('holdHint');
  if (btn) { btn.disabled = true; btn.classList.add('done'); }
  if (no) no.disabled = true;
  if (fill) fill.style.width = '100%';
  if (hint) hint.textContent = t('deleting');
  const body = target.type === 'ids'
    ? { p_ids: target.ids, p_since: null, p_all: false, p_preview: false }
    : { p_ids: null, p_since: target.since || null, p_all: target.range === 'all', p_preview: false };
  try {
    const res = await api('/rest/v1/rpc/delete_orders', { method: 'POST', body: body });
    const n = Number(res && res.deleted);
    const removed = isFinite(n) ? n : target.count;
    if (target.type === 'ids') {
      const set = {};
      target.ids.forEach(function (id) { set[id] = 1; });
      S.orders = (S.orders || []).filter(function (o) { return !set[o.id]; });
    } else if (target.range === 'all') {
      S.orders = [];
    } else {
      const sinceMs = target.since ? new Date(target.since).getTime() : 0;
      S.orders = (S.orders || []).filter(function (o) { return !(new Date(o.created_at).getTime() >= sinceMs); });
    }
    S.pendingCount = (S.orders || []).filter(function (o) { return o.status === 'pending'; }).length;
    updateBadge(); updateTitle();
    S.delBusy = false;
    closeModal();
    if (removed <= 0) toast(t('ordersDeletedNone'));
    else if (removed === 1) toast(t('ordersDeletedOne'));
    else toast(tf('ordersDeleted', { n: removed }));
    renderOrdersList();
    loadOrders();
    loadTrash();
  } catch (e) {
    S.delBusy = false;
    if (e && e.status === 401) { onAuthLost(); return; }
    if (S.del) {
      const b = $('holdDel'), n2 = $('delNo'), f = $('holdFill'), h = $('holdHint');
      if (b) { b.disabled = false; b.classList.remove('done', 'holding'); }
      if (n2) n2.disabled = false;
      if (f) f.style.width = '0%';
      if (h) h.textContent = t('holdHint');
      delSync();
    }
    toast(delErrText(e), true);
  }
}

/* ---------------- trash ---------------- */
let trashInFlight = false, trashQueued = false;
function trashErrText(e) {
  if (e && (e.pgcode === 'PGRST202' || /could not find the function/i.test(String(e.message || '')))) return t('trashNeedSql');
  if (e && e.code === 'NETWORK') return t('netErr');
  return t('trashErr');
}
function trashSig() {
  return (S.trash || []).map(function (o) { return o.id + ':' + o.status + ':' + (o.deleted_at || '') + ':' + (Number(o.edit_count) || 0); }).join('|');
}
async function loadTrash() {
  if (!session || !S.dash) return;
  if (trashInFlight) { trashQueued = true; return; }
  trashInFlight = true;
  try {
    const res = await api('/rest/v1/rpc/trash_list', { method: 'POST', body: {} });
    if (!session || !S.dash) return;
    S.trash = Array.isArray(res && res.orders) ? res.orders : [];
    S.trashRetention = Number(res && res.retention_days) || 3;
    S.trashLoaded = true;
    S.trashErr = '';
    updateBadge();
    if (S.tab === 'trash' && trashSig() !== S.trashSig) renderTrashList();
  } catch (e) {
    if (!session) return;
    if (e && e.status === 401) { onAuthLost(); return; }
    S.trashErr = trashErrText(e);
    S.trashLoaded = true;
    if (S.tab === 'trash') renderTrashList();
  } finally {
    trashInFlight = false;
    if (trashQueued) { trashQueued = false; if (S.dash && session) loadTrash(); }
  }
}
function trashViewHTML() {
  return '<div class="trash-top">' +
      '<p class="trash-lead">🗑 ' + esc(tf('trashLead', { n: S.trashRetention || 3 })) + '</p>' +
      '<div class="trash-btns">' +
        '<button type="button" class="btn sm" onclick="manualRefresh()">' + esc(t('refresh')) + '</button>' +
        '<button type="button" class="btn sm danger" id="trashEmptyBtn" onclick="openTrashPurge(null)"' + ((S.trash && S.trash.length && !S.trashBusy) ? '' : ' disabled') + '>' + esc(t('trashEmpty')) + '</button>' +
      '</div>' +
    '</div>' +
    '<div id="tlist" class="orders trash-list">' + trashListHTML() + '</div>';
}
function trashListHTML() {
  if (!S.trashLoaded) return '<div class="empty"><span class="spin"></span></div>';
  if (S.trashErr && !(S.trash && S.trash.length)) return '<div class="empty">' + esc(S.trashErr) + '</div>';
  if (!S.trash || !S.trash.length) return '<div class="empty">' + esc(t('trashEmptyMsg')) + '</div>';
  return S.trash.map(function (o) { return orderCardHTML(o, true); }).join('');
}
function renderTrashList() {
  if (S.tab !== 'trash' || !S.dash) return;
  const tl = $('tlist');
  if (tl) tl.innerHTML = trashListHTML();
  const eb = $('trashEmptyBtn');
  if (eb) eb.disabled = !(S.trash && S.trash.length) || S.trashBusy;
  S.trashSig = trashSig();
}
async function trashRestore(id) {
  if (S.trashBusy || !id) return;
  S.trashBusy = true;
  renderTrashList();
  try {
    const res = await api('/rest/v1/rpc/trash_restore', { method: 'POST', body: { p_ids: [id] } });
    S.trashBusy = false;
    if (res && Number(res.restored) > 0) {
      S.trash = (S.trash || []).filter(function (o) { return o.id !== id; });
      toast(t('trashRestored'));
    } else {
      toast(t('trashDeletedNone'));
    }
    updateBadge();
    renderTrashList();
    loadOrders();
    loadTrash();
  } catch (e) {
    S.trashBusy = false;
    if (e && e.status === 401) { onAuthLost(); return; }
    toast(trashErrText(e), true);
    renderTrashList();
  }
}
function openTrashPurge(id) {
  if (!session) return;
  const list = S.trash || [];
  const item = id ? list.find(function (o) { return o.id === id; }) : null;
  if (id && !item) return;
  const count = id ? 1 : list.length;
  if (!count) return;
  S.trashDel = { ids: id ? [id] : null, count: count, busy: false };
  const msg = id ? t('trashConfirmOne') : tf('trashConfirmAll', { n: count });
  const where = item
    ? (item.order_number + ' — ' + item.customer_name + ' · ' + money(item.total) + ' ' + cur())
    : tf('trashTargetAll', { n: count });
  const body =
    '<div class="del-confirm">' +
      '<div class="del-warn" role="alert">' + esc(msg) + '</div>' +
      '<div class="del-target">' + esc(where) + '</div>' +
      '<p class="del-hold-hint" id="holdHint">' + esc(t('holdHint')) + '</p>' +
    '</div>';
  const foot =
    '<button type="button" class="btn" id="delNo" onclick="closeModal()">' + esc(t('no')) + '</button>' +
    '<button type="button" class="btn hold-btn" id="holdDel" ' +
      'onpointerdown="holdStart(event)" onpointerup="holdEnd(event)" onpointercancel="holdEnd(event)" ' +
      'onkeydown="holdKey(event)" onkeyup="holdKey(event)" onblur="holdEnd(event)" oncontextmenu="return false">' +
      '<span class="hold-fill" id="holdFill" aria-hidden="true"></span>' +
      '<span class="hold-txt">' + esc(t('holdBtn')) + '</span>' +
    '</button>';
  openModal(t('trashConfirmTitle'), body, foot);
  setTimeout(function () {
    const btn = $('holdDel');
    if (!btn) return;
    try { btn.focus({ preventScroll: true }); } catch (e) { try { btn.focus(); } catch (e2) {} }
  }, 30);
}
async function doTrashPurge() {
  const d = S.trashDel;
  if (!d || d.busy) return;
  d.busy = true;
  S.trashBusy = true;
  const btn = $('holdDel'), no = $('delNo'), fill = $('holdFill'), hint = $('holdHint');
  if (btn) { btn.disabled = true; btn.classList.add('done'); }
  if (no) no.disabled = true;
  if (fill) fill.style.width = '100%';
  if (hint) hint.textContent = t('deleting');
  try {
    const res = d.ids
      ? await api('/rest/v1/rpc/trash_delete', { method: 'POST', body: { p_ids: d.ids } })
      : await api('/rest/v1/rpc/trash_empty', { method: 'POST', body: {} });
    const n = Number(res && res.deleted);
    const removed = isFinite(n) ? n : d.count;
    if (d.ids) {
      const set = {};
      d.ids.forEach(function (id) { set[id] = 1; });
      S.trash = (S.trash || []).filter(function (o) { return !set[o.id]; });
    } else {
      S.trash = [];
    }
    S.trashDel = null;
    S.trashBusy = false;
    closeModal();
    if (removed <= 0) toast(t('trashDeletedNone'));
    else if (removed === 1) toast(t('trashDeletedOne'));
    else toast(tf('trashDeletedMany', { n: removed }));
    updateBadge();
    renderTrashList();
    loadTrash();
  } catch (e) {
    S.trashBusy = false;
    if (e && e.status === 401) { onAuthLost(); return; }
    if (S.trashDel) {
      S.trashDel.busy = false;
      const b = $('holdDel'), n2 = $('delNo'), f = $('holdFill'), h = $('holdHint');
      if (b) { b.disabled = false; b.classList.remove('done', 'holding'); }
      if (n2) n2.disabled = false;
      if (f) f.style.width = '0%';
      if (h) h.textContent = t('holdHint');
    }
    toast(trashErrText(e), true);
    renderTrashList();
  }
}

/* ---------------- print receipt ---------------- */
function printOrder(id) {
  const o = S.orders.find(function (x) { return x.id === id; });
  if (!o) return;
  const items = (o.order_items || []).slice().sort(byPos);
  const c = esc(cur());
  let h = '<h1>Smile Food</h1><div class="ph">' + esc(fmtDT(o.created_at)) + '</div>';
  h += '<div class="pr"><div class="li"><b>' + esc(t('rcOrder')) + '</b><span>' + esc(o.order_number) + '</span></div>' +
    '<div class="li"><span>' + esc(t('rcType')) + '</span><span>' + esc(t('type_' + o.type)) + '</span></div>' +
    '<div class="li"><span>' + esc(t('rcDate')) + '</span><span>' + esc(fmtDT(o.created_at)) + '</span></div></div>';
  h += '<div class="pr"><div class="li"><b>' + esc(t('rcCustomer')) + '</b><span>' + esc(o.customer_name) + '</span></div>' +
    '<div class="li"><span>' + esc(t('rcPhone')) + '</span><span dir="ltr">' + esc(o.customer_phone) + '</span></div>';
  if (o.type === 'delivery') {
    if (o.address) h += '<div class="li"><span>' + esc(t('rcAddr')) + '</span><span>' + esc(o.address) + '</span></div>';
    if (o.zone_name) h += '<div class="li"><span>' + esc(t('rcZone')) + '</span><span>' + esc(tx(o.zone_name)) + '</span></div>';
  }
  h += '</div><div class="pr">';
  items.forEach(function (it) {
    const sup = (it.supplements || []).map(function (s) { return tx(s.name); }).filter(Boolean).join(', ');
    h += '<div class="li"><span>' + it.qty + ' × ' + esc(tx(it.name)) + (it.size_label ? ' (' + esc(it.size_label) + ')' : '') +
      (sup ? '<small>+ ' + esc(sup) + '</small>' : '') + '</span><span>' + money(it.line_total) + '</span></div>';
  });
  h += '</div><div class="pr">' +
    '<div class="li"><span>' + esc(t('rcSub')) + '</span><span>' + money(o.subtotal) + ' ' + c + '</span></div>' +
    (o.type === 'delivery' ? '<div class="li"><span>' + esc(t('rcFee')) + '</span><span>' + money(o.delivery_fee) + ' ' + c + '</span></div>' : '') +
    '<div class="li big"><span>' + esc(t('rcTotal')) + '</span><span>' + money(o.total) + ' ' + c + '</span></div></div>';
  if (o.notes) h += '<div class="pr"><b>' + esc(t('rcNotes')) + ':</b> ' + esc(o.notes) + '</div>';
  h += '<div class="pr center"><small>' + esc(t('rcCod')) + '</small><br><small>' + esc(t('rcThanks')) + '</small></div>';
  $('print-area').innerHTML = h;
  window.print();
}

/* ---------------- logout ---------------- */
async function logout() {
  const s = session;
  saveSession(null);
  closeModal();
  stopPolling();
  S.dash = false;
  $('app').hidden = true;
  if (s && CONFIGURED) {
    try { await api('/auth/v1/logout', { method: 'POST', token: s.access_token, noRefresh: true }); } catch (e) {}
  }
  showLogin('');
}

/* ---------------- boot ---------------- */
async function init() {
  applyLang();
  $('loginForm').addEventListener('submit', onLoginSubmit);
  $('outBtn').addEventListener('click', logout);
  $('sndBtn').addEventListener('click', toggleSound);
  document.addEventListener('visibilitychange', function () {
    if (!document.hidden && S.dash && session) {
      unlockAudio();
      loadOrders();
      loadTrash();
      loadMessages(true);
      if (S.tab === 'menu') loadMenu();
    }
  });
  document.addEventListener('keydown', function (ev) {
    if (ev.key === 'Escape' && !$('ovl').hidden && !S.delBusy) closeModal();
  });
  ['pointerup', 'pointercancel'].forEach(function (ev) {
    window.addEventListener(ev, function () { holdEnd(); }, true);
  });
  window.addEventListener('blur', function () { holdEnd(); });
  document.addEventListener('contextmenu', function (ev) {
    if (hold && ev.target && ev.target.closest && ev.target.closest('#holdDel')) ev.preventDefault();
  });
  if (!CONFIGURED) { showLogin(''); return; }
  if (!session) { showLogin(''); return; }
  try {
    if (session.expires_at && session.expires_at - Date.now() < 60000) {
      const ok = await refreshSession();
      if (!ok) { showLogin(t('sessionExpired')); return; }
    }
    const admin = await api('/rest/v1/rpc/is_admin');
    if (admin !== true) { saveSession(null); showLogin(t('notAdmin')); return; }
    enterDash();
  } catch (e) {
    if (e && e.status === 401) { saveSession(null); showLogin(t('sessionExpired')); return; }
    // network hiccup at boot: keep the session so a reload/retry still works
    showLogin(e && e.code === 'NETWORK' ? t('netErr') : t('sessionExpired'));
  }
}
init();
