# Smile Food — customer Android app (APK)

A tiny Android wrapper around the customer website
(`https://qrrestodz.github.io/smile-food-/`). Shown as a “Get our Android app” card on the
welcome page of the website (`index.html` → welcome screen → links to `customer-app/SmileFood.apk`).

**Download / install:** [`SmileFood.apk`](SmileFood.apk) — open on an Android phone
(allow “Install unknown apps” for the browser once). Requires **Android 7.0+** and internet.
Only permission: internet.

What the app adds on top of the website:

- own launcher icon (chef-hat emblem) + full-screen view (no address bar, no browser)
- **Call us** numbers open the phone dialer, **WhatsApp** opens WhatsApp, map links open Maps
- **No internet** → friendly page with a “Try again” button
- back button support; cart, order history and tracking work exactly as on the site
  (same localStorage, same live menu from Supabase)
- the “Get our Android app” card is hidden inside the app

Like the admin app, it just loads the live website, so menu, prices, ordering and languages
(EN / FR / AR) update automatically without rebuilding the APK.

## Rebuild

Requirements: JDK 17+ (`JAVA_HOME`) and Android SDK `platforms;android-34` + `build-tools;35.0.0`.

```powershell
cd customer-app
pwsh -File build.ps1            # -> SmileFood.apk
```

- Signed with the same key as the admin app: `..\..\smile-food-admin-signing\smilefood-admin.jks`
  (alias `smilefood`, password in that folder's `README.txt`). Keep it backed up.
- Bump `android:versionCode` / `android:versionName` in `AndroidManifest.xml` for releases.
- `tools/make-icons.ps1` regenerates the icons from `tools/icon-source.png`.

## Files

```
customer-app/
├── AndroidManifest.xml
├── src/dz/smilefood/app/MainActivity.java   WebView wrapper (dialer/WhatsApp/Maps links, offline page)
├── res/mipmap-*/ic_launcher.png             launcher icons
├── tools/make-icons.ps1, icon-source.png    icon generator
├── build.ps1                                build + sign (aapt2, javac, d8, zipalign, apksigner)
└── SmileFood.apk                            built app
```
