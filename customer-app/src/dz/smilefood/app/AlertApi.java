package dz.smilefood.app;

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
import java.util.ArrayList;
import java.util.List;

/**
 * Talks to the Supabase RPC public.customer_messages_feed (see supabase/customer-messages.sql).
 * Plain HttpURLConnection — no third-party libraries, no Firebase.
 *
 * Request:  POST /rest/v1/rpc/customer_messages_feed  {}
 * Response: { "now_ms": 1766000000000, "messages": [ { id, kind, title, body,
 *             center_lat, center_lng, area_km2, radius_m, created_ms, expires_ms } ] }
 *
 * Only active messages from the last 30 days are returned (max 50). The feed is
 * read-only and public (the same publishable key used by the website); no customer
 * data — name, phone, orders or location — is ever sent here.
 */
final class AlertApi {

    // Same public values as config.js (the publishable key is designed to be public).
    static final String SUPABASE_URL = "https://wktiaiowiwoiuyejqwgq.supabase.co";
    static final String SUPABASE_KEY = "sb_publishable_GitDCispBsVKYPPIljapCg_fnEehee7";

    static final class Message {
        String id;
        String kind;      // "announcement" | "geo"
        String title;
        String body;
        double centerLat = Double.NaN;
        double centerLng = Double.NaN;
        double radiusM;
        long createdMs;
    }

    static final class Snapshot {
        long nowMs;                   // server clock (ms)
        final List<Message> messages = new ArrayList<>();
    }

    private AlertApi() {
    }

    /** POST /rest/v1/rpc/customer_messages_feed. Throws IOException on any network/HTTP/JSON error. */
    static Snapshot fetchFeed() throws IOException {
        HttpURLConnection c = null;
        try {
            URL url = new URL(SUPABASE_URL + "/rest/v1/rpc/customer_messages_feed");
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
            // No "Connection: close" -> the TLS connection is reused (keep-alive) between polls.

            OutputStream os = c.getOutputStream();
            try {
                os.write("{}".getBytes(StandardCharsets.UTF_8));
                os.flush();
            } finally {
                try { os.close(); } catch (Exception ignore) {
                }
            }

            int code = c.getResponseCode();
            InputStream is = (code >= 200 && code < 300) ? c.getInputStream() : c.getErrorStream();
            String text = is == null ? "" : readAll(is);
            if (code < 200 || code >= 300) {
                throw new IOException("customer_messages_feed HTTP " + code + ": " + trim(text, 200));
            }

            Snapshot snap = new Snapshot();
            try {
                JSONObject root = new JSONObject(text);
                snap.nowMs = root.optLong("now_ms", 0L);
                JSONArray arr = root.optJSONArray("messages");
                if (arr != null) {
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject o = arr.optJSONObject(i);
                        if (o == null) continue;
                        Message m = new Message();
                        m.id = o.optString("id", "");
                        m.kind = o.optString("kind", "");
                        m.title = o.isNull("title") ? "" : o.optString("title", "");
                        m.body = o.optString("body", "");
                        m.centerLat = o.optDouble("center_lat", Double.NaN);
                        m.centerLng = o.optDouble("center_lng", Double.NaN);
                        m.radiusM = o.optDouble("radius_m", 0);
                        m.createdMs = o.optLong("created_ms", 0L);
                        if (m.id.isEmpty() || m.body.isEmpty()) continue;
                        snap.messages.add(m);
                    }
                }
            } catch (JSONException e) {
                throw new IOException("customer_messages_feed bad JSON: " + e.getMessage());
            }
            if (snap.nowMs <= 0L) {
                throw new IOException("customer_messages_feed missing now_ms");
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
