package dz.smilefood.admin;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.PowerManager;
import android.print.PrintAttributes;
import android.print.PrintDocumentAdapter;
import android.print.PrintManager;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.GeolocationPermissions;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.ProgressBar;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/**
 * Smile Food Admin — small Android wrapper around the online dashboard.
 * Loads https://qrrestodz.github.io/smile-food-/admin/ in a WebView and adds:
 *  - window.print() support (Android print / Save as PDF)
 *  - external links (WhatsApp, Google Maps…) open in the matching app
 *  - a friendly offline page with Retry
 *  - background new-order alerts: OrderWatchService polls the Supabase order feed
 *    (even after the app is swiped away or the phone reboots) and posts a high-priority
 *    notification with the normal notification sound and vibration for every new order.
 */
public class MainActivity extends Activity {

    private static final String START_URL = "https://qrrestodz.github.io/smile-food-/admin/";
    private static final String HOME_HOST = "qrrestodz.github.io";
    private static final String HOME_PREFIX = "https://qrrestodz.github.io/smile-food-/admin/";
    private static final int REQ_NOTIF = 401;
    private static final int REQ_LOC = 402;

    // Update check: version.json sits next to the APK on GitHub Pages and is edited with each release.
    private static final String APP_NAME = "Smile Food Admin";
    private static final String VERSION_URL = "https://qrrestodz.github.io/smile-food-/admin-app/version.json";
    private static final String APK_URL = "https://qrrestodz.github.io/smile-food-/admin-app/SmileFoodAdmin.apk";
    private static final String UPDATE_PREFS = "smilefood_admin_update";
    private static final long UPDATE_CHECK_INTERVAL_MS = 6L * 60L * 60L * 1000L;

    // Injected after every page load:
    //  - route window.print() to Android's print service
    //  - send links that leave the dashboard to the external browser / apps
    private static final String HOOK_JS =
        "(function(){if(window.__sfAppHook)return;window.__sfAppHook=true;" +
        "try{var st=document.createElement('style');st.textContent='.login-app{display:none!important}';document.head.appendChild(st);}catch(e){}" +
        "window.print=function(){try{AndroidApp.printPage();}catch(e){}};" +
        "document.addEventListener('click',function(ev){" +
        "var a=ev.target&&ev.target.closest?ev.target.closest('a[href]'):null;if(!a)return;" +
        "var href=a.getAttribute('href')||'';if(!/^https?:/i.test(href))return;" +
        "if(href.indexOf('" + HOME_PREFIX + "')===0)return;" +
        "ev.preventDefault();try{AndroidApp.openExternal(href);}catch(e){}" +
        "},true);})();";

    private WebView web;
    private ProgressBar bar;
    private boolean uiAlive;
    private boolean updateChecking;
    private BrandDialog updateDialog;
    private BrandDialog brandDialog;
    private static final int TOAST_BOTTOM_DP = 26;
    private String geoOrigin;
    private GeolocationPermissions.Callback geoCallback;

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        uiAlive = true;

        FrameLayout root = new FrameLayout(this);

        web = new WebView(this);
        web.setBackgroundColor(Color.parseColor("#f7f1e6"));
        root.addView(web, new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        bar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(100);
        int barH = Math.max(6, Math.round(3 * getResources().getDisplayMetrics().density));
        FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, barH);
        blp.gravity = Gravity.TOP;
        bar.setLayoutParams(blp);
        root.addView(bar);

        setContentView(root);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            getWindow().setStatusBarColor(Color.parseColor("#92101f"));
        }

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false); // lets the new-order chime play
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        s.setSupportMultipleWindows(false);
        s.setUserAgentString(s.getUserAgentString() + " SmileFoodAdminApp/" + appVersionName());
        s.setCacheMode(WebSettings.LOAD_DEFAULT);
        s.setGeolocationEnabled(true); // "Use my location" in the dashboard's area-message form

        web.addJavascriptInterface(new Bridge(), "AndroidApp");
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onProgressChanged(WebView view, int newProgress) {
                bar.setVisibility(newProgress >= 100 ? View.GONE : View.VISIBLE);
                bar.setProgress(newProgress);
            }

            @Override
            public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback callback) {
                if (origin == null) {
                    callback.invoke(null, false, false);
                    return;
                }
                if (hasLocationPermission()) {
                    callback.invoke(origin, true, false);
                    return;
                }
                // Remember the page request; answer it once the admin allows (or refuses) location.
                geoOrigin = origin;
                geoCallback = callback;
                try {
                    requestPermissions(new String[]{
                            android.Manifest.permission.ACCESS_FINE_LOCATION,
                            android.Manifest.permission.ACCESS_COARSE_LOCATION}, REQ_LOC);
                } catch (Exception e) {
                    geoOrigin = null;
                    geoCallback = null;
                    callback.invoke(origin, false, false);
                }
            }
        });

        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri u = request.getUrl();
                String host = u.getHost();
                if (host != null && host.equalsIgnoreCase(HOME_HOST)) return false;
                openExternalUrl(u);
                return true;
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                bar.setVisibility(View.GONE);
                if (url != null && url.startsWith(HOME_PREFIX)) {
                    view.evaluateJavascript(HOOK_JS, null);
                }
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                if (request.isForMainFrame()) showOfflinePage();
            }
        });

        if (savedInstanceState != null) {
            web.restoreState(savedInstanceState);
        } else {
            web.loadUrl(START_URL);
        }

        setupOrderAlerts();
        checkForUpdate(true);
    }

    /* ---------------- background new-order alerts ---------------- */

    private void setupOrderAlerts() {
        OrderWatchService.createChannels(this);
        SharedPreferences sp = getSharedPreferences(OrderWatchService.PREFS, MODE_PRIVATE);
        if (Build.VERSION.SDK_INT >= 33 && !OrderWatchService.hasNotificationPermission(this)) {
            boolean asked = sp.getBoolean("asked_notif", false);
            if (!asked) {
                sp.edit().putBoolean("asked_notif", true).apply();
                requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS}, REQ_NOTIF);
            } else {
                showNotifSettingsDialog();
            }
        }
        // Starts (or keeps) the background watcher. Harmless to call every time the app opens.
        OrderWatchService.start(this);
        BootReceiver.schedule(this);
        // One test alert after installing v2.0.1, so the admin can hear/feel that sound works.
        if (OrderWatchService.hasNotificationPermission(this) && !sp.getBoolean("test_v6", false)) {
            sp.edit().putBoolean("test_v6", true).apply();
            OrderWatchService.postTestAlert(this);
        }
        ensureBatteryExemption(sp);
    }

    /* ---------------- keep the background watcher alive ---------------- */

    private boolean isIgnoringBattery() {
        try {
            PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
            return pm == null || pm.isIgnoringBatteryOptimizations(getPackageName());
        } catch (Exception e) {
            return true;
        }
    }

    /** Shows one branded dialog at a time (notification / battery prompts). */
    private void showBrand(BrandDialog.Options o) {
        if (isFinishing() || (Build.VERSION.SDK_INT >= 17 && isDestroyed())) return;
        try {
            if (brandDialog != null && brandDialog.isShowing()) brandDialog.dismiss();
        } catch (Exception ignore) {
        }
        brandDialog = BrandDialog.show(this, o);
    }

    private void ensureBatteryExemption(SharedPreferences sp) {
        if (isIgnoringBattery()) {
            sp.edit().putBoolean("batt_ok", true).apply();
            return;
        }
        sp.edit().putBoolean("batt_ok", false).apply();
        long now = System.currentTimeMillis();
        long last = sp.getLong("batt_prompt", 0L);
        if (now - last < 6L * 3600L * 1000L) return; // ask at most every 6 hours
        sp.edit().putLong("batt_prompt", now).apply();
        try {
            BrandDialog.Options o = new BrandDialog.Options();
            o.titleText = "Keep order alerts running";
            o.messageText = "Your phone can stop background apps to save battery, which stops new-order " +
                    "alerts when the app is closed.\n\nTap Allow background and choose Allow / " +
                    "Unrestricted. On Xiaomi, Huawei, Oppo or Vivo also tap Autostart and turn " +
                    "Smile Food Admin on.";
            o.primary = "Allow background";
            o.onPrimary = new Runnable() {
                @Override public void run() { requestBatteryExemption(); }
            };
            o.secondary = "Autostart";
            o.onSecondary = new Runnable() {
                @Override public void run() { openAutostartSettings(); }
            };
            o.neutral = "Later";
            showBrand(o);
        } catch (Exception ignore) {
        }
    }

    private void requestBatteryExemption() {
        try {
            Intent i = new Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + getPackageName()));
            startActivity(i);
        } catch (Exception e) {
            openAppDetailsSettings();
        }
    }

    private void openAppDetailsSettings() {
        try {
            Intent i = new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:" + getPackageName()));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (Exception ignore) {
        }
    }

    private void openAutostartSettings() {
        String[][] list = {
                {"com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"},
                {"com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"},
                {"com.huawei.systemmanager", "com.huawei.systemmanager.optimize.process.ProtectActivity"},
                {"com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"},
                {"com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"},
                {"com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"},
                {"com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity"},
                {"com.samsung.android.lool", "com.samsung.android.sm.ui.battery.BatteryActivity"},
                {"com.samsung.android.sm_cn", "com.samsung.android.sm.ui.battery.BatteryActivity"}
        };
        for (String[] c : list) {
            try {
                Intent i = new Intent();
                i.setComponent(new ComponentName(c[0], c[1]));
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                if (i.resolveActivity(getPackageManager()) != null) {
                    startActivity(i);
                    return;
                }
            } catch (Exception ignore) {
            }
        }
        openAppDetailsSettings();
    }

    private void showNotifSettingsDialog() {
        try {
            BrandDialog.Options o = new BrandDialog.Options();
            o.titleText = "Allow notifications";
            o.messageText = "Notifications are turned off. Turn them on so the app can alert you with sound " +
                    "and vibration when a new order arrives — even when the app is closed.";
            o.primary = "Open settings";
            o.onPrimary = new Runnable() {
                @Override public void run() { openNotificationSettings(); }
            };
            o.secondary = "Not now";
            showBrand(o);
        } catch (Exception ignore) {
        }
    }

    private void openNotificationSettings() {
        try {
            Intent i = new Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS);
            i.putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, getPackageName());
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (Exception e) {
            try {
                Intent i = new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:" + getPackageName()));
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(i);
            } catch (Exception ignore) {
            }
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        SharedPreferences sp = getSharedPreferences(OrderWatchService.PREFS, MODE_PRIVATE);
        // If the admin turned notifications on in Settings and came back, arm the alerts + test once.
        if (OrderWatchService.hasNotificationPermission(this)) {
            if (!sp.getBoolean("test_v6", false)) {
                sp.edit().putBoolean("test_v6", true).apply();
                OrderWatchService.start(this);
                OrderWatchService.postTestAlert(this);
            }
            // Just came back from allowing background usage -> confirm with a test alert.
            if (isIgnoringBattery() && !sp.getBoolean("batt_ok", false)) {
                sp.edit().putBoolean("batt_ok", true).apply();
                OrderWatchService.start(this);
                OrderWatchService.postTestAlert(this);
                BrandUi.toast(this, "Background alerts enabled — you will get new orders when the app is closed.",
                        true, TOAST_BOTTOM_DP);
            }
        }
        checkForUpdate(false);
    }

    private boolean hasLocationPermission() {
        try {
            return checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                    || checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        } catch (Exception e) {
            return false;
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_LOC) {
            boolean ok = hasLocationPermission();
            GeolocationPermissions.Callback cb = geoCallback;
            String origin = geoOrigin;
            geoCallback = null;
            geoOrigin = null;
            if (cb != null) {
                try { cb.invoke(origin, ok, false); } catch (Exception ignore) { }
            }
            if (!ok) {
                BrandUi.toast(this, "Location access is off — tap Location settings or type the coordinates in the form.",
                        false, TOAST_BOTTOM_DP);
            }
            return;
        }
        if (requestCode != REQ_NOTIF) return;
        boolean granted = grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED;
        if (granted) {
            OrderWatchService.start(this);
            getSharedPreferences(OrderWatchService.PREFS, MODE_PRIVATE).edit().putBoolean("test_v6", true).apply();
            OrderWatchService.postTestAlert(this);
            BrandUi.toast(this, "Order alerts are on — new orders will ring even when the app is closed.",
                    true, TOAST_BOTTOM_DP);
        } else {
            showNotifSettingsDialog();
        }
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        if (web != null) web.saveState(outState);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (web != null && web.canGoBack()) {
            web.goBack();
        } else {
            super.onBackPressed();
        }
    }

    @Override
    protected void onDestroy() {
        uiAlive = false;
        if (updateDialog != null) {
            try { updateDialog.dismiss(); } catch (Exception ignore) { }
            updateDialog = null;
        }
        if (brandDialog != null) {
            try { brandDialog.dismiss(); } catch (Exception ignore) { }
            brandDialog = null;
        }
        if (web != null) {
            web.removeJavascriptInterface("AndroidApp");
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }

    /* ---------------- in-app update prompt ---------------- */

    private PackageInfo currentPackageInfo() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0);
        } catch (Exception e) {
            return null;
        }
    }

    private String appVersionName() {
        PackageInfo pi = currentPackageInfo();
        return (pi != null && pi.versionName != null) ? pi.versionName : "1.0";
    }

    /**
     * Checks version.json on the site. On launch (force = true) it always asks the network;
     * on resume it is throttled so opening a link and coming back does not re-check.
     */
    private void checkForUpdate(final boolean force) {
        if (!uiAlive) return;
        if (updateChecking || (updateDialog != null && updateDialog.isShowing())) return;

        final SharedPreferences sp = getSharedPreferences(UPDATE_PREFS, MODE_PRIVATE);
        long now = System.currentTimeMillis();
        if (!force && now - sp.getLong("last_check", 0L) < UPDATE_CHECK_INTERVAL_MS) return;
        sp.edit().putLong("last_check", now).apply();
        updateChecking = true;

        new Thread(new Runnable() {
            @Override
            public void run() {
                final JSONObject info = fetchLatestVersion();
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        updateChecking = false;
                        if (info == null || !uiAlive || isFinishing() || isDestroyed()) return;
                        showUpdateIfNewer(info);
                    }
                });
            }
        }, "smilefood-admin-update-check").start();
    }

    /** Returns the parsed version.json, or null if offline / invalid (never shows an error). */
    private JSONObject fetchLatestVersion() {
        HttpURLConnection conn = null;
        try {
            URL url = new URL(VERSION_URL + "?t=" + System.currentTimeMillis());
            conn = (HttpURLConnection) url.openConnection();
            conn.setConnectTimeout(6000);
            conn.setReadTimeout(6000);
            conn.setUseCaches(false);
            conn.setRequestProperty("Cache-Control", "no-cache");
            conn.setRequestProperty("Accept", "application/json");
            if (conn.getResponseCode() != HttpURLConnection.HTTP_OK) return null;

            StringBuilder sb = new StringBuilder();
            try (BufferedReader r = new BufferedReader(
                    new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8))) {
                char[] buf = new char[2048];
                int n;
                while ((n = r.read(buf)) > 0) {
                    sb.append(buf, 0, n);
                    if (sb.length() > 16384) return null;
                }
            }
            return new JSONObject(sb.toString());
        } catch (Exception e) {
            return null;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    private void showUpdateIfNewer(JSONObject info) {
        try {
            long remoteCode = info.optLong("versionCode", 0L);
            PackageInfo pi = currentPackageInfo();
            if (pi == null) return;
            long currentCode = Build.VERSION.SDK_INT >= 28 ? pi.getLongVersionCode() : pi.versionCode;
            if (remoteCode <= 0L || remoteCode <= currentCode) return;

            String currentName = pi.versionName == null ? "" : pi.versionName;
            String remoteName = info.optString("versionName", "").trim();
            if (remoteName.length() > 24) remoteName = remoteName.substring(0, 24);
            String notes = info.optString("notes", "").trim();
            if (notes.length() > 400) notes = notes.substring(0, 399) + "…";

            StringBuilder msg = new StringBuilder();
            msg.append(remoteName.isEmpty() ? "A new version of " + APP_NAME : APP_NAME + " " + remoteName)
                    .append(" is available");
            if (!currentName.isEmpty()) msg.append(" (you have ").append(currentName).append(")");
            msg.append(".\n\n");
            if (!notes.isEmpty()) msg.append(notes).append("\n\n");
            msg.append("Tap Update now to download the new version, then open the downloaded file to install it. Your data is kept.");

            final String updateUrl = APK_URL + "?v=" + remoteCode;
            BrandDialog.Options o = new BrandDialog.Options();
            o.kickerText = remoteName.isEmpty() ? "Smile Food Admin" : "New version · " + remoteName;
            o.titleText = "Update available";
            o.messageText = msg.toString();
            o.primary = "Update now";
            o.onPrimary = new Runnable() {
                @Override public void run() { openExternalUrl(Uri.parse(updateUrl)); }
            };
            o.secondary = "Later";
            updateDialog = BrandDialog.show(this, o);
            updateDialog.setOnDismissListener(new DialogInterface.OnDismissListener() {
                @Override public void onDismiss(DialogInterface d) { updateDialog = null; }
            });
        } catch (Exception ignore) {
        }
    }

    /* ---------------- bridge exposed to the page as window.AndroidApp ---------------- */

    private class Bridge {
        @JavascriptInterface
        public void printPage() {
            runOnUiThread(new Runnable() {
                @Override public void run() { doPrint(); }
            });
        }

        @JavascriptInterface
        public void openExternal(final String url) {
            if (url == null) return;
            runOnUiThread(new Runnable() {
                @Override public void run() { openExternalUrl(Uri.parse(url)); }
            });
        }

        /** Called by the "Test alert" button in the dashboard header (Android app only). */
        @JavascriptInterface
        public void testAlert() {
            runOnUiThread(new Runnable() {
                @Override public void run() { OrderWatchService.postTestAlert(MainActivity.this); }
            });
        }
    }

    private void doPrint() {
        try {
            PrintManager pm = (PrintManager) getSystemService(Context.PRINT_SERVICE);
            if (pm == null || web == null) return;
            String job = "Smile Food " + new SimpleDateFormat("HH:mm", Locale.US).format(new Date());
            PrintDocumentAdapter adapter = web.createPrintDocumentAdapter(job);
            pm.print(job, adapter, new PrintAttributes.Builder().build());
        } catch (Exception e) {
            BrandUi.toast(this, "Print is not available on this device", false, TOAST_BOTTOM_DP);
        }
    }

    private void openExternalUrl(Uri uri) {
        try {
            Intent i = new Intent(Intent.ACTION_VIEW, uri);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (ActivityNotFoundException e) {
            BrandUi.toast(this, "No app can open this link", false, TOAST_BOTTOM_DP);
        } catch (Exception e) {
            // ignore any other intent error
        }
    }

    private void showOfflinePage() {
        if (web == null) return;
        String html =
            "<!doctype html><html><head><meta charset='utf-8'>" +
            "<meta name='viewport' content='width=device-width,initial-scale=1'>" +
            "<style>html,body{margin:0;height:100%;background:#f7f1e6;color:#2a1a17;font-family:system-ui,-apple-system,'Segoe UI',sans-serif}" +
            "body{display:flex;align-items:center;justify-content:center;text-align:center}" +
            "div{padding:28px;max-width:340px}h1{font-size:21px;margin:0 0 10px;color:#92101f}" +
            "p{color:#7a6860;font-size:15px;line-height:1.55;margin:0 0 22px}" +
            "button{background:#92101f;color:#fff;border:0;border-radius:12px;padding:13px 34px;font-size:16px;font-weight:600;font-family:inherit}" +
            "</style></head><body><div>" +
            "<h1>No internet connection</h1>" +
            "<p>Could not reach the Smile Food dashboard.<br>Check your connection and try again.</p>" +
            "<button onclick=\"location.href='" + START_URL + "'\">Try again</button>" +
            "</div></body></html>";
        web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null);
    }
}
