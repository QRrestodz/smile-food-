# Smile Food — Setup Guide (online orders + admin dashboard)

This guide takes the site from **offline mode** (static menu + WhatsApp orders) to **cloud mode**
(orders saved in a database, customer order tracking, admin dashboard to approve orders and edit
the menu, prices, delivery zones and shop settings).

Everything runs on **free services** — no build step, no server to maintain, no paid API keys.

```
smile food/
├── index.html          customer site (works offline AND in cloud mode)
├── config.js           ← the only file you edit to go live (Supabase URL + anon key)
├── admin/
│   ├── index.html      admin dashboard  (open  /admin/  — keep the trailing slash)
│   ├── admin.css
│   ├── i18n.js         English / French / Arabic texts
│   ├── app.js          login, orders, status flow, polling, sound, print
│   ├── menu.js         menu tab (categories, dishes, prices, supplements, labels)
│   ├── messages.js     announcements tab (share announcements & area messages to customer apps)
│   └── settings.js     settings tab (shop info, WhatsApp, ordering open/closed, zones)
├── admin-app/          Android app for the admin (source, build.ps1, SmileFoodAdmin.apk)
├── customer-app/       Android app for customers (source, build.ps1, SmileFood.apk)
├── supabase/
│   ├── install.sql     schema.sql + seed.sql combined  ← paste this one file in Supabase
│   ├── schema.sql      database tables, security rules, functions
    order-safety.sql  extra protection, trash, tracking codes, order editing (safe to re-run; already included in schema.sql / install.sql)
    customer-messages.sql  customer announcements & area messages (safe to re-run; already included in schema.sql / install.sql)
│   └── seed.sql        your current menu (14 categories, 93 dishes…)
└── dev/
    ├── mock-server.mjs local fake Supabase for trying / developing without internet
    └── build-seed.mjs  regenerates seed.sql from the menu inside index.html
```

---

## 1. Quick try without any account (mock server)

You need [Node.js](https://nodejs.org) installed (v20 or newer). From the `smile food` folder:

```powershell
cd "smile food"
node dev/mock-server.mjs
```

- Customer site: <http://localhost:54321/>
- Admin dashboard: <http://localhost:54321/admin/>
- Mock admin login: **admin@smilefood.test** / **smilefood123** *(mock only — never exists on Supabase)*

The mock server keeps everything in memory (resets when you stop it). To reset it while running:
`POST http://localhost:54321/__mock/reset`. Port is configurable: `PORT=6000 node dev/mock-server.mjs`.

To preview **offline mode** (exactly what a visitor sees with an empty `config.js`):

```powershell
$env:PORT='54322'; $env:MOCK_STATIC_ONLY='1'; node dev/mock-server.mjs
```

→ open <http://localhost:54322/> (admin dashboard is not usable in this mode).

---

## 2. Go live with Supabase (free tier)

Create a free account at <https://supabase.com> and a **New project**. Choose a region near Algeria
(e.g. Frankfurt `eu-central-1` or Paris `eu-west-3`) and save the database password you pick.

### 2.1 Create the database

In your project: **SQL Editor → New query**.

**Easiest (one paste):** open `supabase/install.sql`, paste the **whole file**, click **Run**.
It creates the database and loads your menu in one go. You should see “Success”.

*Or run the two files separately:* run `supabase/schema.sql` (creates the tables, rules and
functions), then run `supabase/seed.sql` (loads your current menu, labels, supplements, delivery
zones, shop info and WhatsApp number). `install.sql` is simply both files in one.

> Both files are safe to re-run: tables are only created if missing, policies/functions are
> replaced, and seed rows use `on conflict do nothing` so your later edits in the dashboard are
> never overwritten.

### 2.2 Create your admin account

The customer site needs **no account** (guests order with name + phone). Customers never log in;
they track an order with **order number + phone number**.

1. In Supabase: **Authentication → Users → Add user → Create new user**.
   - Enter your email + a strong password.
   - Tick **Auto Confirm User** (so Supabase does not require email confirmation).
   - *(If you don't see the checkbox, after creating the user open the user → “Confirm email”.)*
2. Still in **SQL Editor**, run (replace the email with yours):

   ```sql
   insert into public.admins (user_id)
   select id from auth.users where email = 'you@example.com';
   ```

3. **Recommended:** **Authentication → Providers (or Sign In / Up) → Email** → turn **off**
   “Allow new users to sign up”, so nobody can create accounts. Even if someone does, they get
   **no access** — only IDs listed in `public.admins` can read orders or edit the menu.

To verify: `select * from public.admins;` should show one row.
To change the password later: **Authentication → Users → … → Reset password** (or just create a
new user and add it to `admins`; to remove an admin: `delete from public.admins where user_id = '…';`).

### 2.3 Copy the API details into `config.js`

In Supabase: **Project Settings → API** (or **Connect**). Copy:

- **Project URL** → `SUPABASE_URL`  (looks like `https://abcdefghijkl.supabase.co`)
- **anon / publishable key** → `SUPABASE_ANON_KEY`

Edit `config.js`:

```js
window.SMILEFOOD_CONFIG = {
  SUPABASE_URL: "https://abcdefghijkl.supabase.co",
  SUPABASE_ANON_KEY: "eyJhbGciOi…"
};
```

- The first SQL request from each visitor loads the menu and settings from the database.
- **Never** put the `service_role` / `secret` key in `config.js` — it is public. The anon key is
  designed to be public; your data is protected by the database rules in `schema.sql`.
- If you use the newer `sb_publishable_…` key, it works the same way (both the `apikey` header and
  the `Authorization: Bearer` header are sent, as Supabase expects).

### 2.4 Publish the site

Upload / deploy the `smile food` folder to any static host: Netlify (drag-and-drop works),
Cloudflare Pages, Vercel, GitHub Pages, or classic cPanel hosting.

Required files: `index.html`, `config.js`, `admin/`. (`supabase/` and `dev/` are not needed online,
but harmless — you can leave them out.)

- Customer site: `https://your-domain/`
- Admin dashboard: `https://your-domain/admin/` ← **keep the trailing slash** (the page loads
  scripts with relative paths).

Opening `index.html` straight from disk (`file://`) may work in some browsers but is not
recommended — serve it over `http(s)://`.

### 2.5 First live check

1. Open the site → menu should appear (same 14 categories as before).
2. Add a dish → checkout → choose **Delivery** or **Pickup**, fill name + phone (+ address for
   delivery) → **Place order** → you get an order number like `SF-261222-0001`.
3. Open `/admin/` → sign in with the admin email + password → the order appears in **Orders**
   (within ~4 seconds; a chime plays and a browser notification pops up if you allow it).
4. Click **Approve**, then the next step buttons, until **Delivered / Picked up**. The customer's
   tracking screen (opened from the confirmation or the “Track my order” button in the menu header) updates step by step.

---

## 3. Day-to-day use of the dashboard

- **Orders tab**
  - Filters: *Active* (pending + in progress), *Pending* (waiting for approval), *History*
    (delivered / rejected), *All*. Search by number, name or phone.
  - Flow: **Pending → Approved or Rejected → Preparing → Out for delivery → Delivered**.
    Pickup orders: *Pending → Approved → Preparing → Delivered (picked up)*. Rejecting asks for a
    reason that the customer sees on the tracking page.
  - **Print** prints a receipt (fit for an 80 mm thermal printer — the print dialog lets you pick
    the printer and “Save as PDF”).
  - **WhatsApp** opens a chat with the customer prefilled (the site still keeps the WhatsApp
    button as an extra contact channel).
  - An order the customer edited after placing it shows a “✎ Edited” tag with the edit time.
  - **Delete history** (button next to Refresh): move old orders to the **Trash**.
    1. Press **Delete history** → choose a period — **Today** (orders placed today), **A week**
       (last 7 days) or **All** (whole order history) — **or** tick individual orders in the list
       (or *Select all*).
    2. Press **Delete**. A confirmation panel appears showing how many orders will be moved and
       warns if any of them are still active.
    3. Press **No** to cancel, or press and **hold “Hold to delete” for 3 seconds** (a red fill
       shows the progress; releasing earlier cancels). When the hold completes, the orders
       disappear from the list and go to the Trash tab (badge shows how many).
    - Deleted orders are kept in the **Trash for 3 days**, then removed permanently and
      automatically. Nothing is lost immediately if you delete by mistake.
  - **Trash tab**
    - Lists the deleted orders with their items and the time they were deleted.
    - **Restore** puts an order back in the list immediately (it is trackable again and shows
      with its original status).
    - **Delete forever** (single order) and **Empty trash** (all orders) ask for the same
      3-second **Hold to delete** confirmation and then remove the orders permanently.
    - Trashed orders are hidden from customers (their tracking code stops working) and from the
      Orders list while they are in the Trash.
  - **Required one-time step for existing projects:** in Supabase → **SQL Editor**, run
    `supabase/order-safety.sql` (creates the Trash functions, tracking codes, order editing,
    anti-fake-order limits and updates `place_order` / `delete_orders`). Safe to re-run. Fresh
    installs from `supabase/install.sql` already include it. If it was not run, the dashboard
    shows a message asking you to run it.
  - Daily totals at the top: waiting approval, in progress, orders today, delivered today.
  - Sound alert: bell button in the header toggles the “new order” chime; the browser may also ask
    permission for desktop notifications.
  - The dashboard checks for new orders every few seconds while open — leave the tab open on a
    phone/tablet/PC in the shop.
- **Menu tab**
  - Left: categories (reorder with ▲▼, show/hide eye button, add `+ Category`, edit ✎).
  - Right: for the selected category — category name/emoji/description, dish groups/sections
    (add, rename, reorder, delete + their column labels like S / L / XL), dishes table with
    **editable prices** (click a price cell, type, press Enter/Tab), sold-out toggle (⛔/✅ — the
    dish stays visible on the site but can't be ordered), hide toggle, add/edit dish (name + emoji,
    description, ingredients labels or free text, prices), **Supplements / extras** (price can be
    single or per size, e.g. `100 / 150 / 200`), and the **Ingredients labels** editor at the
    bottom (rename a label to fix a typo everywhere at once; translations per language).
  - Every change is saved immediately and appears on the customer site on the next page load.
- **Settings tab**
  - **Online ordering** on/off: when off, customers see a closed message and the WhatsApp link
    instead of the order button.
  - **Shop info**: WhatsApp number (international format without `+`, e.g. `213781673388`),
    currency, written address per language, GPS coordinates and Google Maps link.
  - **Delivery zones**: name (EN/FR/AR), fee, show/hide, delete, add. Fees and zones appear at
    checkout immediately.
- **Announcements tab** (customer notifications — works with the customer Android app v1.3.0+)
  - **Special events & announcements:** type an optional title (up to 80 characters) and a
    message (up to 500 characters), tap **Share**. Every customer app that has notifications
    allowed receives it as a notification within seconds — even when the app is closed.
  - **Area message:** type an optional title and message, set the center latitude/longitude and
    the area in km² (default `1` km² = a circle about 564 m in radius; allowed 0.01–100 km²).
    **Restaurant location** fills the restaurant's saved coordinates, **Use my location** asks
    the phone/browser for its position (in the admin Android app, allow location when asked),
    or type the coordinates manually. A customer gets the notification once when their phone
    is inside the circle (checked on the phone only — the customer's location is never sent to
    any server).
  - **Sent messages** list: each message shows Active / Stopped / Expired with its time, area
    info and a **Map** link to the center. **Stop** pauses sending and removes the message
    from customers' notification bar and in-app Alerts history within ~10 seconds (same for
    **Delete**); **Resume** sends it again. Messages stay active for 30 days. Active messages
    are checked by the customer app every ~10 seconds.
  - **Required one-time step:** in Supabase → **SQL Editor**, run
    `supabase/customer-messages.sql` (creates the locked-down `customer_messages` table and
    the feed/admin functions; safe to re-run; already included in `schema.sql` / `install.sql`).
    If it was not run, the tab shows a message asking you to run it.
- **Language**: EN / FR / AR buttons in the header (Arabic switches the whole dashboard to
  right-to-left). Your last language, tab and sound preference are remembered on that device.

---

### Android app for the phone (optional)

The dashboard can be installed as a real app on Android (about 110 KB, Android 7+):

- **Download link:** <https://qrrestodz.github.io/smile-food-/admin-app/SmileFoodAdmin.apk>
  (also linked from the bottom of the admin login page: “📲 Get the Android app (APK)”).
- On the phone: open the link → download → tap the file → allow “Install unknown apps” for the
  browser if asked → **Install** → **Open** → log in with your admin email + password.
- The app is the live dashboard wrapped in a full-screen shell (same updates as the website, no
  address bar). Printing opens Android’s print dialog (printer or *Save as PDF*); WhatsApp and
  Google Maps links open in their apps; there is a “No internet” page with *Try again*.
- **Background new-order notifications (v2.0.1 - rebuilt, HTTPS polling):** the admin app checks
  the order feed every 3 seconds in a background service, so **new orders notify, vibrate and pop
  up even when the app is closed or swiped away** (and after a phone reboot). The notification
  shows the order number, total and Delivery / Pickup.
  - **Required one-time step:** in Supabase → **SQL Editor**, run `supabase/order-push.sql`
    (creates the `watch_orders` function and removes the old Realtime trigger). Safe to re-run.
    If it was not run, the ongoing notification says *“Order alerts need setup — run
    supabase/order-push.sql in Supabase”*.
  - When the app asks for notification permission, tap **Allow**. A quiet “Order alerts are on —
    watching for new orders” notification stays in the status bar while the watcher runs
    (required by Android); it changes to *connection problem* if the phone is offline.
  - Each new order plays the phone’s **normal notification sound**, vibrates in a distinct
    pattern and shows the pop-up notification. The status bar shows the **Smile Food logo**
    (chef-hat smiley, single-colour as Android requires) and the notification shade shows the
    full-colour restaurant logo next to the alert. After installing version 2.0.1 the app posts one
    **“Order alerts are working”** test alert. To test anytime: pull down the status bar, expand
    the ongoing notification and tap **Test sound**, or tap **Test alert** in the dashboard
    header. If even that is silent, check that notification volume is not zero and that Do Not
    Disturb is not blocking notifications. On Android 13+ the app asks for notification
    permission on first launch; if it was denied, it offers *Open settings*.
  - **Keep it alive in the background:** on launch the app shows a *“Keep order alerts running”*
    dialog → tap **Allow background** and allow it (or set *Settings → Apps → Smile Food Admin →
    Battery → Unrestricted*); on Xiaomi / Huawei / Oppo / Vivo also tap **Autostart** and enable
    Smile Food Admin. A 15-minute watchdog alarm restarts the watcher if the phone stops it.
    Avoid *Force stop* in Settings — Android does not allow any app to restart after a force
    stop until it is opened again. Opening the app once re-arms everything.
  - If alerts still stop when the app is swiped away, check whether the permanent “Order alerts
    are on” notification is still in the status bar — if it disappeared, the phone’s battery /
    autostart settings are killing the background service.
  - The order feed returns only order number, total, type, currency and creation time (no
    customer name/phone/address).
- **Automatic update prompt (v2.2.0+):** on opening the app it checks `admin-app/version.json`;
  when a newer version is published it shows a branded **Update available** card (v2.4.0+:
  deep-red header with the restaurant logo, gold **Update now** button) — **Update now** opens
  the new APK download in the browser (install over the old app — your login and data stay)
  and **Later** closes it. Offline or unchanged versions show nothing. The notification and
  battery prompts and short permission messages use the same branded style (v2.4.0+).
- **Announcements tab location picker (v2.3.0+):** **Use my location** in the area-message form
  works inside the app; the first time you tap it Android asks to allow location (approximate
  is enough). The location is only used to fill the latitude/longitude fields.
- **iPhone:** APK files don’t install on iOS — open the admin link in Safari and use
  *Share → Add to Home Screen* instead.
- Source, build script and signing notes: `admin-app/README.md`. The signing key lives outside the
  repository (`smile-food-admin-signing/`) — **back it up**; future updates must use the same key.

### Android app for customers (optional)

Customers can install the menu & online ordering as an app too (about 97 KB, Android 7+):

- **Download link:** <https://qrrestodz.github.io/smile-food-/customer-app/SmileFood.apk>
  (also a “Get our Android app” card on the welcome page of the site, in EN / FR / AR).
- **New icon (v1.1.0):** a smiling chef hat in cream and gold on a deep red background — bold,
  high contrast and easy to spot on the home screen.
- **Automatic update prompt (v1.2.0+):** when a newer version is published, opening the app
  shows a **branded Update available card** (v1.4.0+: deep-red header with the restaurant
  logo, gold **Update now** button) — **Update now** opens the APK download in the browser
  (install over the old app; your order history is kept) and **Later** closes it. Offline or
  unchanged versions show nothing.
- **Notification history (v1.4.0+):** a **bell button** (**Alerts** / **Alertes** /
  **التنبيهات**) sits in the header of the welcome page and of the menu. Tapping it opens the
  in-app notification history: every announcement and nearby offer the customer received,
  still readable even if they swiped it away or cleared the notification bar by mistake.
  - When the restaurant **stops or deletes** the message in the dashboard (or it expires
    after 30 days), it **disappears from the history within ~10 seconds** — and any copy
    still in the notification bar is removed too. **Resume** sends it again.
  - The history is stored on the phone only and is shown in the site's language (EN / FR /
    AR, right-to-left in Arabic). When it is empty it shows an “No notifications yet” card.
- **Branded dialogs & message bars (v1.4.0+):** the **Update available**, permission and
  background/battery prompts, and short permission messages now use the Smile Food design —
  rounded cream card, deep-red header with the restaurant logo, serif title, gold primary
  button and outlined secondary buttons; short messages slide in as rounded coloured bars at
  the bottom instead of plain system toasts.
- **Announcements & nearby offers (v1.3.0+):** on first launch the app asks to **Allow
  notifications** and **Allow location**. It then keeps a quiet ongoing notification
  (“Smile Food — Announcements & nearby offers are on”) and checks the restaurant's messages
  every ~10 seconds, even when the app is closed or swiped away:
  - **Announcements** from the dashboard's Announcements tab appear as notifications with the
    phone's normal notification sound and vibration. The status bar shows the **Smile Food
    logo** (chef-hat smiley, single-colour as Android requires) and the notification shade
    shows the full-colour restaurant logo next to the message.
  - **Area messages** appear once when the phone is inside the circle set in the dashboard.
    Location is checked on the phone only and never sent to any server. If location is denied,
    announcements still work but area offers do not.
  - After allowing, a welcome notification confirms it works; keep alerts running by tapping
    **Allow background** (and **Autostart** on Xiaomi/Huawei/Oppo/Vivo) when asked. If
    permissions were denied, the app offers **Open settings** at most once a day.
  - **Required one-time step on Supabase:** run `supabase/customer-messages.sql` (see the
    Announcements tab above).
- Same live site in a full-screen shell: no address bar, own icon (Smile Food), call buttons open
  the phone dialer, WhatsApp opens WhatsApp, map links open Google Maps, “No internet” page with
  *Try again*. Cart, order history and tracking work as on the website.
- Inside the app, the “Get our Android app” card is hidden automatically.
- Source, build script and notes: `customer-app/README.md`. Signed with the same key as the admin
  app. On iPhone, customers use Safari → *Share → Add to Home Screen*.

**Releasing an app update:** each app folder has a `AndroidManifest.xml` (`versionCode` /
`versionName`) and a `version.json` with the same values next to its APK. For a release: raise
`versionCode` and `versionName` in both files, change the `notes` text if wanted, run
`build.ps1` in that folder, commit and push. Apps running v1.2.0 / v2.2.0 or newer then ask
users to update automatically; apps installed before that need one manual reinstall first.
Current versions: customer app **1.4.0** (versionCode 6), admin app **2.4.0** (versionCode 13).

## 4. Menu & price edits — what’s possible

| Task | Where |
|---|---|
| Change a price | Menu tab → click the price in the dish row → Enter |
| Mark a dish sold out / back in stock | Menu tab → pill button in the dish row |
| Hide a dish without deleting it | Menu tab → eye button in the dish row |
| Add / rename / reorder / delete dish | Menu tab → `+ Dish` / ✎ / ▲▼ / Delete |
| Add / edit / hide / reorder category | Menu tab → category list (left) |
| Add a size column (S / L / XL…) | Menu tab → group header ✎ → edit its price columns, or `+ Group` |
| Change / add ingredient labels | Menu tab → dish modal (labels) and the Ingredients labels editor |
| Category extras / sides (supplements) | Menu tab → Supplements block under the category |
| Delivery zones & fees | Settings tab → Delivery zones |
| WhatsApp number, currency, address, map pin | Settings tab → Shop information |
| Close online ordering (e.g. end of day) | Settings tab → Online ordering |

---

## 5. How it works (for the curious / your future developer)

- **Customer site** (`index.html`): if `config.js` has both values, it fetches the menu + settings
  through Supabase’s REST API and rebuilds the menu in memory — the rest of the page (cart,
  checkout sheet, tracking) is the same code as before. If `config.js` is empty, nothing changes:
  static menu + WhatsApp checkout, and the old `?edit=1` local edit mode still works.
- **Placing an order** goes through the database function `place_order(p jsonb)`: it **recomputes
  every price on the server** from the menu tables, validates zone, delivery fee, phone and item
  availability, then saves the order and returns its number and its **private tracking code**.
  A tampered price in the browser is ignored.
- **Tracking code:** each order gets a random 64-character code (shown once on the confirmation
  screen and kept on the customer's device in “Your recent orders”, also usable as a
  `?track=<code>` link). `track_order(p_token)` returns the order and its items only for a valid
  code — the order number and phone number alone are no longer enough, so nobody can look up
  other customers' details.
- **Editing an order:** the customer can change items, notes, address or zone from the tracking
  screen while the order is *Pending*, *Approved* or *Preparing* (`edit_order(p_token, p)`).
  Prices are recomputed on the server; the delivery address/zone are kept if not sent. Once the
  order is *Out for delivery*, *Delivered* or *Rejected* the button is hidden and the server
  refuses edits (`NOT_EDITABLE`).
- **Anti-fake-order protection (server-side):**
  - A hidden honeypot field in the checkout form; bots that fill it are rejected.
  - Each checkout carries a one-time `client_ref` (UUID): double-taps or retries return the same
    order instead of creating duplicates.
  - Limits per IP address and per phone number: at most 1 order per 20 seconds and 5 orders per
    10 minutes from the same phone; 12 order attempts per 10 minutes from the same IP; at most
    **3 active orders** (pending / approved / preparing / out for delivery) per phone number.
  - A phone number with 4 or more rejected orders in the last 24 hours is temporarily blocked.
  - Tracking requests are limited to 40 per minute per IP and 30 per minute per tracking code, so
    guessing codes is impractical.
  - Customers see a clear message (EN / FR / AR) when a limit is hit.
- **Admin** signs in with Supabase Auth (email + password). The session is stored in the browser
  (`localStorage`) and refreshed automatically; only users in `public.admins` pass the
  `is_admin()` check. Status changes go through `update_order_status`, which enforces valid
  transitions. Deleting orders goes through `delete_orders` (admin-only, also checked with
  `is_admin()`): orders are soft-deleted (`deleted_at`) into the Trash, hidden from the customer
  site and from `watch_orders`, and permanently purged after 3 days (`purge_trash`). `trash_list`,
  `trash_restore`, `trash_delete` and `trash_empty` are admin-only as well.
- **New-order alerts**: the dashboard polls orders every ~4 s (`limit 200`) and compares a
  signature; a WebAudio chime + optional browser Notification fire for new pending orders.
  No WebSocket/Realtime dependency.
- **Security summary**: the anon key can read only the public menu (visible rows), settings,
  place an order (rate-limited) and track/edit one order with its private tracking code. It
  cannot read/write orders or menu content; all writes require an authenticated admin listed in
  `admins`. The old number+phone tracking function was removed.

---

## 6. Testing locally before going live

The repository ships with three test suites that run against the mock server (they need Node 20+
and a local Chrome for the browser ones — they are development tools for your developer, not
needed for the site itself):

- API tests: database rules, price recomputation, order flow, admin auth, menu CRUD.
- Browser tests: offline mode, customer cloud flow, tracking, admin orders flow, menu tab,
  settings tab, Arabic/French.

Ask your developer to re-run them after any change.

---

## 7. Troubleshooting

| Symptom | Fix |
|---|---|
| Site still uses static menu / WhatsApp only | `config.js` has empty values or wasn't uploaded. Hard-refresh (Ctrl+F5). |
| Admin login says wrong email/password | User doesn’t exist in Authentication → Users, or password typo. Recreate / reset in Supabase. |
| Admin login says “not an admin / not authorised” | The user exists but isn’t in `public.admins` — run the `insert into public.admins …` SQL from §2.2. |
| “Email not confirmed” error at login | In Authentication → Users → user → confirm the email (or recreate with Auto Confirm ticked). |
| Orders don’t appear in the dashboard | Supabase project may be paused (free tier pauses after ~1 week of inactivity — open the Supabase dashboard to resume). Otherwise check you are on the Orders tab and the project URL in `config.js`. |
| Customer can’t find their order | They need the **tracking code** they received when ordering (it is kept on their device in “Your recent orders”, or they can open the `?track=<code>` link). Without the code the order can’t be looked up (by design). |
| “Too many attempts” / order blocked | Anti-fake-order limits: wait a few minutes (or call the shop). A phone number with repeated rejected orders is blocked for 24 hours. |
| Order vanished after “Delete history” | It is in the **Trash** tab for 3 days — press **Restore**. After 3 days it is removed automatically. |
| Editing button missing on tracking | Orders can only be edited while Pending, Approved or Preparing; once out for delivery it is locked. |
| Site CORS / network errors | Check `SUPABASE_URL` has no trailing slash issues (both work) and the project is not paused. |
| Dashboard tab shows old menu after editing | Customer page reloads menu on page load; just refresh the customer page. |
| Free tier limits | Supabase free: 500 MB database, 50k monthly active auth users, project pauses after 1 week idle. For a small restaurant these are far above normal use. |
| Backup | Supabase Dashboard → Table Editor / Database backups, or export the `orders` table to CSV from the dashboard. |

---

## 8. If you ever change the menu seed

`supabase/seed.sql` was generated from the menu that lives in `index.html`. To regenerate after
changing the static menu (offline base):

```powershell
cd "smile food"
node dev/build-seed.mjs
```

This rewrites `supabase/seed.sql` and `dev/mock/seed.json`. Then re-run the new `seed.sql` in the
Supabase SQL editor (existing rows are kept — `on conflict do nothing`). Rows you deleted in the
dashboard can be re-created by the seed, so only do this when you really want the static menu
pushed to the database.
