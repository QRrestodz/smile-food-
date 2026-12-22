/* =====================================================================
 * Smile Food — admin dashboard (Menu tab: categories, groups, dishes,
 * supplements, ingredients & labels)
 * ===================================================================== */
'use strict';

function groupsOf(catId) { return sortPos(S.menu.groups.filter(function (g) { return g.category_id === catId; })); }
function itemsOf(gid) { return sortPos(S.menu.items.filter(function (i) { return i.group_id === gid; })); }
function supsOf(catId) { return sortPos(S.menu.sups.filter(function (s) { return s.category_id === catId; })); }
function selCatObj() {
  const cats = sortPos(S.menu.cats);
  return cats.find(function (c) { return c.id === S.selCat; }) || cats[0] || null;
}
function ingText(it) {
  const keys = it.ingredients || [];
  return keys.map(function (k) {
    const l = S.menu.labels.find(function (x) { return x.key === k; });
    return l ? tx(l.name) : String(k);
  }).join(' · ');
}
function supPriceText(s) {
  const p = (s.prices || []).map(Number);
  if (!p.length) return '0 ' + esc(cur());
  const same = p.every(function (x) { return x === p[0]; });
  return (same ? money(p[0]) : p.map(money).join(' / ')) + ' ' + esc(cur());
}

async function loadMenu(quiet) {
  if (!session) return;
  try {
    const res = await Promise.all([
      api('/rest/v1/categories?select=*&order=position.asc'),
      api('/rest/v1/menu_groups?select=*&order=position.asc'),
      api('/rest/v1/menu_items?select=*&order=position.asc'),
      api('/rest/v1/supplements?select=*&order=position.asc'),
      api('/rest/v1/labels?select=*&order=position.asc')
    ]);
    if (!session) return;
    S.menu = {
      cats: sortPos(res[0] || []), groups: sortPos(res[1] || []), items: sortPos(res[2] || []),
      sups: sortPos(res[3] || []), labels: sortPos(res[4] || []), loaded: true
    };
    if (!S.selCat || !S.menu.cats.some(function (c) { return c.id === S.selCat; })) {
      S.selCat = S.menu.cats[0] ? S.menu.cats[0].id : null;
    }
    if (S.tab === 'menu' && S.dash) renderView();
  } catch (e) {
    if (e && e.status === 401) { onAuthLost(); return; }
    toast(errText(e), true);
    if (S.tab === 'menu' && S.dash) renderView();
  }
}

/* ---------------- rendering ---------------- */
function menuHTML() {
  if (!S.menu.loaded) return '<div class="empty"><span class="spin"></span></div>';
  const cats = sortPos(S.menu.cats), cat = selCatObj();
  let left = '<div class="card"><div class="card-h"><h3>' + esc(t('tabMenu')) + '</h3>' +
    '<button type="button" class="btn sm prim" onclick="openCatModal()">' + esc(t('addCategory')) + '</button></div>' +
    '<p class="muted" style="margin:-4px 0 8px">' + esc(t('menuNote')) + '</p>';
  if (!cats.length) left += '<p class="muted">' + esc(t('noCats')) + '</p>';
  left += '<div class="catlist">' + cats.map(function (c, i) {
    const n = S.menu.items.filter(function (x) { return x.category_id === c.id; }).length;
    const off = c.is_visible === false;
    return '<div class="catrow' + (cat && c.id === cat.id ? ' on' : '') + (off ? ' off' : '') + '">' +
      '<button type="button" class="catmain" onclick="selCat(\'' + esc(c.id) + '\')">' +
      '<span class="ce">' + esc(c.emoji || '🍽') + '</span><span class="cn">' + esc(tx(c.name)) + '</span><span class="cc">' + n + '</span></button>' +
      '<span class="catctl">' +
      '<button type="button" class="mini" title="' + esc(t('up')) + '" aria-label="' + esc(t('up')) + '"' + (i === 0 ? ' disabled' : '') + ' onclick="moveCat(\'' + esc(c.id) + '\',-1)">▲</button>' +
      '<button type="button" class="mini" title="' + esc(t('down')) + '" aria-label="' + esc(t('down')) + '"' + (i === cats.length - 1 ? ' disabled' : '') + ' onclick="moveCat(\'' + esc(c.id) + '\',1)">▼</button>' +
      '<button type="button" class="mini" title="' + esc(t(off ? 'show' : 'hide')) + '" aria-label="' + esc(t(off ? 'show' : 'hide')) + '" onclick="toggleCatVis(\'' + esc(c.id) + '\')">' + (off ? '🚫' : '👁') + '</button>' +
      '</span></div>';
  }).join('') + '</div></div>';
  const right = cat ? catEditorHTML(cat) : '<div class="card"><div class="empty" style="border:0">' + esc(t('noCatSel')) + '</div></div>';
  return '<div class="menu-layout">' + left + '<div>' + right + '</div></div>' + labelsHTML();
}
function selCat(id) { S.selCat = id; renderView(); }

function catEditorHTML(cat) {
  const groups = groupsOf(cat.id);
  let h = '<div class="card"><div class="cat-head">' +
    '<div class="cat-title"><span class="big">' + esc(cat.emoji || '🍽') + '</span><div><h2>' + esc(tx(cat.name)) + '</h2>' +
    (cat.note ? '<p>' + esc(tx(cat.note)) + '</p>' : '') + '</div></div>' +
    '<div class="cat-btns">' +
    '<button type="button" class="btn sm" onclick="openCatModal(\'' + esc(cat.id) + '\')">' + esc(t('editCat')) + '</button>' +
    '<button type="button" class="btn sm" onclick="openGroupModal(null,\'' + esc(cat.id) + '\')">' + esc(t('addGroup')) + '</button>' +
    '<button type="button" class="btn sm danger" onclick="delCat(\'' + esc(cat.id) + '\')">' + esc(t('del')) + '</button>' +
    '</div></div>';
  h += groups.map(function (g) { return groupHTML(cat, g); }).join('');
  h += supBlockHTML(cat);
  h += '</div>';
  return h;
}

function groupHTML(cat, g) {
  const groups = groupsOf(cat.id);
  const gi = groups.findIndex(function (x) { return x.id === g.id; });
  const cols = (Array.isArray(g.columns) && g.columns.length ? g.columns : ['']).map(String);
  const items = itemsOf(g.id);
  let h = '<div class="grp"><div class="grp-h">' +
    '<h4>' + (g.title ? esc(tx(g.title)) : '') + '</h4>' +
    '<div class="cols">' + cols.map(function (c) { return '<span class="tagc">' + esc(c || t('singleCol')) + '</span>'; }).join('') + '</div>' +
    '<button type="button" class="mini" title="' + esc(t('up')) + '" aria-label="' + esc(t('up')) + '"' + (gi <= 0 ? ' disabled' : '') + ' onclick="moveGroup(\'' + esc(g.id) + '\',-1)">▲</button>' +
    '<button type="button" class="mini" title="' + esc(t('down')) + '" aria-label="' + esc(t('down')) + '"' + (gi === groups.length - 1 ? ' disabled' : '') + ' onclick="moveGroup(\'' + esc(g.id) + '\',1)">▼</button>' +
    '<button type="button" class="btn xs" onclick="openGroupModal(\'' + esc(g.id) + '\')">' + esc(t('editGroup')) + '</button>' +
    '<button type="button" class="btn xs prim" onclick="openItemModal(null,\'' + esc(g.id) + '\')">' + esc(t('addItem')) + '</button>' +
    '<button type="button" class="btn xs danger" onclick="delGroup(\'' + esc(g.id) + '\')">' + esc(t('del')) + '</button>' +
    '</div>';
  h += '<div class="tscroll"><table class="itable"><thead><tr><th class="dish">' + esc(t('colDish')) + '</th>' +
    cols.map(function (c) { return '<th>' + esc(c || t('fPriceCol')) + '</th>'; }).join('') +
    '<th></th></tr></thead><tbody>';
  h += items.map(function (it) {
    const prices = Array.isArray(it.prices) ? it.prices : [];
    const ings = ingText(it);
    let row = '<tr><td class="dish"><b>' + esc(tx(it.name)) +
      (it.is_visible === false ? ' <span class="tg hid">' + esc(t('hiddenTag')) + '</span>' : '') +
      (it.is_available === false ? ' <span class="tg off">' + esc(t('soldOut')) + '</span>' : '') +
      '</b>' + (ings ? '<small>' + esc(ings) + '</small>' : '') + '</td>';
    row += cols.map(function (c, i) {
      const v = prices[i] != null ? prices[i] : 0;
      return '<td><input class="pi" type="number" min="0" step="1" inputmode="numeric" value="' + esc(v) + '" ' +
        'aria-label="' + esc(tx(it.name) + ' – ' + (c || t('fPriceCol'))) + '" ' +
        'title="' + esc(t('fPriceCol') + (c ? ' (' + c + ')' : '')) + '" ' +
        'onchange="inlinePrice(this,\'' + esc(it.id) + '\',' + i + ')"></td>';
    }).join('');
    row += '<td><div class="actcell">' +
      '<label class="sw" title="' + esc(t('swAvail')) + '"><input type="checkbox"' + (it.is_available !== false ? ' checked' : '') + ' onchange="toggleItem(\'' + esc(it.id) + '\',\'is_available\',this.checked)"><span>' + esc(t('swAvail')) + '</span></label>' +
      '<button type="button" class="mini" title="' + esc(t('edit')) + '" aria-label="' + esc(t('edit')) + '" onclick="openItemModal(\'' + esc(it.id) + '\')">✎</button>' +
      '<button type="button" class="mini" title="' + esc(t('del')) + '" aria-label="' + esc(t('del')) + '" onclick="delItem(\'' + esc(it.id) + '\')">🗑</button>' +
      '</div></td></tr>';
    return row;
  }).join('');
  h += '</tbody></table></div></div>';
  return h;
}

function supBlockHTML(cat) {
  const sups = supsOf(cat.id);
  let h = '<div class="supblock"><div class="card-h" style="margin-bottom:4px"><h4 style="margin:0">' +
    esc(cat.sides_label ? t('sidesTitle') : t('supTitle')) + '</h4>' +
    '<button type="button" class="btn xs prim" onclick="openSupModal(null,\'' + esc(cat.id) + '\')">' + esc(t('addSupplement')) + '</button></div>';
  if (!sups.length) h += '<p class="muted" style="margin:4px 0 2px">' + esc(t('noSups')) + '</p>';
  h += sups.map(function (s, i) {
    return '<div class="suprow"><span class="sn">' + esc(tx(s.name)) +
      (s.is_available === false ? ' <span class="tg off">' + esc(t('soldOut')) + '</span>' : '') + '</span>' +
      '<span class="sp">' + supPriceText(s) + '</span>' +
      '<label class="sw"><input type="checkbox"' + (s.is_available !== false ? ' checked' : '') + ' onchange="toggleSup(\'' + esc(s.id) + '\',this.checked)"><span>' + esc(t('swAvail')) + '</span></label>' +
      '<button type="button" class="mini" title="' + esc(t('up')) + '" aria-label="' + esc(t('up')) + '"' + (i === 0 ? ' disabled' : '') + ' onclick="moveSup(\'' + esc(s.id) + '\',-1)">▲</button>' +
      '<button type="button" class="mini" title="' + esc(t('down')) + '" aria-label="' + esc(t('down')) + '"' + (i === sups.length - 1 ? ' disabled' : '') + ' onclick="moveSup(\'' + esc(s.id) + '\',1)">▼</button>' +
      '<button type="button" class="btn xs" onclick="openSupModal(\'' + esc(s.id) + '\')">' + esc(t('edit')) + '</button>' +
      '<button type="button" class="btn xs danger" onclick="delSup(\'' + esc(s.id) + '\')">' + esc(t('del')) + '</button></div>';
  }).join('');
  h += '</div>';
  return h;
}

function labelsHTML() {
  const labels = sortPos(S.menu.labels);
  const rowInputs = function (l) {
    return ['en', 'fr', 'ar'].map(function (k) {
      return '<input data-l="' + k + '" dir="' + (k === 'ar' ? 'rtl' : 'ltr') + '" lang="' + k + '" placeholder="' + esc(t(k === 'en' ? 'lEn' : k === 'fr' ? 'lFr' : 'lAr')) + '" value="' + esc((l && l.name && l.name[k]) || '') + '" onkeydown="if(event.key===\'Enter\'){event.preventDefault();saveLabel(this)}">';
    }).join('');
  };
  let h = '<details class="labels"' + (S.labelsOpen ? ' open' : '') + ' ontoggle="S.labelsOpen=this.open"><summary>' + esc(t('labelsTitle')) + ' (' + labels.length + ')</summary>' +
    '<p class="muted" style="margin:8px 0 4px">' + esc(t('labelsHint')) + '</p><div class="lblwrap">' +
    labels.map(function (l) {
      return '<div class="lblrow" data-key="' + esc(l.key) + '"><code>' + esc(l.key) + '</code>' +
        '<div class="lbl-in">' + rowInputs(l) + '</div>' +
        '<button type="button" class="btn xs" onclick="saveLabel(this)">' + esc(t('save')) + '</button></div>';
    }).join('') + '</div>' +
    '<div class="lbladd" data-newlabel><input class="lblkey" data-k dir="ltr" maxlength="20" placeholder="' + esc(t('labelNewPh')) + '">' +
    '<div class="lbl-in">' + rowInputs(null) + '</div>' +
    '<button type="button" class="btn xs prim" onclick="addLabel(this)">' + esc(t('addLabel')) + '</button></div></details>';
  return h;
}

/* ---------------- generic mutation helpers ---------------- */
async function reindex(table, rows) {
  const reqs = [];
  for (let i = 0; i < rows.length; i++) {
    if (Number(rows[i].position) !== i) {
      rows[i].position = i;
      reqs.push(patchRow(table, 'id', rows[i].id, { position: i }));
    }
  }
  try { await Promise.all(reqs); return true; }
  catch (e) { toast(t('saveErr'), true); return false; }
}

/* ---------------- categories ---------------- */
async function toggleCatVis(id) {
  const c = S.menu.cats.find(function (x) { return x.id === id; });
  if (!c) return;
  const val = c.is_visible === false;
  try { await patchRow('categories', 'id', id, { is_visible: val }); c.is_visible = val; renderView(); }
  catch (e) { toast(t('saveErr'), true); }
}
async function moveCat(id, dir) {
  const list = sortPos(S.menu.cats);
  const i = list.findIndex(function (x) { return x.id === id; }), j = i + dir;
  if (i < 0 || j < 0 || j >= list.length) return;
  const tmp = list[i]; list[i] = list[j]; list[j] = tmp;
  if (await reindex('categories', list)) { S.menu.cats = sortPos(list); renderView(); }
}
async function delCat(id) {
  if (!confirm(t('confirmDelCat'))) return;
  try {
    await deleteRow('categories', 'id', id);
    if (S.selCat === id) S.selCat = null;
    S.menu.loaded = false;
    toast(t('removed'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}
function openCatModal(id) {
  const c = id ? S.menu.cats.find(function (x) { return x.id === id; }) : null;
  const body = '<div class="f" style="max-width:120px"><label for="cm_emoji">' + esc(t('fEmoji')) + '</label>' +
    '<input id="cm_emoji" value="' + esc(c ? c.emoji : '🍽') + '" maxlength="8"></div>' +
    trioHTML('cm_n', c ? c.name : null) +
    trioHTML('cm_note', c && c.note ? c.note : null) +
    '<label class="chk"><input type="checkbox" id="cm_sides"' + (c && c.sides_label ? ' checked' : '') + '><span>' + esc(t('fSides')) + '</span></label>' +
    '<label class="chk"><input type="checkbox" id="cm_vis"' + (!c || c.is_visible !== false ? ' checked' : '') + '><span>' + esc(t('fVis')) + '</span></label>';
  openModal(t(c ? 'editCat' : 'newCat'), body,
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn prim" onclick="saveCat(\'' + esc(id || '') + '\')">' + esc(t('save')) + '</button>');
}
async function saveCat(id) {
  const name = readTrio('cm_n');
  if (!name) { toast(t('invalidName'), true); return; }
  const note = readTrio('cm_note');
  const row = {
    emoji: (($('cm_emoji').value || '').trim() || '🍽'),
    name: name, note: note,
    sides_label: $('cm_sides').checked,
    is_visible: $('cm_vis').checked
  };
  try {
    if (id) {
      await patchRow('categories', 'id', id, row);
    } else {
      row.position = S.menu.cats.length;
      const res = await insertRow('categories', row);
      if (res && res[0]) S.selCat = res[0].id;
    }
    closeModal();
    toast(t('saved'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}

/* ---------------- groups ---------------- */
async function moveGroup(id, dir) {
  const g = S.menu.groups.find(function (x) { return x.id === id; });
  if (!g) return;
  const list = groupsOf(g.category_id);
  const i = list.findIndex(function (x) { return x.id === id; }), j = i + dir;
  if (i < 0 || j < 0 || j >= list.length) return;
  const tmp = list[i]; list[i] = list[j]; list[j] = tmp;
  if (await reindex('menu_groups', list)) { S.menu.groups = sortPos(S.menu.groups); renderView(); }
}
async function delGroup(id) {
  if (!confirm(t('confirmDelGroup'))) return;
  try {
    await deleteRow('menu_groups', 'id', id);
    S.menu.loaded = false;
    toast(t('removed'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}
function openGroupModal(id, catId) {
  const g = id ? S.menu.groups.find(function (x) { return x.id === id; }) : null;
  const cid = g ? g.category_id : catId;
  const body = trioHTML('gm_t', g ? g.title : null) +
    '<div class="f"><label for="gm_cols">' + esc(t('fCols')) + '</label>' +
    '<input id="gm_cols" dir="ltr" value="' + esc(g && Array.isArray(g.columns) ? g.columns.join(', ') : '') + '" placeholder="M, L, XL">' +
    '<small>' + esc(t('fColsHint')) + '</small></div>';
  openModal(t(g ? 'editGroup' : 'newGroup'), body,
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn prim" onclick="saveGroup(\'' + esc(id || '') + '\',\'' + esc(cid) + '\')">' + esc(t('save')) + '</button>');
}
async function saveGroup(id, cid) {
  const title = readTrio('gm_t');
  let cols = ($('gm_cols').value || '').split(',').map(function (s) { return s.trim(); }).filter(Boolean);
  if (!cols.length) cols = [''];
  const row = { title: title, columns: cols };
  try {
    if (id) {
      const old = S.menu.groups.find(function (x) { return x.id === id; });
      const oldLen = old && Array.isArray(old.columns) && old.columns.length ? old.columns.length : 1;
      await patchRow('menu_groups', 'id', id, row);
      if (oldLen !== cols.length) {
        const reqs = [];
        S.menu.items.filter(function (it) { return it.group_id === id; }).forEach(function (it) {
          const p = (it.prices || []).slice();
          while (p.length < cols.length) p.push(p.length ? p[p.length - 1] : 0);
          p.length = cols.length;
          reqs.push(patchRow('menu_items', 'id', it.id, { prices: p }));
        });
        if (reqs.length) await Promise.all(reqs);
      }
    } else {
      row.category_id = cid;
      row.position = groupsOf(cid).length;
      await insertRow('menu_groups', row);
    }
    closeModal();
    toast(t('saved'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}

/* ---------------- dishes ---------------- */
async function inlinePrice(el, id, idx) {
  const it = S.menu.items.find(function (x) { return x.id === id; });
  if (!it) return;
  let v = Number(el.value);
  if (String(el.value).trim() === '' || !isFinite(v) || v < 0) {
    toast(t('invalidPrice'), true);
    el.value = (it.prices && it.prices[idx] != null) ? it.prices[idx] : 0;
    return;
  }
  v = Math.round(v);
  const prices = (it.prices || []).slice();
  const old = prices[idx];
  if (Number(old) === v) { el.value = v; return; }
  prices[idx] = v;
  try {
    await patchRow('menu_items', 'id', id, { prices: prices });
    it.prices = prices;
    el.value = v;
    toast(t('saved'));
  } catch (e) {
    el.value = old != null ? old : 0;
    toast(t('saveErr'), true);
  }
}
async function toggleItem(id, field, val) {
  const it = S.menu.items.find(function (x) { return x.id === id; });
  if (!it) return;
  const patch = {}; patch[field] = !!val;
  try { await patchRow('menu_items', 'id', id, patch); it[field] = !!val; toast(t('saved')); renderView(); }
  catch (e) { toast(t('saveErr'), true); renderView(); }
}
async function delItem(id) {
  if (!confirm(t('confirmDelItem'))) return;
  try {
    await deleteRow('menu_items', 'id', id);
    S.menu.loaded = false;
    toast(t('removed'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}
function openItemModal(id, gid) {
  const it = id ? S.menu.items.find(function (x) { return x.id === id; }) : null;
  const g = S.menu.groups.find(function (x) { return x.id === (it ? it.group_id : gid); });
  if (!g) { toast(t('saveErr'), true); return; }
  const cols = (Array.isArray(g.columns) && g.columns.length ? g.columns : ['']).map(String);
  const prices = it && Array.isArray(it.prices) ? it.prices : [];
  const ings = (it && it.ingredients) || [];
  const labelKeys = S.menu.labels.map(function (l) { return l.key; });
  const custom = ings.filter(function (k) { return labelKeys.indexOf(k) === -1; });
  const body = trioHTML('im_n', it ? it.name : null) +
    '<div class="f"><label>' + esc(t('fPrices')) + '</label><div class="prow">' +
    cols.map(function (c, i) {
      return '<div class="f" style="margin:0"><label for="im_p' + i + '">' + esc(c || t('fPriceCol')) + '</label>' +
        '<input id="im_p' + i + '" type="number" min="0" step="1" inputmode="numeric" value="' + esc(prices[i] != null ? prices[i] : '') + '" placeholder="0"></div>';
    }).join('') + '</div></div>' +
    '<div class="f"><label>' + esc(t('fIngredients')) + '</label><div class="ings" id="imIngs">' +
    S.menu.labels.map(function (l) {
      return '<button type="button" class="ing' + (ings.indexOf(l.key) !== -1 ? ' on' : '') + '" data-key="' + esc(l.key) + '" onclick="this.classList.toggle(\'on\')">' + esc(tx(l.name)) + '</button>';
    }).join('') + '</div></div>' +
    '<div class="f"><label for="im_custom">' + esc(t('fCustomIng')) + '</label>' +
    '<input id="im_custom" value="' + esc(custom.join(', ')) + '" placeholder="1 L, 25 cl"></div>' +
    '<label class="chk"><input type="checkbox" id="im_av"' + (!it || it.is_available !== false ? ' checked' : '') + '><span>' + esc(t('fAvail')) + '</span></label>' +
    '<label class="chk"><input type="checkbox" id="im_vis"' + (!it || it.is_visible !== false ? ' checked' : '') + '><span>' + esc(t('fVis')) + '</span></label>';
  openModal(t(it ? 'editItem' : 'newItem'), body,
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn prim" onclick="saveItem(\'' + esc(g.id) + '\',\'' + esc(it ? it.id : '') + '\')">' + esc(t('save')) + '</button>');
}
async function saveItem(gid, id) {
  const name = readTrio('im_n');
  if (!name) { toast(t('invalidName'), true); return; }
  const g = S.menu.groups.find(function (x) { return x.id === gid; });
  if (!g) return;
  const cols = (Array.isArray(g.columns) && g.columns.length ? g.columns : ['']).map(String);
  const prices = [];
  for (let i = 0; i < cols.length; i++) {
    const el = $('im_p' + i);
    const raw = el ? String(el.value).trim() : '';
    const v = Number(raw);
    if (raw === '' || !isFinite(v) || v < 0) { toast(t('invalidPrice'), true); if (el) { try { el.focus(); } catch (e) {} } return; }
    prices.push(Math.round(v));
  }
  const ing = [];
  const on = $('ovl').querySelectorAll('#imIngs .ing.on');
  for (let i = 0; i < on.length; i++) ing.push(on[i].dataset.key);
  (($('im_custom').value || '').split(/[,،]/)).forEach(function (s) {
    s = s.trim();
    if (s && ing.indexOf(s) === -1) ing.push(s);
  });
  const row = {
    name: name, ingredients: ing, prices: prices,
    is_available: $('im_av').checked, is_visible: $('im_vis').checked
  };
  try {
    if (id) {
      await patchRow('menu_items', 'id', id, row);
    } else {
      row.category_id = g.category_id; row.group_id = gid; row.position = itemsOf(gid).length;
      await insertRow('menu_items', row);
    }
    closeModal();
    toast(t('saved'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}

/* ---------------- supplements ---------------- */
async function toggleSup(id, val) {
  const s = S.menu.sups.find(function (x) { return x.id === id; });
  if (!s) return;
  try { await patchRow('supplements', 'id', id, { is_available: !!val }); s.is_available = !!val; toast(t('saved')); renderView(); }
  catch (e) { toast(t('saveErr'), true); renderView(); }
}
async function moveSup(id, dir) {
  const s = S.menu.sups.find(function (x) { return x.id === id; });
  if (!s) return;
  const list = supsOf(s.category_id);
  const i = list.findIndex(function (x) { return x.id === id; }), j = i + dir;
  if (i < 0 || j < 0 || j >= list.length) return;
  const tmp = list[i]; list[i] = list[j]; list[j] = tmp;
  if (await reindex('supplements', list)) { S.menu.sups = sortPos(S.menu.sups); renderView(); }
}
async function delSup(id) {
  if (!confirm(t('confirmDelSup'))) return;
  try {
    await deleteRow('supplements', 'id', id);
    S.menu.loaded = false;
    toast(t('removed'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}
function openSupModal(id, catId) {
  const s = id ? S.menu.sups.find(function (x) { return x.id === id; }) : null;
  const cid = s ? s.category_id : catId;
  const body = trioHTML('sm_n', s ? s.name : null) +
    '<div class="f"><label for="sm_p">' + esc(t('fSupPrices')) + '</label>' +
    '<input id="sm_p" dir="ltr" inputmode="decimal" value="' + esc(s ? (s.prices || []).join(' / ') : '') + '" placeholder="200">' +
    '<small>' + esc(t('fSupHint')) + '</small></div>' +
    '<label class="chk"><input type="checkbox" id="sm_av"' + (!s || s.is_available !== false ? ' checked' : '') + '><span>' + esc(t('fSupAvail')) + '</span></label>';
  openModal(t(s ? 'editSup' : 'newSup'), body,
    '<button type="button" class="btn" onclick="closeModal()">' + esc(t('cancel')) + '</button>' +
    '<button type="button" class="btn prim" onclick="saveSup(\'' + esc(cid) + '\',\'' + esc(id || '') + '\')">' + esc(t('save')) + '</button>');
}
async function saveSup(cid, id) {
  const name = readTrio('sm_n');
  if (!name) { toast(t('invalidName'), true); return; }
  const parts = ($('sm_p').value || '').split(/[\/,]/).map(function (s) { return s.trim(); });
  const prices = [];
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === '' && parts.length > 1) continue;
    const v = Number(parts[i]);
    if (parts[i] === '' || !isFinite(v) || v < 0) { toast(t('invalidPrice'), true); return; }
    prices.push(Math.round(v));
  }
  if (!prices.length) prices.push(0);
  const row = { name: name, prices: prices, is_available: $('sm_av').checked };
  try {
    if (id) {
      await patchRow('supplements', 'id', id, row);
    } else {
      row.category_id = cid; row.position = supsOf(cid).length;
      await insertRow('supplements', row);
    }
    closeModal();
    toast(t('saved'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}

/* ---------------- labels ---------------- */
async function saveLabel(el) {
  const row = el.closest ? el.closest('[data-key]') : null;
  if (!row) return;
  const key = row.dataset.key;
  const l = S.menu.labels.find(function (x) { return x.key === key; });
  if (!l) return;
  const vals = {};
  row.querySelectorAll('input[data-l]').forEach(function (inp) { vals[inp.dataset.l] = (inp.value || '').trim(); });
  if (!vals.en && !vals.fr && !vals.ar) { toast(t('invalidName'), true); return; }
  const base = vals.en || vals.fr || vals.ar;
  const name = { en: base, fr: vals.fr || base, ar: vals.ar || base };
  if (l.name && l.name.en === name.en && l.name.fr === name.fr && l.name.ar === name.ar) { toast(t('saved')); return; }
  try {
    await patchRow('labels', 'key', key, { name: name });
    l.name = name;
    ['en', 'fr', 'ar'].forEach(function (k) {
      const inp = row.querySelector('input[data-l="' + k + '"]');
      if (inp) inp.value = name[k];
    });
    toast(t('saved'));
  } catch (e) { toast(t('saveErr'), true); }
}
async function addLabel(btn) {
  const row = btn.closest ? btn.closest('[data-newlabel]') : null;
  if (!row) return;
  const key = (row.querySelector('[data-k]').value || '').trim().toLowerCase();
  if (!/^[a-z0-9_]{2,20}$/.test(key)) { toast(t('labelKeyErr'), true); return; }
  if (S.menu.labels.some(function (l) { return l.key === key; })) { toast(t('labelDup'), true); return; }
  const vals = {};
  row.querySelectorAll('input[data-l]').forEach(function (inp) { vals[inp.dataset.l] = (inp.value || '').trim(); });
  if (!vals.en && !vals.fr && !vals.ar) { toast(t('invalidName'), true); return; }
  const base = vals.en || vals.fr || vals.ar;
  const name = { en: base, fr: vals.fr || base, ar: vals.ar || base };
  try {
    await insertRow('labels', { key: key, name: name, position: S.menu.labels.length });
    S.menu.loaded = false;
    toast(t('saved'));
    await loadMenu();
  } catch (e) { toast(t('saveErr'), true); }
}
