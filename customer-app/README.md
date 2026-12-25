# Smile Food — customer Android app (APK)

A tiny Android wrapper around the customer website
(`https://qrrestodz.github.io/smile-food-/`). Shown as a “Get our Android app” card on the
welcome page of the website (`index.html` → welcome screen → links to `customer-app/SmileFood.apk`).

**Download / install:** [`SmileFood.apk`](SmileFood.apk) — open on an Android phone
(allow “Install unknown apps” for the browser once). Requires **Android 7.0+** and internet.
Permissions: internet, notifications, **location** (checked on the phone only to detect when
you enter an area with an offer — never sent to us), vibration, foreground service, start at
boot, ignore battery optimizations (optional, asked to keep alerts running).

What the app adds on top of the website:

- own launcher icon (chef-hat emblem) + full-screen view (no address bar, no browser)
- **Branded notifications (v1.3.1+):** the status bar shows the restaurant logo as a white
  silhouette (the chef-hat smiley — Android only allows single-colour status icons) and the
  notification shade shows the full-colour restaurant logo as the large icon
- **Announcements & nearby offers (v1.3.0+):** background notifications from the restaurant
  (see below)
- **Call us** numbers open the phone dialer, **WhatsApp** opens WhatsApp, map links open Maps
- **No internet** → friendly page with a “Try again” button
- **Update prompt:** on launch it checks `customer-app/version.json`; when a newer version is
  published it shows **Update available** → **Update now** opens the new APK download in the
  browser (install over the old app, data kept) or **Later**
- back button support; cart, order history and tracking work exactly as on the site
  (same localStorage, same live menu from Supabase)
- the “Get our Android app” card is hidden inside the app

Like the admin app, it just loads the live website, so menu, prices, ordering and languages
(EN / FR / AR) update automatically without rebuilding the APK.

## Announcements & area offers (v1.3.0+)

The admin sends messages from the dashboard's **Announcements** tab. The customer app checks
the public, read-only feed `customer_messages_feed` every **10 seconds** in a foreground
service (`CustomerAlertService`, keep-alive HTTPS, partial wake lock) and also registers for
location updates:

- **Announcement** → shown once as a notification on the “Announcements & offers” channel with
  the phone's normal notification sound and vibration (Chrome-style pop-up).
- **Area message** → the circle (center + radius) comes from the server; the app checks the
  phone's own location and shows the notification once when the phone is inside the circle.
  Location is compared on the phone only — nothing about the customer or their location is
  ever sent to any server.
- Already-seen message IDs and the last location are stored on the phone; each message alerts
  once. A low-importance ongoing *“Smile Food — Announcements & nearby offers are on”*
  notification keeps the service alive (required by Android). `CustomerBootReceiver` restarts
  it after reboot / app update and a 15-minute watchdog alarm revives it if the phone stops it.
- On first launch the app asks to **Allow notifications** and **Allow location**, then posts a
  one-time welcome notification and offers to keep alerts running in the background (Allow
  background / Autostart). Area offers need location allowed; announcements work without it.
  If permissions were denied, the app offers an *Open settings* shortcut once a day.
- **One-time setup on Supabase:** run `../supabase/customer-messages.sql` once in the SQL
  Editor (safe to re-run; included in `schema.sql` / `install.sql`). Without it the ongoing
  notification says *“Alerts need setup”*.
- The feed only returns active messages from the last 30 days (max 50): id, kind, title, body,
  center coordinates, area/radius and timestamps.

## Rebuild

Requirements: JDK 17+ (`JAVA_HOME`) and Android SDK `platforms;android-34` + `build-tools;35.0.0`.

```powershell
cd customer-app
pwsh -File build.ps1            # -> SmileFood.apk
```

- Signed with the same key as the admin app: `..\..\smile-food-admin-signing\smilefood-admin.jks`
  (alias `smilefood`, password in that folder's `README.txt`). Keep it backed up.
- Bump `android:versionCode` / `android:versionName` in `AndroidManifest.xml` **and** the same
  values in `version.json` (`notes` is shown in the update dialog) for releases. Apps with
  version 1.2.0+ then prompt installed phones to update when `version.json` has a higher
  `versionCode`; older installed versions must be updated manually once.
- `tools/make-icons.ps1` regenerates the icons from `tools/icon-source.png`.

## Files

```
customer-app/
├── AndroidManifest.xml                 permissions, CustomerAlertService, CustomerBootReceiver
├── src/dz/smilefood/app/
│   ├── MainActivity.java               WebView wrapper (links, offline page, update prompt, permissions flow)
│   ├── CustomerAlertService.java       foreground service: polls the feed every 10 s + location checks + notifications
│   ├── AlertApi.java                   HTTPS call to the Supabase RPC public.customer_messages_feed
│   └── CustomerBootReceiver.java       restarts the watcher after reboot / app update + 15-min watchdog
├── res/mipmap-*/ic_launcher.png        launcher icons (also the notification large icon)
├── res/drawable-*/ic_stat_smile.png    notification status-bar logo (white silhouette of the logo)
├── tools/make-icons.ps1, icon-source.png    icon generator
├── tools/make-notif-icons.py           regenerates res/drawable-*/ic_stat_smile.png from icon-source.png (Pillow + numpy)
├── version.json                        latest version for the in-app update prompt
├── build.ps1                           build + sign (aapt2, javac, d8, zipalign, apksigner)
└── SmileFood.apk                       built app
```
