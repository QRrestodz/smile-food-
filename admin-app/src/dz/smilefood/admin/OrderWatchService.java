package dz.smilefood.admin;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.net.ConnectivityManager;
import android.net.Network;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;

import org.json.JSONObject;

import java.net.URLEncoder;
import java.text.NumberFormat;
import java.util.Calendar;
import java.util.Locale;

/**
 * Keeps a lightweight WebSocket open to Supabase Realtime while the app is closed, so that
 * a new order (broadcast by the database trigger in supabase/order-push.sql) rings on the
 * phone straight away.
 *
 * Android requires a foreground service for this kind of always-on connection, so a quiet
 * "Order alerts are on" notification stays in the status bar while it runs.
 */
public class OrderWatchService extends Service {

    // Same public values as config.js (the publishable key is designed to be public).
    static final String SUPABASE_URL = "https://wktiaiowiwoiuyejqwgq.supabase.co";
    static final String SUPABASE_KEY = "sb_publishable_GitDCispBsVKYPPIljapCg_fnEehee7";
    static final String TOPIC = "smilefood-orders-admin";
    static final String EVENT = "new_order";

    static final String PREFS = "sf_admin";
    private static final String TAG = "SmileWatch";
    private static final String CH_SERVICE = "sf_watch";
    private static final String CH_ORDERS = "sf_orders";
    private static final int ID_SERVICE = 7001;

    private final Object lock = new Object();
    private volatile boolean running;
    private volatile boolean reconnectNow;
    private volatile int joinedDay = -1;
    private MiniWs ws;
    private Thread worker;
    private Handler handler;
    private ConnectivityManager.NetworkCallback netCb;
    private int attempt;
    private int hbRef;

    /* ---------------- start / stop helpers ---------------- */

    public static void start(Context ctx) {
        try {
            Intent i = new Intent(ctx, OrderWatchService.class);
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i);
            else ctx.startService(i);
            ctx.getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("watch", true).apply();
        } catch (Exception e) {
            Log.w(TAG, "start failed: " + e);
        }
    }

    public static boolean hasNotificationPermission(Context ctx) {
        if (Build.VERSION.SDK_INT < 33) return true;
        try {
            return ctx.checkSelfPermission("android.permission.POST_NOTIFICATIONS")
                    == android.content.pm.PackageManager.PERMISSION_GRANTED;
        } catch (Exception e) {
            return true;
        }
    }

    public static void createChannels(Context ctx) {
        if (Build.VERSION.SDK_INT < 26) return;
        try {
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            NotificationChannel svc = new NotificationChannel(CH_SERVICE, "Background order watch",
                    NotificationManager.IMPORTANCE_LOW);
            svc.setDescription("Keeps the connection to Smile Food open so new orders arrive instantly.");
            svc.setShowBadge(false);
            svc.setSound(null, null);
            nm.createNotificationChannel(svc);

            NotificationChannel ord = new NotificationChannel(CH_ORDERS, "New orders",
                    NotificationManager.IMPORTANCE_HIGH);
            ord.setDescription("Alerts for new orders: sound, vibration and a pop-up.");
            ord.enableVibration(true);
            ord.setVibrationPattern(new long[]{0, 400, 200, 400});
            ord.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            ord.setShowBadge(true);
            nm.createNotificationChannel(ord);
        } catch (Exception e) {
            Log.w(TAG, "channels: " + e);
        }
    }

    /* ---------------- service lifecycle ---------------- */

    @Override
    public void onCreate() {
        super.onCreate();
        createChannels(this);
        handler = new Handler(Looper.getMainLooper());
        running = true;
        worker = new Thread(new Runnable() {
            @Override public void run() { loop(); }
        }, "order-watch");
        worker.setDaemon(true);
        worker.start();
        handler.postDelayed(heartbeat, 12000);
        try {
            ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm != null) {
                netCb = new ConnectivityManager.NetworkCallback() {
                    @Override public void onAvailable(Network network) { reconnectNow(); }
                    @Override public void onLost(Network network) { closeSocket(); }
                };
                cm.registerDefaultNetworkCallback(netCb);
            }
        } catch (Exception e) {
            Log.w(TAG, "network callback: " + e);
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        try {
            Notification n = buildServiceNotification(this);
            if (Build.VERSION.SDK_INT >= 34) {
                // specialUse: no 6-hour dataSync limit, and allowed to start after reboot on Android 15+
                startForeground(ID_SERVICE, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
            } else if (Build.VERSION.SDK_INT >= 29) {
                startForeground(ID_SERVICE, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
            } else {
                startForeground(ID_SERVICE, n);
            }
        } catch (Exception e) {
            Log.w(TAG, "startForeground: " + e);
        }
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (handler != null) handler.removeCallbacksAndMessages(null);
        reconnectNow();
        closeSocket();
        if (netCb != null) {
            try {
                ConnectivityManager cm = (ConnectivityManager) getSystemService(Context.CONNECTIVITY_SERVICE);
                if (cm != null) cm.unregisterNetworkCallback(netCb);
            } catch (Exception ignore) {
            }
            netCb = null;
        }
        super.onDestroy();
    }

    /* ---------------- connection loop ---------------- */

    private void loop() {
        while (running) {
            MiniWs cur = null;
            try {
                String base = SUPABASE_URL.replace("https://", "wss://").replace("http://", "ws://");
                while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
                String url = base + "/realtime/v1/websocket?apikey="
                        + URLEncoder.encode(SUPABASE_KEY, "UTF-8") + "&vsn=1.0.0";
                cur = new MiniWs(url);
                cur.connect(15000, 60000);
                synchronized (lock) {
                    ws = cur;
                    reconnectNow = false;
                }
                attempt = 0;
                joinedDay = -1;
                cur.sendText(joinMsg());
                Log.i(TAG, "connected");
                String msg;
                while (running && (msg = cur.readText()) != null) {
                    handle(msg);
                    if (reconnectNow) break;
                }
            } catch (Exception e) {
                if (running) Log.w(TAG, "ws: " + e);
            } finally {
                MiniWs c = cur;
                synchronized (lock) {
                    if (ws == c) ws = null;
                }
                joinedDay = -1;
                if (c != null) {
                    try { c.close(); } catch (Exception ignore) {}
                }
            }
            if (!running) break;
            int waitSec = Math.min(30, 2 + attempt * 2);
            attempt++;
            synchronized (lock) {
                if (!reconnectNow) {
                    try { lock.wait(waitSec * 1000L); } catch (InterruptedException ignore) {}
                }
                reconnectNow = false;
            }
        }
    }

    private final Runnable heartbeat = new Runnable() {
        @Override public void run() {
            if (!running) return;
            try {
                // Realtime creates one message partition per day when a client connects;
                // reconnect just after midnight so broadcasts from the database keep working.
                if (joinedDay != -1 && joinedDay != dayOfYear()) {
                    Log.i(TAG, "new day -> reconnecting");
                    reconnectNow();
                    closeSocket();
                } else {
                    MiniWs w = ws;
                    if (w != null) {
                        hbRef++;
                        w.sendText("{\"topic\":\"phoenix\",\"event\":\"heartbeat\",\"payload\":{},\"ref\":\"hb" + hbRef + "\"}");
                    }
                }
            } catch (Exception e) {
                Log.w(TAG, "heartbeat: " + e);
                closeSocket();
            }
            if (running && handler != null) handler.postDelayed(this, 25000);
        }
    };

    private void reconnectNow() {
        synchronized (lock) {
            reconnectNow = true;
            lock.notifyAll();
        }
        closeSocket();
    }

    private void closeSocket() {
        MiniWs w;
        synchronized (lock) { w = ws; }
        if (w != null) {
            try { w.close(); } catch (Exception ignore) {}
        }
    }

    private static int dayOfYear() {
        Calendar c = Calendar.getInstance();
        return c.get(Calendar.YEAR) * 1000 + c.get(Calendar.DAY_OF_YEAR);
    }

    private static String joinMsg() {
        return "{\"topic\":\"realtime:" + TOPIC + "\",\"event\":\"phx_join\",\"payload\":"
                + "{\"config\":{\"broadcast\":{\"ack\":false,\"self\":false},\"presence\":{\"key\":\"\"},"
                + "\"postgres_changes\":[]}},\"ref\":\"1\"}";
    }

    /* ---------------- Realtime messages ---------------- */

    private void handle(String msg) {
        try {
            JSONObject m = new JSONObject(msg);
            String ev = m.optString("event");
            if ("phx_reply".equals(ev)) {
                JSONObject p = m.optJSONObject("payload");
                String status = p != null ? p.optString("status") : "";
                if ("1".equals(m.optString("ref"))) {
                    if ("ok".equals(status)) {
                        joinedDay = dayOfYear();
                        Log.i(TAG, "joined topic " + TOPIC);
                    } else {
                        Log.w(TAG, "join refused: " + msg);
                        closeSocket();
                    }
                }
            } else if ("phx_error".equals(ev) || "phx_close".equals(ev)) {
                Log.w(TAG, "channel " + ev);
                closeSocket();
            } else if ("broadcast".equals(ev)) {
                JSONObject p = m.optJSONObject("payload");
                if (p != null && EVENT.equals(p.optString("event"))) {
                    JSONObject d = p.optJSONObject("payload");
                    if (d != null) notifyOrder(d);
                }
            }
        } catch (Exception e) {
            Log.w(TAG, "parse: " + e);
        }
    }

    /* ---------------- notifications ---------------- */

    private void notifyOrder(JSONObject d) {
        try {
            String num = d.optString("order_number", "");
            double total = d.optDouble("total", 0);
            String type = d.optString("type", "");
            String cur = d.optString("currency", "DA");
            String typeTxt = "pickup".equalsIgnoreCase(type) ? "Pickup"
                    : "delivery".equalsIgnoreCase(type) ? "Delivery" : "";
            String title = "New order" + (num.isEmpty() ? "" : " #" + num);
            String body = fmtMoney(total) + " " + cur + (typeTxt.isEmpty() ? "" : " • " + typeTxt);

            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;

            Intent open = new Intent(this, MainActivity.class);
            open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            PendingIntent pi = PendingIntent.getActivity(this, 0, open,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

            Notification.Builder b = Build.VERSION.SDK_INT >= 26
                    ? new Notification.Builder(this, CH_ORDERS)
                    : new Notification.Builder(this);
            b.setSmallIcon(R.drawable.ic_stat_smile)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(new Notification.BigTextStyle().bigText(body))
                    .setContentIntent(pi)
                    .setAutoCancel(true)
                    .setColor(0xFF92101F)
                    .setCategory(Notification.CATEGORY_MESSAGE)
                    .setShowWhen(true)
                    .setWhen(System.currentTimeMillis());
            if (Build.VERSION.SDK_INT < 26) {
                b.setPriority(Notification.PRIORITY_HIGH);
                b.setDefaults(Notification.DEFAULT_ALL);
            }
            int id = 8000 + (num.isEmpty()
                    ? (int) (System.currentTimeMillis() % 100000)
                    : (num.hashCode() & 0x7FFFFFFF) % 100000);
            nm.notify(id, b.build());
            Log.i(TAG, "notified order " + num);
        } catch (Exception e) {
            Log.w(TAG, "notify: " + e);
        }
    }

    private static String fmtMoney(double v) {
        try {
            NumberFormat nf = NumberFormat.getNumberInstance(Locale.US);
            nf.setMaximumFractionDigits(2);
            nf.setMinimumFractionDigits(0);
            return nf.format(v);
        } catch (Exception e) {
            return String.valueOf((long) v);
        }
    }

    private static Notification buildServiceNotification(Context ctx) {
        Intent open = new Intent(ctx, MainActivity.class);
        open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent pi = PendingIntent.getActivity(ctx, 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(ctx, CH_SERVICE)
                : new Notification.Builder(ctx);
        return b.setSmallIcon(R.drawable.ic_stat_smile)
                .setContentTitle("Smile Food Admin")
                .setContentText("Order alerts are on — watching for new orders")
                .setContentIntent(pi)
                .setOngoing(true)
                .setShowWhen(false)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setPriority(Notification.PRIORITY_MIN)
                .build();
    }
}
