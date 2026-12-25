package dz.smilefood.app;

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
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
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
import java.util.ArrayList;

/**
 * Smile Food — customer app. Small Android wrapper around the online menu & ordering site.
 * Adds: phone dialer / WhatsApp / Google Maps links open in their apps, a friendly offline page
 * with Try again, progress bar, back button support, an in-app update prompt, and background
 * notifications for announcements and area offers (CustomerAlertService).
 */
public class MainActivity extends Activity {

    private static final String START_URL = "https://qrrestodz.github.io/smile-food-/";
    private static final String HOME_HOST = "qrrestodz.github.io";
    private static final String HOME_PREFIX = "https://qrrestodz.github.io/smile-food-/";

    // Update check: version.json sits next to the APK on GitHub Pages and is edited with each release.
    private static final String APP_NAME = "Smile Food";
    private static final String VERSION_URL = "https://qrrestodz.github.io/smile-food-/customer-app/version.json";
    private static final String APK_URL = "https://qrrestodz.github.io/smile-food-/customer-app/SmileFood.apk";
    private static final String UPDATE_PREFS = "smilefood_update";
    private static final long UPDATE_CHECK_INTERVAL_MS = 6L * 60L * 60L * 1000L;
    private static final int REQ_PERMS = 403;

    // Injected after every page load:
    //  - hide the "download Android app" card (we are already in the app)
    //  - open links that leave the site (WhatsApp, maps, phone, mail) in the matching app
    private static final String HOOK_JS =
        "(function(){if(window.__sfAppHook)return;window.__sfAppHook=true;" +
        "try{var st=document.createElement('style');st.textContent='.wapk{display:none!important}';document.head.appendChild(st);}catch(e){}" +
        "document.addEventListener('click',function(ev){" +
        "var a=ev.target&&ev.target.closest?ev.target.closest('a[href]'):null;if(!a)return;" +
        "var href=a.href||a.getAttribute('href')||'';if(!href)return;" +
        "if(/^https?:\\/\\//i.test(href)){if(href.indexOf('" + HOME_PREFIX + "')===0)return;}" +
        "else if(!/^(tel|mailto|sms|whatsapp):/i.test(href))return;" +
        "ev.preventDefault();try{AndroidApp.openExternal(href);}catch(e){}" +
        "},true);})();";

    private WebView web;
    private ProgressBar bar;
    private boolean uiAlive;
    private boolean updateChecking;
    private BrandDialog updateDialog;
    private BrandDialog brandDialog;
    private static final int TOAST_BOTTOM_DP = 134; // above the site's fixed call bar + order FAB

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        uiAlive = true;

        FrameLayout root = new FrameLayout(this);

        web = new WebView(this);
        web.setBackgroundColor(Color.parseColor("#fbf6ee"));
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
        s.setDomStorageEnabled(true);           // cart + order history (localStorage)
        s.setDatabaseEnabled(true);
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        s.setSupportMultipleWindows(false);
        s.setUserAgentString(s.getUserAgentString() + " SmileFoodApp/" + appVersionName());
        s.setCacheMode(WebSettings.LOAD_DEFAULT);
        s.setLoadWithOverviewMode(true);
        s.setUseWideViewPort(true);

        web.addJavascriptInterface(new Bridge(), "AndroidApp");
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onProgressChanged(WebView view, int newProgress) {
                bar.setVisibility(newProgress >= 100 ? View.GONE : View.VISIBLE);
                bar.setProgress(newProgress);
            }
        });

        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri u = request.getUrl();
                String host = u.getHost();
                String scheme = u.getScheme();
                if (host != null && host.equalsIgnoreCase(HOME_HOST)
                        && ("https".equalsIgnoreCase(scheme) || "http".equalsIgnoreCase(scheme))) {
                    return false;
                }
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

        setupCustomerAlerts();
        checkForUpdate(true);
    }

    /* ---------------- announcements & area-offer notifications ---------------- */

    private void setupCustomerAlerts() {
        CustomerAlertService.createChannels(this);
        SharedPreferences sp = getSharedPreferences(CustomerAlertService.PREFS, MODE_PRIVATE);
        // Start (or keep) the background watcher right away; harmless to call every time the app opens.
        CustomerAlertService.start(this);
        CustomerBootReceiver.schedule(this);
        ensureAlertPermissions(sp);
    }

    /** Permissions needed: notifications (Android 13+) and location (for area offers). */
    private String[] missingAlertPermissions() {
        ArrayList<String> need = new ArrayList<>();
        if (!CustomerAlertService.hasNotificationPermission(this)) {
            need.add(android.Manifest.permission.POST_NOTIFICATIONS);
        }
        if (!CustomerAlertService.hasLocationPermission(this)) {
            need.add(android.Manifest.permission.ACCESS_FINE_LOCATION);
            need.add(android.Manifest.permission.ACCESS_COARSE_LOCATION);
        }
        return need.toArray(new String[0]);
    }

    private void ensureAlertPermissions(SharedPreferences sp) {
        if (missingAlertPermissions().length == 0) {
            onAlertsReady(sp);
            return;
        }
        if (!sp.getBoolean("asked_perm", false)) {
            sp.edit().putBoolean("asked_perm", true).apply();
            showPermissionRationale();
            return;
        }
        // Already asked before and still off: remind at most once a day (Settings shortcut).
        long now = System.currentTimeMillis();
        if (now - sp.getLong("perm_prompt", 0L) < 24L * 3600L * 1000L) return;
        sp.edit().putLong("perm_prompt", now).apply();
        showPermissionSettingsDialog();
    }

    /** Shows one branded dialog at a time (permission / battery prompts). */
    private void showBrand(BrandDialog.Options o) {
        if (isFinishing() || (Build.VERSION.SDK_INT >= 17 && isDestroyed())) return;
        try {
            if (brandDialog != null && brandDialog.isShowing()) brandDialog.dismiss();
        } catch (Exception ignore) {
        }
        brandDialog = BrandDialog.show(this, o);
    }

    private void showPermissionRationale() {
        try {
            BrandDialog.Options o = new BrandDialog.Options();
            o.titleText = "Stay updated with Smile Food";
            o.messageText = "Allow notifications to receive restaurant announcements and special offers.\n\n" +
                    "Allow location so we can notify you when you enter an area where the restaurant " +
                    "has a special message for you. Your location is checked on your phone only — " +
                    "it is never sent to us.\n\nYou can change this later in phone Settings.";
            o.primary = "Allow";
            o.onPrimary = new Runnable() {
                @Override public void run() { requestAlertPermissions(); }
            };
            o.secondary = "Not now";
            showBrand(o);
        } catch (Exception ignore) {
        }
    }

    private void requestAlertPermissions() {
        String[] need = missingAlertPermissions();
        if (need.length == 0) {
            onAlertsReady(getSharedPreferences(CustomerAlertService.PREFS, MODE_PRIVATE));
            return;
        }
        try {
            requestPermissions(need, REQ_PERMS);
        } catch (Exception e) {
            BrandUi.toast(this, "Could not ask for permissions. You can allow them in phone Settings → Smile Food.",
                    false, TOAST_BOTTOM_DP);
        }
    }

    private void showPermissionSettingsDialog() {
        boolean notifOff = !CustomerAlertService.hasNotificationPermission(this);
        boolean locOff = !CustomerAlertService.hasLocationPermission(this);
        StringBuilder msg = new StringBuilder("To get the most from Smile Food, turn on:\n\n");
        if (notifOff) msg.append("• Notifications — restaurant announcements and special offers.\n");
        if (locOff) msg.append("• Location — offers shown when you enter a special area (your location is never sent to us).\n");
        final boolean onlyNotif = notifOff && !locOff;
        try {
            BrandDialog.Options o = new BrandDialog.Options();
            o.titleText = "Turn on Smile Food alerts";
            o.messageText = msg.toString().trim();
            o.primary = "Open settings";
            o.onPrimary = new Runnable() {
                @Override public void run() {
                    if (onlyNotif) openNotificationSettings(); else openAppDetailsSettings();
                }
            };
            o.secondary = "Later";
            showBrand(o);
        } catch (Exception ignore) {
        }
    }

    private void onAlertsReady(SharedPreferences sp) {
        CustomerAlertService.start(this);
        CustomerBootReceiver.schedule(this);
        if (CustomerAlertService.hasNotificationPermission(this) && !sp.getBoolean("welcome_shown", false)) {
            sp.edit().putBoolean("welcome_shown", true).apply();
            CustomerAlertService.postWelcome(this);
            BrandUi.toast(this, "Notifications are on — you'll get announcements and nearby offers here.",
                    true, TOAST_BOTTOM_DP);
        }
        ensureBatteryExemption(sp);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode != REQ_PERMS) return;
        SharedPreferences sp = getSharedPreferences(CustomerAlertService.PREFS, MODE_PRIVATE);
        boolean notif = CustomerAlertService.hasNotificationPermission(this);
        boolean loc = CustomerAlertService.hasLocationPermission(this);
        if (notif) {
            onAlertsReady(sp);
            if (!loc) {
                BrandUi.toast(this, "Announcements are on. Allow location in Settings to get offers when you enter an area.",
                        true, TOAST_BOTTOM_DP);
            }
        } else {
            sp.edit().putLong("perm_prompt", System.currentTimeMillis()).apply();
            BrandUi.toast(this, "Notifications are off. You can turn them on in phone Settings → Smile Food.",
                    false, TOAST_BOTTOM_DP);
        }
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

    private void ensureBatteryExemption(SharedPreferences sp) {
        if (!CustomerAlertService.hasNotificationPermission(this)) return;
        if (isIgnoringBattery()) {
            sp.edit().putBoolean("batt_ok", true).apply();
            return;
        }
        sp.edit().putBoolean("batt_ok", false).apply();
        long now = System.currentTimeMillis();
        if (now - sp.getLong("batt_prompt", 0L) < 6L * 3600L * 1000L) return; // ask at most every 6 hours
        sp.edit().putLong("batt_prompt", now).apply();
        try {
            BrandDialog.Options o = new BrandDialog.Options();
            o.titleText = "Keep offers & announcements coming";
            o.messageText = "Your phone can stop background apps to save battery, which stops Smile Food " +
                    "from checking for announcements and area offers when the app is closed.\n\n" +
                    "Tap Allow background and choose Allow / Unrestricted. On Xiaomi, Huawei, Oppo " +
                    "or Vivo also tap Autostart and turn Smile Food on.";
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

    private void openNotificationSettings() {
        try {
            Intent i = new Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS);
            i.putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, getPackageName());
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (Exception e) {
            openAppDetailsSettings();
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

    @Override
    protected void onResume() {
        super.onResume();
        try {
            SharedPreferences sp = getSharedPreferences(CustomerAlertService.PREFS, MODE_PRIVATE);
            boolean notif = CustomerAlertService.hasNotificationPermission(this);
            if (notif && !sp.getBoolean("welcome_shown", false)) {
                // Came back from system settings after allowing notifications.
                onAlertsReady(sp);
            } else if (notif && isIgnoringBattery() && !sp.getBoolean("batt_ok", false)) {
                // Just came back from allowing background usage -> confirm.
                sp.edit().putBoolean("batt_ok", true).apply();
                CustomerAlertService.start(this);
                CustomerAlertService.postBackgroundReady(this);
                BrandUi.toast(this, "Background alerts enabled — you'll get announcements and area offers when the app is closed.",
                        true, TOAST_BOTTOM_DP);
            } else if (sp.getBoolean("welcome_shown", false) && !CustomerAlertService.hasLocationPermission(this)) {
                // Permission may have been granted in Settings while the app was in the background.
                CustomerAlertService.start(this);
            }
        } catch (Exception ignore) {
        }
        checkForUpdate(false);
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
        }, "smilefood-update-check").start();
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
            o.kickerText = remoteName.isEmpty() ? "Smile Food" : "New version · " + remoteName;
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
        public void openExternal(final String url) {
            if (url == null) return;
            runOnUiThread(new Runnable() {
                @Override public void run() { openExternalUrl(Uri.parse(url)); }
            });
        }

        /** Opens the in-app notification history (bell button in the site header). */
        @JavascriptInterface
        public void openHistory(final String lang) {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    try {
                        Intent i = new Intent(MainActivity.this, HistoryActivity.class);
                        i.putExtra("lang", lang == null ? "en" : lang);
                        startActivity(i);
                    } catch (Exception ignore) {
                    }
                }
            });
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
            "<style>html,body{margin:0;height:100%;background:#fbf6ee;color:#2a1a17;font-family:system-ui,-apple-system,'Segoe UI',sans-serif}" +
            "body{display:flex;align-items:center;justify-content:center;text-align:center}" +
            "div{padding:28px;max-width:340px}h1{font-size:21px;margin:0 0 10px;color:#92101f}" +
            "p{color:#7a6860;font-size:15px;line-height:1.55;margin:0 0 22px}" +
            "button{background:#92101f;color:#fff;border:0;border-radius:12px;padding:13px 34px;font-size:16px;font-weight:600;font-family:inherit}" +
            "</style></head><body><div>" +
            "<h1>No internet connection</h1>" +
            "<p>Could not reach the Smile Food menu.<br>Check your connection and try again.</p>" +
            "<button onclick=\"location.href='" + START_URL + "'\">Try again</button>" +
            "</div></body></html>";
        web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null);
    }
}
