# Smile Food Admin — Android app (APK)

A tiny (~150 KB) Android wrapper around the online admin dashboard
(`https://qrrestodz.github.io/smile-food-/admin/`).

**Download / install:** [`SmileFoodAdmin.apk`](SmileFoodAdmin.apk) — open it on the phone
(allow “Install unknown apps” for the browser once), or scan this page's link.
Requires **Android 7.0+** and internet. No special permissions besides internet.

What the app adds on top of opening the site in a browser:

- its own icon + launch screen (no address bar) — looks and feels like a native app
- **Print** opens Android's print dialog (printer or *Save as PDF*)
- **WhatsApp** / Google Maps links open in the matching app
- a friendly “No internet” page with a Try again button
- works with the phone's back button
- new-order chime is allowed to play without tapping first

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
├── src/dz/smilefood/admin/MainActivity.java   WebView wrapper (print, external links, offline page)
├── res/mipmap-*/ic_launcher.png                launcher icons
├── tools/make-icons.ps1, icon-source.png       icon generator
├── build.ps1                                   build + sign (aapt2, javac, d8, zipalign, apksigner)
└── SmileFoodAdmin.apk                          built app (served at /smile-food-/admin-app/…)
```

## Updating the app

1. Edit `MainActivity.java` (or just the website — most changes don't need a new APK).
2. Increase `versionCode` in `AndroidManifest.xml`.
3. `pwsh -File build.ps1` → commit the new `SmileFoodAdmin.apk`.
4. Users install the new APK over the old one (same signing key → update, data kept).
