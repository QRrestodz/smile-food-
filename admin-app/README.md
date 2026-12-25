# Smile Food Admin — Android app (APK)

A tiny (~109 KB) Android wrapper around the online admin dashboard
(`https://qrrestodz.github.io/smile-food-/admin/`) with **background new-order alerts**.

**Download / install:** [`SmileFoodAdmin.apk`](SmileFoodAdmin.apk) — open it on the phone
(allow “Install unknown apps” for the browser once), or scan this page's link.
Requires **Android 7.0+** and internet. Permissions: internet, notifications, vibration,
foreground service, start at boot, location (only used when you tap **Use my location** in the
Announcements tab's area-message form — never sent to the server).

What the app adds on top of opening the site in a browser:

- its own icon + launch screen (no address bar) — looks and feels like a native app
- **Branded dialogs & message bars (v2.4.0+):** the **Update available** prompt, the
  notification and battery prompts and short permission messages use the Smile Food design —
  rounded cream card, deep-red gradient header with the restaurant logo, serif title, gold
  primary button and outlined secondary buttons; short status messages appear as rounded
  coloured bars at the bottom instead of plain system toasts.
- **Branded notifications (v2.3.1+):** the status bar shows the restaurant logo as a white
  silhouette (the chef-hat smiley — Android only allows single-colour status icons) and the
  notification shade shows the full-colour restaurant logo as the large icon
- **Announcements tab** with the location picker: the dashboard's **Use my location** button
  works inside the app (the app asks for location permission the first time you tap it; you can
  also type coordinates or use the saved restaurant location)
- **New-order notifications even when the app is closed / swiped away** — the phone rings,
  vibrates and shows a pop-up with the order number, total and delivery/pickup
- **Print** opens Android's print dialog (printer or *Save as PDF*)
- **WhatsApp** / Google Maps links open in the matching app
- a friendly “No internet” page with a Try again button
- **Update prompt:** on launch it checks `admin-app/version.json`; when a newer version is
  published it shows **Update available** → **Update now** opens the new APK download in the
  browser (install over the old app, data kept) or **Later**
- works with the phone's back button
- new-order chime is allowed to play without tapping first

## Background new-order alerts (v2.0.1 - rebuilt)

The old WebSocket/Realtime listener was replaced by a much simpler, sturdier **HTTPS polling**
system:

- **Server side:** the database function `public.watch_orders(p_since)` returns the server
  clock (`now_ms`) and only the orders created after `p_since` — just order number, total,
  type, currency and creation time (no customer details; last 24 h, max 30 rows). The old
  Realtime broadcast trigger is removed by the same SQL file.
- **Phone side:** a foreground service (`OrderWatchService`) calls that function every
  **3 seconds** over HTTPS (`WatchApi`, keep-alive connection reuse) with a partial wake
  lock. It compares the result with a cursor + list of already-seen order numbers stored on
  the phone, and for every new order posts a high-priority notification on the "New orders"
  channel, which plays the phone's **normal notification sound and vibration** (no alarm
  ringtone). The cursor uses the **server clock**, so a wrong phone clock cannot break it.
  If the phone was offline or the service was stopped, missed orders from the last 24 h are
  caught up as soon as it runs again.
- The service shows a quiet permanent **“Order alerts are on — watching for new orders”**
  notification (it switches to *connection problem* / *run supabase/order-push.sql* if the
  checks fail) with a **Test sound** action. `BootReceiver` restarts the service after reboot
  / app update and a 15-minute watchdog alarm revives it if the phone stopped it.

**One-time setup (required):** run [`../supabase/order-push.sql`](../supabase/order-push.sql) once
in Supabase → **SQL Editor** → Run. It creates `watch_orders` and removes the old trigger.
Without it the app shows *“Order alerts need setup — run supabase/order-push.sql in Supabase”*.
Re-running is safe.

**On the phone:**

1. Install v2.0.1 over the old app (same signing key → data kept), open it once.
2. On Android 13+ tap **Allow** when asked about notifications. If notifications were denied
   earlier, a dialog offers *Open settings*.
3. If asked, tap **Allow background** for the system “run in the background” prompt, and on
   Xiaomi / Huawei / Oppo / Vivo / Samsung tap **Autostart** and enable Smile Food Admin.
   A toast + test alert confirms background usage is allowed.
4. The first launch posts one *“Order alerts are working”* test alert. To test anytime:
   expand the ongoing **“Order alerts are on”** notification → **Test sound**, or tap
   **Test alert** in the dashboard header (Android app only).
5. For a test with the app closed: swipe the admin app away from recent apps, place an order
   from the customer site, and the phone should notify within ~3 seconds.

Android cannot wake an app that was **force-stopped** from Settings → Force stop; avoid Force
stop, and opening the app once re-arms everything. If sound is silent, check the phone's
notification volume and that Do Not Disturb is not blocking notifications.

> Inside the Android app the dashboard suppresses its own WebAudio chime and browser
> notification, so there is no double sound — the native service is the single alert source.

## Customer announcements & area messages (v2.3.0)

The dashboard has a new **Announcements** tab (`../admin/messages.js`, texts in
`../admin/i18n.js` EN / FR / AR) for sending notifications to the **customer** app:

- **Special events & announcements** — optional title + message (up to 500 characters), tap
  **Share**: every customer app that allowed notifications shows it within seconds.
- **Area message** — optional title + message + center latitude/longitude + area in km²
  (default 1 km² → circle radius ≈ 564 m). **Restaurant location** fills the saved shop
  coordinates; **Use my location** asks the phone for its position in the admin app. Customers
  get the notification when their phone enters the circle (checked on the phone; location is
  never sent to the server).
- **Sent messages** list: Active / Stopped / Expired, **Stop** / **Resume**, **Delete**, **Map**.
  Messages stay active for 30 days. **Stop** or **Delete** removes the message from the public
  feed, so within ~10 seconds it also disappears from customers' notification bar and from the
  in-app Alerts history (any copy still shown is cancelled); **Resume** sends it again and
  customers are notified again.

**Server side:** `../supabase/customer-messages.sql` creates the locked-down table
`public.customer_messages` and the functions `customer_messages_feed` (public, read-only feed
for the customer APK) and `admin_messages_list`, `admin_message_create`,
`admin_message_set_active`, `admin_message_delete` (admin only). Run that file once in Supabase
→ **SQL Editor** (safe to re-run; also included in `schema.sql` / `install.sql`). Without it the
tab shows a message asking to run it.

> The dashboard itself is the same live page — login, orders, menu, settings, colours, languages
(EN / FR / AR) all stay in sync with the website. Nothing is stored on the phone except the login
session and the alert cursor (last checked server time + recent order numbers).

> The APK is rebuilt from source in this folder — no analytics, no ads, no third-party libraries.

## Rebuild

Requirements: JDK 17+ (`JAVA_HOME`) and the Android command-line tools with
`platforms;android-34` + `build-tools;35.0.0` (e.g. `$env:TEMP\android-build\sdk`).

```powershell
cd admin-app
pwsh -File build.ps1            # -> SmileFoodAdmin.apk
```

- `tools/make-icons.ps1` regenerates `res/mipmap-*/ic_launcher.png` from the logo
  (`tools/icon-source.png`).
- Signing key: `..\..\smile-food-admin-signing\smilefood-admin.jks` (outside the git repo —
  **back it up**; updates must be signed with the same key). Alias `smilefood`,
  password `SmileFood-Admin-Keystore-2026`. The build script contains these defaults.
- Bump `android:versionCode` / `android:versionName` in `AndroidManifest.xml` **and** the same
  values in `version.json` (`notes` is shown in the update dialog) for each release. Apps with
  version 2.2.0+ then prompt installed phones to update when `version.json` has a higher
  `versionCode`; older installed versions must be updated manually once.

## Files

```
admin-app/
├── AndroidManifest.xml
├── src/dz/smilefood/admin/
│   ├── MainActivity.java        WebView wrapper (print, external links, offline page, permission prompts, geolocation)
│   ├── OrderWatchService.java   foreground service: polls the order feed every 3 s + notifications
│   ├── WatchApi.java            HTTPS call to the Supabase RPC public.watch_orders (plain HttpClient)
│   ├── BrandUi.java             shared brand colours, shapes, circular logo crop and rounded message bar
│   ├── BrandDialog.java         branded dialog (update / notification / battery prompts)
│   ├── BootReceiver.java        restarts the watcher after reboot / app update + 15-min watchdog
│   └── TestAlertReceiver.java   "Test sound" action on the ongoing notification
├── res/mipmap-*/ic_launcher.png launcher icons (also the notification large icon)
├── res/drawable-*/ic_stat_smile.png notification status-bar logo (white silhouette of the logo)
├── tools/make-icons.ps1, icon-source.png icon generator
├── tools/make-notif-icons.py     regenerates res/drawable-*/ic_stat_smile.png from icon-source.png (Pillow + numpy)
├── version.json                  latest version for the in-app update prompt
├── build.ps1                    build + sign (aapt2, javac, d8, zipalign, apksigner)
└── SmileFoodAdmin.apk           built app (served at /smile-food-/admin-app/…)
```

The server side of the alerts is in `../supabase/order-push.sql` (function
`public.watch_orders` + removal of the old trigger). The Supabase URL and publishable key are
duplicated in `WatchApi.java` — update them there too if the project ever changes. No
third-party libraries, no Firebase, no WebSocket. The customer-announcements functions live in
`../supabase/customer-messages.sql` (see the section above).

## Updating the app

1. Edit `MainActivity.java` (or just the website — most changes don't need a new APK).
2. Increase `versionCode` / `versionName` in `AndroidManifest.xml` and `version.json` (update
   `notes` too).
3. `pwsh -File build.ps1` → commit the new `SmileFoodAdmin.apk` and push.
4. Phones with v2.2.0+ show **Update available** when they next open the app; users install the
   new APK over the old one (same signing key → update, data kept).
