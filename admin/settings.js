/* =====================================================================
 * Smile Food — admin dashboard (Settings tab: ordering switch, shop info,
 * delivery zones)
 * ===================================================================== */
'use strict';

async function loadSettings(silent) {
  if (!session) return;
  try {
    const res = await Promise.all([
      api('/rest/v1/restaurant_settings?select=*&id=eq.1&limit=1'),
      api('/rest/v1/delivery_zones?select=*&order=position.asc')
    ]);
    if (!session) return;
    S.settings = (res[0] && res[0][0]) || null;
    S.zones = sortPos(res[1] || []);
    if (S.tab === 'settings' && S.dash) renderView();
  } catch (e) {
    if (e && e.status === 401) { onAuthLost(); return; }
    if (!silent) toast(errText(e), true);
  }
}

function settingsHTML() {
  if (!S.settings) return '<div class="empty"><span class="spin"></span></div>';
  const st = S.settings;
  const shop = st.shop || {};
  const addr = shop.addr || {};
  const zones = sortPos(S.zones || []);
  const open = st.ordering_enabled !== false;
  let h = '<div class="settings">';
  h += '<div class="card"><h3 class="sec-t">' + esc(t('setOrdering')) + '</h3>' +
    '<label class="chk" style="margin:2px 0"><input type="checkbox" id="stOpen"' + (open ? ' checked' : '') + ' onchange="toggleOrdering(this.checked)">' +
    '<span id="ordStateTxt"><b>' + esc(t(open ? 'orderingOn' : 'orderingOff')) + '</b></span></label>' +
    '<p class="muted" style="margin:4px 0 0">' + esc(t('orderingHint')) + '</p></div>';
  h += '<div class="card"><h3 class="sec-t">' + esc(t('setShop')) + '</h3><div class="frm">' +
    '<div class="frow">' +
    '<div class="f"><label for="stWa">' + esc(t('fWa')) + '</label><input id="stWa" dir="ltr" inputmode="tel" value="' + esc(st.whatsapp || '') + '"><small>' + esc(t('fWaHint')) + '</small></div>' +
    '<div class="f" style="max-width:130px"><label for="stCur">' + esc(t('fCur')) + '</label><input id="stCur" value="' + esc(st.currency || 'DA') + '"></div>' +
    '</div>' +
    trioHTML('stAddr', addr) +
    '<div class="frow">' +
    '<div class="f"><label for="stLat">' + esc(t('fLat')) + '</label><input id="stLat" dir="ltr" inputmode="decimal" value="' + esc(shop.lat != null ? shop.lat : '') + '"></div>' +
    '<div class="f"><label for="stLng">' + esc(t('fLng')) + '</label><input id="stLng" dir="ltr" inputmode="decimal" value="' + esc(shop.lng != null ? shop.lng : '') + '"></div>' +
    '</div>' +
    '<div class="f"><label for="stUrl">' + esc(t('fMapUrl')) + '</label><input id="stUrl" dir="ltr" value="' + esc(shop.url || '') + '"></div>' +
    '<button type="button" class="btn prim" onclick="saveShop()">' + esc(t('save')) + '</button>' +
    '</div></div>';
  h += '<div class="card"><div class="card-h"><h3 class="sec-t" style="margin:0">' + esc(t('setZones')) + '</h3>' +
    '<button type="button" class="btn sm prim" onclick="openZoneModal()">' + esc(t('addZone')) + '</button></div>' +
    '<div id="zoneList">' + zonesHTML(zones) + '</div></div>';
  h += '</div>';
  return h;
}

function zonesHTML(zones) {
  if (!zones.length) return '<p class="muted">—</p>';
  return zones.map(function (z, i) {
    const id = esc(z.id);
    return '<div class="listrow"><div class="grow"><b>' + esc(tx(z.name)) + '</b><small>' + id + '</small></div>' +
      '<label class="feewrap"><span class="muted">' + esc(t('fFee')) + '</span>' +
      '<input class="pi" type="number" min="0" step="1" inputmode="numeric" value="' + esc(z.fee) + '" aria-label="' + esc(t('fFee')) + ' — ' + esc(tx(z.name)) + '" onchange="inlineFee(this,\'' + id + '\')"></label>' +
      '<label class="sw"><input type="checkbox"' + (z.is_active !== false ? ' checked' : '') + ' onchange="toggleZone(\'' + id + '\',this.checked)"><span>' + esc(t('fActive')) + '</span></label>' +
      '<button type="button" class="mini" title="' + esc(t('up')) + '" aria-label="' + esc(t('up')) + '"' + (i === 0 ? ' disabled' : '') + ' onclick="moveZone(\'' + id + '\',-1)">▲</button>' +
      '<button type="button" class="mini" title="' + esc(t('down')) + '" aria-label="' + esc(t('down')) + '"' + (i === zones.length - 1 ? ' disabled' : '') + ' onclick="moveZone(\'' + id + '\',1)">▼</button>' +
      '<button type="button" class="btn xs" onclick="openZoneModal(\'' + id + '\')">' + esc(t('edit')) + '</button>' +
      '<button type="button" class="btn xs danger" onclick="delZone(\'' + id + '\')">' + esc(t('del')) + '</button></div>';
  }).join('');
}

async function toggleOrdering(val) {
  const st = S.settings;
  if (!st) return;
  const old = st.ordering_enabled !== false;
  try {
    await patchRow('restaurant_settings', 'id', '1', { ordering_enabled: !!val, updated_at: new Date().toISOString() });
    st.ordering_enabled = !!val;
    const txt = $('ordStateTxt');
    if (txt) txt.innerHTML = '<b>' + esc(t(val ? 'orderingOn' : 'orderingOff')) + '</b>';
    toast(t('saved'));
  } catch (e) {
    st.ordering_enabled = old;
    renderView();
    toast(t('saveErr'), true);
  }
}

async function saveShop() {
  const st = S.settings;
  if (!st) return;
  const wa = ($('stWa').value || '').replace(/[\s+\-().]/g, '');
  if (!/^[0-9]{9,15}$/.test(wa)) { toast(t('waPhoneErr'), true); try { $('stWa').focus(); } catch (e) {} return; }
  const latS = ($('stLat').value || '').trim(), lngS = ($('stLng').value || '').trim();
  let lat = null, lng = null;
  if (latS !== '') { lat = Number(latS); if (!isFinite(lat) || lat < -90 || lat > 90) { toast(t('geoErr'), true); return; } }
  if (lngS !== '') { lng = Number(lngS); if (!isFinite(lng) || lng < -180 || lng > 180) { toast(t('geoErr'), true); return; } }
  const addr = readTrio('stAddr') || { en: '', fr: '', ar: '' };
  const shop = { lat: lat, lng: lng, url: ($('stUrl').value || '').trim(), addr: addr };
  const currency = ($('stCur').value || '').trim() || 'DA';
  try {
    await patchRow('restaurant_settings', 'id', '1', {
      shop: shop, whatsapp: wa, currency: currency, updated_at: new Date().toISOString()
    });
    st.shop = shop; st.whatsapp = wa; st.currency = currency;
    toast(t('saved'));
  } catch (e) { toast(t('saveErr'), true); }
}

/* ---------------- delivery zones ---------------- */
async function inlineFee(el, id) {
  const z = (S.zones || []).find(function (x) { return x.id === id; });
  if (!z) return;
  let v = Number(el.value);
  if (String(el.value).trim() === '' || !isFinite(v) || v < 0) {
    toast(t('invalidPrice'), true);
    el.value = z.fee;
    return;
  }
  v = Math.round(v * 100) / 100;
  const old = z.fee;
  if (Number(old) === v) { el.value = v; return; }
  z.fee = v;
  try { await patchRow('delivery_zones', 'id', id, { fee: v }); el.value = v; toast(t('saved')); }
  catch (e) { z.fee = old; el.value = old; toast(t('saveErr'), true); }
}
async function toggleZone(id, val) {
  const z = (S.zones || []).find(function (x) { return x.id === id; });
  if (!z) return;
  try { await patchRow('delivery_zones', 'id', id, { is_active: !!val }); z.is_active = !!val; toast(t('saved')); renderView(); }
  catch (e) { toast(t('saveErr'), true); renderView(); }
}
async function moveZone(id, dir) {
  const list = sortPos(S.zones || []);
  const i = list.findIndex(function (x) { return x.id === id; }), j = i + dir;
  if (i < 0 || j < 0 || j >= list.length) return;
  const tmp = list[i]; list[i] = list[j]; list[j] = tmp;
  const reqs = [];
  for (let k = 0; k < list.length; k++) {
    if (Number(list[k].position) !== k) {
      list[k].position = k;
      reqs.push(patchRow('delivery_zones', 'id', list[k].id, { position: k }));
    }
  }
  try { await Promise.all(reqs); S.zones = sortPos(list); renderView(); }
  catch (e) { toast(t('saveErr'), true); await loadSettings(true); }
}
async function delZone(id) {
  if (!confirm(t('confirmDelZone'))) return;
  try {
    await deleteRow('delivery_zones', 'id', id);
    S.zones = sortPos((S.zones || []).filter(function (z) { return z.id !== id; }));
    toast(t('removed'));
    renderView();
  } catch (e) { toast(t('saveErr'), true); }
}
function openZoneModal(id) {
  const z = id ? (S.zones || []).find(function (x) { return x.id === id; }) : null;
  const body = (!z
    ? '<div class="f"><label for="zm_id">' + esc(t('fZoneId')) + '</label><input id="zm_id" dir="ltr" maxlength="24" placeholder="jijel" autocapitalize="off" spellcheck="false"><small>' + esc(t('fZoneIdHint')) + '</small></div>'
    : '') +
    trioHTML('zm_n', z ? z.name : null) +
    '<div class="f" style="max-width:170px"><label for="zm_fee">' + esc(t('fFee')) + '</label><input id="zm_fee" type="number" min="0" step="1" inputmode="numeric" value="' + esc(z ? z.fee : '') + '" placeholder="0"></div>' +
    '<label class="chk"><input type="checkbox" id="zm_act"' + (!z || z.is_active !== false ? ' checked' : '') + '><span>' + esc(t('fActive')) + '</span></label>';
  openModal(t(z ? 'editZone' : 'newZone'), body,
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn prim" onclick="saveZone(\'' + esc(id || '') + '\')">' + esc(t('save')) + '</button>');
}
async function saveZone(id) {
  const name = readTrio('zm_n');
  if (!name) { toast(t('invalidName'), true); return; }
  const feeRaw = String($('zm_fee').value).trim();
  const fee = Number(feeRaw);
  if (feeRaw === '' || !isFinite(fee) || fee < 0) { toast(t('invalidPrice'), true); return; }
  const row = { name: name, fee: Math.round(fee * 100) / 100, is_active: $('zm_act').checked };
  try {
    if (id) {
      await patchRow('delivery_zones', 'id', id, row);
    } else {
      const zid = ($('zm_id').value || '').trim().toLowerCase();
      if (!/^[a-z0-9][a-z0-9_-]{1,23}$/.test(zid)) { toast(t('zoneIdErr'), true); return; }
      if ((S.zones || []).some(function (z) { return z.id === zid; })) { toast(t('zoneDup'), true); return; }
      row.id = zid;
      row.position = (S.zones || []).length;
      await insertRow('delivery_zones', row);
    }
    closeModal();
    toast(t('saved'));
    await loadSettings();
  } catch (e) { toast(t('saveErr'), true); }
}
