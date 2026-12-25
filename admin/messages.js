/* =====================================================================
 * Smile Food - admin dashboard (Announcements tab)
 * ---------------------------------------------------------------------
 * Sends two kinds of notifications to the customer Android app (which
 * keeps checking for them in the background):
 *   - Announcements: a title/message shared with every customer.
 *   - Area messages: a message shown when the customer enters a circle
 *     (center latitude/longitude + area in km2, 1 km2 by default).
 * The customer APK only reads the public feed (customer_messages_feed);
 * admin RPCs below require a signed-in admin (see customer-messages.sql).
 * ===================================================================== */
'use strict';

function msgErrText(e) {
  if (e && (e.pgcode === 'PGRST202' || /could not find the function/i.test(String(e.message || '')))) return t('msgNeedSql');
  if (e && e.code === 'NETWORK') return t('netErr');
  return t('msgErr');
}

async function loadMessages(silent) {
  if (!session) return;
  try {
    const res = await api('/rest/v1/rpc/admin_messages_list', { method: 'POST', body: {} });
    if (!session) return;
    S.msgs = Array.isArray(res && res.messages) ? res.messages : [];
    S.msgsLoaded = true;
    S.msgsErr = '';
    if (S.dash && S.tab === 'messages') renderMessagesList();
  } catch (e) {
    if (!session) return;
    if (e && e.status === 401) { onAuthLost(); return; }
    S.msgsLoaded = true;
    S.msgsErr = msgErrText(e);
    if (S.dash && S.tab === 'messages') renderMessagesList();
    if (!silent) toast(S.msgsErr, true);
  }
}

function geoRadiusText(area) {
  area = Number(area);
  if (!isFinite(area) || area <= 0) return t('geoRadiusBad');
  return tf('geoRadiusHint', { m: Math.round(Math.sqrt(area * 1000000 / Math.PI)), km: area });
}
function updateGeoRadius() {
  const a = $('geoArea'), el = $('geoRadius');
  if (el) el.textContent = geoRadiusText(a ? a.value : 1);
}
function syncMsgButtons() {
  const b = $('msgShareBtn');
  if (b) {
    b.disabled = !!S.msgBusy;
    b.textContent = '📣 ' + t(S.msgBusy ? 'sharing' : 'share');
  }
  const g = $('geoShareBtn');
  if (g) {
    g.disabled = !!S.geoBusy;
    g.textContent = '📍 ' + t(S.geoBusy ? 'sharing' : 'geoShare');
  }
}

function messagesHTML() {
  let h = '<div class="messages">';

  // Announcement (all customers)
  h += '<div class="card"><h3 class="sec-t">' + esc(t('annTitle')) + '</h3>' +
    '<p class="muted msg-hint">' + esc(t('annHint')) + '</p>' +
    '<div class="frm">' +
      '<div class="f"><label for="msgTitle">' + esc(t('msgTitleL')) + '</label>' +
        '<input id="msgTitle" type="text" maxlength="80" placeholder="' + esc(t('msgTitlePh')) + '"></div>' +
      '<div class="f"><label for="msgBody">' + esc(t('msgBodyL')) + '</label>' +
        '<textarea id="msgBody" rows="3" maxlength="500" placeholder="' + esc(t('msgBodyPh')) + '"></textarea></div>' +
      '<button type="button" class="btn prim" id="msgShareBtn" onclick="shareAnnouncement()"' + (S.msgBusy ? ' disabled' : '') + '>📣 ' + esc(t(S.msgBusy ? 'sharing' : 'share')) + '</button>' +
    '</div></div>';

  // Area message (customers entering a circle)
  h += '<div class="card"><h3 class="sec-t">📍 ' + esc(t('geoTitle')) + '</h3>' +
    '<p class="muted msg-hint">' + esc(t('geoHint')) + '</p>' +
    '<div class="frm">' +
      '<div class="f"><label for="geoTitle">' + esc(t('msgTitleL')) + '</label>' +
        '<input id="geoTitle" type="text" maxlength="80" placeholder="' + esc(t('geoTitlePh')) + '"></div>' +
      '<div class="f"><label for="geoBody">' + esc(t('msgBodyL')) + '</label>' +
        '<textarea id="geoBody" rows="3" maxlength="500" placeholder="' + esc(t('geoBodyPh')) + '"></textarea></div>' +
      '<div class="frow">' +
        '<div class="f"><label for="geoLat">' + esc(t('fLat')) + '</label>' +
          '<input id="geoLat" type="number" inputmode="decimal" step="any" min="-90" max="90" dir="ltr" placeholder="36.8200" oninput="updateGeoRadius()"></div>' +
        '<div class="f"><label for="geoLng">' + esc(t('fLng')) + '</label>' +
          '<input id="geoLng" type="number" inputmode="decimal" step="any" min="-180" max="180" dir="ltr" placeholder="5.7660" oninput="updateGeoRadius()"></div>' +
        '<div class="f"><label for="geoArea">' + esc(t('geoArea')) + '</label>' +
          '<input id="geoArea" type="number" inputmode="decimal" step="0.1" min="0.01" max="100" dir="ltr" value="1" oninput="updateGeoRadius()"></div>' +
      '</div>' +
      '<div class="geo-tools">' +
        '<button type="button" class="btn sm" onclick="useShopLocation()">🏠 ' + esc(t('useShopLoc')) + '</button>' +
        '<button type="button" class="btn sm" id="geoLocBtn" onclick="useMyLocation()">📍 ' + esc(t('useMyLoc')) + '</button>' +
      '</div>' +
      '<p class="muted geo-radius" id="geoRadius">' + esc(geoRadiusText(1)) + '</p>' +
      '<button type="button" class="btn prim" id="geoShareBtn" onclick="shareGeoMessage()"' + (S.geoBusy ? ' disabled' : '') + '>📍 ' + esc(t(S.geoBusy ? 'sharing' : 'geoShare')) + '</button>' +
    '</div></div>';

  // Sent messages (active, stopped, expired)
  h += '<div class="card"><div class="card-h"><h3 class="sec-t" style="margin:0">' + esc(t('msgSentTitle')) + '</h3>' +
    '<button type="button" class="btn sm" onclick="loadMessages()">' + esc(t('refresh')) + '</button></div>' +
    '<div id="msgList" class="msg-list">' + messagesListHTML() + '</div></div>';

  h += '</div>';
  return h;
}

function useShopLocation() {
  const shop = (S.settings && S.settings.shop) || {};
  if (shop.lat == null || shop.lng == null) { toast(t('noShopLoc'), true); return; }
  const lat = Number(shop.lat), lng = Number(shop.lng);
  if (!isFinite(lat) || !isFinite(lng)) { toast(t('noShopLoc'), true); return; }
  const la = $('geoLat'), ln = $('geoLng');
  if (la) la.value = String(lat);
  if (ln) ln.value = String(lng);
  updateGeoRadius();
}

function useMyLocation() {
  if (!navigator.geolocation) { toast(t('geoDenied'), true); return; }
  const btn = $('geoLocBtn');
  if (btn) { btn.disabled = true; btn.textContent = '📍 ' + t('locating'); }
  navigator.geolocation.getCurrentPosition(function (pos) {
    if (S.tab !== 'messages' || !S.dash) return;
    const b = $('geoLocBtn');
    if (b) { b.disabled = false; b.textContent = '📍 ' + t('useMyLoc'); }
    const lat = pos && pos.coords ? Number(pos.coords.latitude) : NaN;
    const lng = pos && pos.coords ? Number(pos.coords.longitude) : NaN;
    if (!isFinite(lat) || !isFinite(lng)) { toast(t('geoDenied'), true); return; }
    const la = $('geoLat'), ln = $('geoLng');
    if (la) la.value = lat.toFixed(6);
    if (ln) ln.value = lng.toFixed(6);
    updateGeoRadius();
    toast(t('geoFilled'));
  }, function () {
    if (S.tab !== 'messages' || !S.dash) return;
    const b = $('geoLocBtn');
    if (b) { b.disabled = false; b.textContent = '📍 ' + t('useMyLoc'); }
    toast(t('geoDenied'), true);
  }, { enableHighAccuracy: true, timeout: 15000, maximumAge: 60000 });
}

async function shareAnnouncement() {
  if (S.msgBusy || !session) return;
  const title = (($('msgTitle') || {}).value || '').trim();
  const body = (($('msgBody') || {}).value || '').trim();
  if (!body || body.length > 500 || title.length > 80) { toast(t('msgBadInput'), true); return; }
  S.msgBusy = true;
  syncMsgButtons();
  try {
    await api('/rest/v1/rpc/admin_message_create', {
      method: 'POST',
      body: { p_kind: 'announcement', p_body: body, p_title: title || null }
    });
    S.msgBusy = false;
    if ($('msgTitle')) $('msgTitle').value = '';
    if ($('msgBody')) $('msgBody').value = '';
    syncMsgButtons();
    toast(t('msgShared'));
    await loadMessages(true);
  } catch (e) {
    S.msgBusy = false;
    syncMsgButtons();
    if (e && e.status === 401) { onAuthLost(); return; }
    toast(msgErrText(e), true);
  }
}

async function shareGeoMessage() {
  if (S.geoBusy || !session) return;
  const title = (($('geoTitle') || {}).value || '').trim();
  const body = (($('geoBody') || {}).value || '').trim();
  const latS = (($('geoLat') || {}).value || '').trim();
  const lngS = (($('geoLng') || {}).value || '').trim();
  const areaS = (($('geoArea') || {}).value || '').trim() || '1';
  if (!body || body.length > 500 || title.length > 80) { toast(t('msgBadInput'), true); return; }
  const lat = Number(latS), lng = Number(lngS), area = Number(areaS);
  if (latS === '' || lngS === '' || !isFinite(lat) || !isFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
    toast(t('geoErr'), true);
    return;
  }
  if (!isFinite(area) || area < 0.01 || area > 100) { toast(t('geoAreaErr'), true); return; }
  S.geoBusy = true;
  syncMsgButtons();
  try {
    await api('/rest/v1/rpc/admin_message_create', {
      method: 'POST',
      body: { p_kind: 'geo', p_body: body, p_title: title || null, p_lat: lat, p_lng: lng, p_area_km2: area }
    });
    S.geoBusy = false;
    if ($('geoTitle')) $('geoTitle').value = '';
    if ($('geoBody')) $('geoBody').value = '';
    syncMsgButtons();
    toast(t('geoShared'));
    await loadMessages(true);
  } catch (e) {
    S.geoBusy = false;
    syncMsgButtons();
    if (e && e.status === 401) { onAuthLost(); return; }
    toast(msgErrText(e), true);
  }
}

function msgKindLabel(kind) { return t(kind === 'geo' ? 'msgKindGeo' : 'msgKindAnn'); }

function messagesListHTML() {
  if (!S.msgsLoaded) return '<div class="empty"><span class="spin"></span></div>';
  const rows = S.msgs || [];
  if (S.msgsErr && !rows.length) return '<div class="empty">' + esc(S.msgsErr) + '</div>';
  if (!rows.length) return '<div class="empty">' + esc(t('noMessages')) + '</div>';
  return rows.map(function (m) {
    const expired = Number(m.expires_ms) > 0 && Number(m.expires_ms) <= Date.now();
    const active = m.active !== false;
    const busy = S.msgRowBusy === m.id;
    let status, cls;
    if (expired) { status = t('msgExpired'); cls = 'off'; }
    else if (active) { status = t('msgActive'); cls = 'on'; }
    else { status = t('msgStopped'); cls = 'off'; }
    const title = m.title ? esc(m.title) + ' — ' : '';
    let meta = '<span class="msg-kind">' + esc(msgKindLabel(m.kind)) + '</span>' +
      '<span class="msg-state ' + cls + '">' + esc(status) + '</span>' +
      '<span>' + esc(fmtDT(m.created_ms)) + '</span>';
    if (m.kind === 'geo' && m.center_lat != null && m.center_lng != null) {
      const lat = Number(m.center_lat), lng = Number(m.center_lng);
      const area = Number(m.area_km2) || 0, rad = Math.round(Number(m.radius_m) || 0);
      meta += '<span>' + esc(tf('msgGeoMeta', { km: area, m: rad })) + '</span>';
      meta += '<a href="https://www.google.com/maps/search/?api=1&query=' +
        encodeURIComponent(lat.toFixed(6) + ',' + lng.toFixed(6)) +
        '" target="_blank" rel="noopener">' + esc(t('msgMap')) + '</a>';
    }
    let actions = '';
    if (!expired) {
      actions += '<button type="button" class="btn xs' + (active ? ' danger' : '') + '" onclick="toggleMessage(\'' + esc(m.id) + '\',' + (active ? 'false' : 'true') + ')"' + (busy ? ' disabled' : '') + '>' + esc(t(active ? 'msgStop' : 'msgResume')) + '</button>';
    }
    actions += '<button type="button" class="btn xs danger" onclick="deleteMessage(\'' + esc(m.id) + '\')"' + (busy ? ' disabled' : '') + '>' + esc(t('del')) + '</button>';
    return '<div class="listrow msg-row">' +
      '<div class="grow"><b>' + title + '</b>' +
        '<div class="msg-body">' + esc(m.body || '') + '</div>' +
        '<small class="msg-meta">' + meta + '</small></div>' +
      '<div class="msg-actions">' + actions + '</div></div>';
  }).join('');
}

function renderMessagesList() {
  if (S.tab !== 'messages' || !S.dash) return;
  const el = $('msgList');
  if (el) el.innerHTML = messagesListHTML();
  syncMsgButtons();
  updateGeoRadius();
}

async function toggleMessage(id, active) {
  if (!session || S.msgRowBusy) return;
  S.msgRowBusy = id;
  renderMessagesList();
  try {
    await api('/rest/v1/rpc/admin_message_set_active', { method: 'POST', body: { p_id: id, p_active: !!active } });
    const m = (S.msgs || []).find(function (x) { return x.id === id; });
    if (m) m.active = !!active;
    S.msgRowBusy = null;
    renderMessagesList();
    toast(t('saved'));
  } catch (e) {
    S.msgRowBusy = null;
    renderMessagesList();
    if (e && e.status === 401) { onAuthLost(); return; }
    toast(msgErrText(e), true);
  }
}

async function deleteMessage(id) {
  if (!session || S.msgRowBusy) return;
  if (!confirm(t('confirmDelMsg'))) return;
  S.msgRowBusy = id;
  renderMessagesList();
  try {
    await api('/rest/v1/rpc/admin_message_delete', { method: 'POST', body: { p_id: id } });
    S.msgs = (S.msgs || []).filter(function (x) { return x.id !== id; });
    S.msgRowBusy = null;
    renderMessagesList();
    toast(t('removed'));
  } catch (e) {
    S.msgRowBusy = null;
    renderMessagesList();
    if (e && e.status === 401) { onAuthLost(); return; }
    toast(msgErrText(e), true);
  }
}
