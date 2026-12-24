package dz.smilefood.app;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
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

/**
 * Smile Food — customer app. Small Android wrapper around the online menu & ordering site.
 * Adds: phone dialer / WhatsApp / Google Maps links open in their apps, a friendly offline page
 * with Try again, progress bar, back button support, and an in-app update prompt.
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
    private AlertDialog updateDialog;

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

        checkForUpdate(true);
    }

    @Override
    protected void onResume() {
        super.onResume();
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
            updateDialog = new AlertDialog.Builder(this)
                    .setTitle("Update available")
                    .setMessage(msg.toString())
                    .setPositiveButton("Update now", new DialogInterface.OnClickListener() {
                        @Override public void onClick(DialogInterface d, int w) {
                            openExternalUrl(Uri.parse(updateUrl));
                        }
                    })
                    .setNegativeButton("Later", null)
                    .create();
            updateDialog.setOnDismissListener(new DialogInterface.OnDismissListener() {
                @Override public void onDismiss(DialogInterface d) { updateDialog = null; }
            });
            updateDialog.show();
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
    }

    private void openExternalUrl(Uri uri) {
        try {
            Intent i = new Intent(Intent.ACTION_VIEW, uri);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "No app can open this link", Toast.LENGTH_SHORT).show();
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
