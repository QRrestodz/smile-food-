package dz.smilefood.admin;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;

/**
 * Talks to the Supabase RPC public.watch_orders (see supabase/order-push.sql).
 * Plain HttpURLConnection — no third-party libraries, no WebSocket.
 *
 * Request:  POST /rest/v1/rpc/watch_orders  { "p_since": "<iso>" }  (or {} for server time only)
 * Response: { "now_ms": 1766000000000, "orders": [ { order_number, total, type, currency, created_ms } ] }
 */
final class WatchApi {

    // Same public values as config.js (the publishable key is designed to be public).
    static final String SUPABASE_URL = "https://wktiaiowiwoiuyejqwgq.supabase.co";
    static final String SUPABASE_KEY = "sb_publishable_GitDCispBsVKYPPIljapCg_fnEehee7";

    static final class Order {
        String number;
        String type;
        String currency;
        double total;
        long createdMs;
    }

    static final class Snapshot {
        long nowMs;                 // server clock — used as the poll cursor (immune to phone clock drift)
        final List<Order> orders = new ArrayList<>();
    }

    private WatchApi() {
    }

    /** Formats epoch milliseconds as an ISO-8601 UTC timestamp for Postgres. */
    static String isoFromMillis(long ms) {
        SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        return f.format(new Date(ms));
    }

    /**
     * POST /rest/v1/rpc/watch_orders. Pass sinceMs = null to just receive the server clock.
     * Throws IOException on any network/HTTP/JSON error so the caller retries next tick.
     */
    static Snapshot fetch(Long sinceMs) throws IOException {
        HttpURLConnection c = null;
        try {
            URL url = new URL(SUPABASE_URL + "/rest/v1/rpc/watch_orders");
            c = (HttpURLConnection) url.openConnection();
            c.setConnectTimeout(6000);
            c.setReadTimeout(10000);
            c.setRequestMethod("POST");
            c.setDoOutput(true);
            c.setUseCaches(false);
            c.setRequestProperty("apikey", SUPABASE_KEY);
            c.setRequestProperty("Authorization", "Bearer " + SUPABASE_KEY);
            c.setRequestProperty("Content-Type", "application/json");
            c.setRequestProperty("Accept", "application/json");
            // No "Connection: close" -> HttpURLConnection reuses the TLS connection (keep-alive),
            // so every 3-second check skips the TLS handshake and arrives faster.

            String body = sinceMs == null
                    ? "{}"
                    : "{\"p_since\":\"" + isoFromMillis(sinceMs) + "\"}";
            OutputStream os = c.getOutputStream();
            try {
                os.write(body.getBytes(StandardCharsets.UTF_8));
                os.flush();
            } finally {
                try { os.close(); } catch (Exception ignore) {
                }
            }

            int code = c.getResponseCode();
            InputStream is = (code >= 200 && code < 300) ? c.getInputStream() : c.getErrorStream();
            String text = is == null ? "" : readAll(is);
            if (code < 200 || code >= 300) {
                throw new IOException("watch_orders HTTP " + code + ": " + trim(text, 200));
            }

            Snapshot snap = new Snapshot();
            try {
                JSONObject root = new JSONObject(text);
                snap.nowMs = root.optLong("now_ms", 0L);
                JSONArray arr = root.optJSONArray("orders");
                if (arr != null) {
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject o = arr.optJSONObject(i);
                        if (o == null) continue;
                        Order x = new Order();
                        x.number = o.optString("order_number", "");
                        x.type = o.optString("type", "");
                        x.currency = o.optString("currency", "DA");
                        x.total = o.optDouble("total", 0);
                        x.createdMs = o.optLong("created_ms", 0L);
                        if (x.number.isEmpty() || x.createdMs <= 0L) continue;
                        snap.orders.add(x);
                    }
                }
            } catch (JSONException e) {
                throw new IOException("watch_orders bad JSON: " + e.getMessage());
            }
            if (snap.nowMs <= 0L) {
                throw new IOException("watch_orders missing now_ms");
            }
            return snap;
        } finally {
            if (c != null) {
                try { c.disconnect(); } catch (Exception ignore) {
                }
            }
        }
    }

    private static String trim(String s, int max) {
        if (s == null) return "";
        return s.length() <= max ? s : s.substring(0, max) + "…";
    }

    private static String readAll(InputStream is) throws IOException {
        try {
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = is.read(buf)) != -1) bo.write(buf, 0, n);
            return new String(bo.toByteArray(), StandardCharsets.UTF_8);
        } finally {
            try { is.close(); } catch (Exception ignore) {
            }
        }
    }
}
