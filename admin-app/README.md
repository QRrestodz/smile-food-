# Smile Food Admin — Android app (APK)

A tiny (~77 KB) Android wrapper around the online admin dashboard
(`https://qrrestodz.github.io/smile-food-/admin/`) with **background new-order alerts**.

**Download / install:** [`SmileFoodAdmin.apk`](SmileFoodAdmin.apk) — open it on the phone
(allow “Install unknown apps” for the browser once), or scan this page's link.
Requires **Android 7.0+** and internet. Permissions: internet, notifications, vibration,
foreground service, start at boot (no location, contacts, storage or camera).

What the app adds on top of opening the site in a browser:

- its own icon + launch screen (no address bar) — looks and feels like a native app
- **New-order notifications even when the app is closed / swiped away** — the phone rings,
  vibrates and shows a pop-up with the order number, total and delivery/pickup
- **Print** opens Android's print dialog (printer or *Save as PDF*)
- **WhatsApp** / Google Maps links open in the matching app
- a friendly “No internet” page with a Try again button
- works with the phone's back button
- new-order chime is allowed to play without tapping first

## Background new-order alerts

How it works: a database trigger broadcasts each new order on a Supabase Realtime topic
(`smilefood-orders-admin` — only order number, total, type and currency are sent, no customer
details). The app runs a lightweight foreground service (`OrderWatchService`) that stays
connected to that topic, so a new order arrives even when the app was swiped away or the phone
was rebooted. The service shows a quiet permanent “Order alerts are on” notification while it
runs (Android requires this for always-on background services).

**One-time setup (required):** run [`../supabase/order-push.sql`](../supabase/order-push.sql) once
in Supabase → **SQL Editor** → Run. Without this trigger no push is sent. Re-running is safe.

**On the phone:**

1. Install this update over the old app (same signing key → data kept), open it once.
2. On Android 13+ tap **Allow** when asked about notifications (a toast confirms
   “Order alerts are on”).
3. **v1.0.4 (reliable sound + vibration):** in addition to the system notification, every
   new order (and the test alert) plays the phone's **alarm sound** through a direct
   `MediaPlayer` on the alarm stream — so it is audible even when the ringer is on silent
   or vibrate-only — and vibrates directly with `Vibrator` using a long ring pattern (the
   `VIBRATE` permission was added in v1.0.3). It rings for 12 seconds or until the app is
   opened. Opening the app the first time after updating prompts for notification
   permission (Android 13+); if it is denied, a dialog offers *Open settings*. The first
   launch also posts one *“Order alerts are working”* test alert. To test anytime, expand
   the ongoing **“Order alerts are on”** notification in the status bar and tap **Test
   sound**. (If even the alarm test is silent, check that alarm volume is not zero and that
   Do Not Disturb is not blocking alarms.)
4. **v1.0.5 (stays alive when the app is closed):** on launch the app now shows a
   *“Keep order alerts running”* dialog if the phone is still allowed to stop background apps:
   **Allow background** opens the system “run in the background” prompt (allow it /
   *Unrestricted*), **Autostart** opens the Xiaomi / Huawei / Oppo / Vivo / Samsung autostart
   screen when available. Once allowed, the app confirms with a test alert. A repeating
   15-minute watchdog alarm (`BootReceiver`) revives `OrderWatchService` if the phone stopped
   it, and the service restarts after reboot / app update. Android cannot wake an app that was
   **force-stopped** from Settings → Force stop, so avoid Force stop. Opening the app once
   re-arms everything.

The dashboard itself is the same live page — login, orders, menu, settings, colours, languages
(EN / FR / AR) all stay in sync with the website. Nothing is stored on the phone except the login
session.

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
- Bump `android:versionCode` / `android:versionName` in `AndroidManifest.xml` for each release.

## Files

```
admin-app/
├── AndroidManifest.xml
├── src/dz/smilefood/admin/
│   ├── MainActivity.java        WebView wrapper (print, external links, offline page, permission prompt)
│   ├── OrderWatchService.java   foreground service: realtime connection + new-order notifications
│   ├── MiniWs.java              minimal TLS WebSocket client (no third-party libraries)
│   ├── BootReceiver.java        restarts the watcher after reboot / app update + 15-min watchdog
│   └── TestAlertReceiver.java   "Test sound" action on the ongoing notification
├── res/mipmap-*/ic_launcher.png launcher icons
├── res/drawable/ic_stat_smile.xml notification icon
├── tools/make-icons.ps1, icon-source.png icon generator
├── build.ps1                    build + sign (aapt2, javac, d8, zipalign, apksigner)
└── SmileFoodAdmin.apk           built app (served at /smile-food-/admin-app/…)
```

The server side of the alerts is in `../supabase/order-push.sql` (trigger on `public.orders` →
`realtime.send`). The Supabase URL and publishable key are duplicated in `OrderWatchService.java`
— update them there too if the project ever changes.

## Updating the app

1. Edit `MainActivity.java` (or just the website — most changes don't need a new APK).
2. Increase `versionCode` in `AndroidManifest.xml`.
3. `pwsh -File build.ps1` → commit the new `SmileFoodAdmin.apk`.
4. Users install the new APK over the old one (same signing key → update, data kept).
