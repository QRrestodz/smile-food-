package dz.smilefood.app;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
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

/**
 * Smile Food — customer app. Small Android wrapper around the online menu & ordering site.
 * Adds: phone dialer / WhatsApp / Google Maps links open in their apps, a friendly offline page
 * with Try again, progress bar, back button support.
 */
public class MainActivity extends Activity {

    private static final String START_URL = "https://qrrestodz.github.io/smile-food-/";
    private static final String HOME_HOST = "qrrestodz.github.io";
    private static final String HOME_PREFIX = "https://qrrestodz.github.io/smile-food-/";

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

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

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
        s.setUserAgentString(s.getUserAgentString() + " SmileFoodApp/1.0");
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
        if (web != null) {
            web.removeJavascriptInterface("AndroidApp");
            web.destroy();
            web = null;
        }
        super.onDestroy();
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
