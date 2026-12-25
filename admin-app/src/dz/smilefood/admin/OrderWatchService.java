package dz.smilefood.admin;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.drawable.Icon;
import android.media.AudioAttributes;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Log;

import org.json.JSONArray;

import java.text.NumberFormat;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/**
 * Background new-order watcher (v2 — HTTP polling, no WebSocket / Realtime).
 *
 * Every 3 seconds it calls the Supabase RPC public.watch_orders(p_since) over HTTPS
 * (keep-alive connection reuse) and compares the returned orders with a cursor + list of
 * already-seen order numbers stored on the phone. The cursor is the SERVER clock (returned
 * as now_ms), so a wrong phone clock never breaks detection. Any new order posts a
 * high-priority notification on the "New orders" channel, which plays the phone's default
 * notification sound and vibrates (no alarm ringtone).
 *
 * Because the cursor and seen list are persisted, orders placed while the phone was off or
 * the service was stopped are caught up as soon as the service runs again (last 24 h, max 30).
 *
 * It runs as a foreground service with a partial wake lock so the checks keep happening
 * while the app is closed or the screen is off. BootReceiver + a 15-minute watchdog alarm
 * restart it if the phone stops it.
 */
public class OrderWatchService extends Service {

    static final String PREFS = "sf_admin";
    private static final String TAG = "SmileWatch";
    private static final String KEY_CURSOR = "watch_cursor_ms";   // server-clock cursor (ms)
    private static final String KEY_SEEN = "watch_seen_numbers";
    private static final String KEY_OK_MS = "watch_ok_ms";        // last successful check (ms)
    private static final String KEY_ERR = "watch_err";            // last error text

    private static final String CH_SERVICE = "sf_watch_v2";
    private static final String CH_ORDERS = "sf_orders_v4";
    private static final int ID_SERVICE = 7001;
    private static final int ID_TEST = 7999;
    private static final long POLL_MS = 3000L;
    private static final long[] VIBRATE = new long[]{0, 700, 250, 700, 250, 900};
    private static final int MAX_SEEN = 150;

    private volatile boolean running;
    private volatile boolean lastOk = true;
    private volatile String lastErr = "";
    private HandlerThread thread;
    private Handler handler;
    private PowerManager.WakeLock wakeLock;

    /* ---------------- start / stop / permissions ---------------- */

    public static void start(Context ctx) {
        try {
            Intent i = new Intent(ctx, OrderWatchService.class);
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i);
            else ctx.startService(i);
            ctx.getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("watch", true).apply();
        } catch (Exception e) {
            Log.w(TAG, "start: " + e);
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

            // Remove channels from older versions so their stale sound/vibration settings do not linger.
            for (String old : new String[]{"sf_watch", "sf_orders", "sf_orders_v2", "sf_orders_v3"}) {
                try { nm.deleteNotificationChannel(old); } catch (Exception ignore) {
                }
            }

            NotificationChannel svc = new NotificationChannel(CH_SERVICE,
                    "Order watch (background)", NotificationManager.IMPORTANCE_LOW);
            svc.setDescription("Keeps Smile Food Admin checking for new orders.");
            svc.setShowBadge(false);
            svc.setSound(null, null);
            svc.enableVibration(false);
            nm.createNotificationChannel(svc);

            // New orders: the phone's normal notification sound + vibration (high priority pop-up).
            Uri sound = Settings.System.DEFAULT_NOTIFICATION_URI;
            AudioAttributes attrs = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build();
            NotificationChannel ord = new NotificationChannel(CH_ORDERS, "New orders",
                    NotificationManager.IMPORTANCE_HIGH);
            ord.setDescription("New order alerts: notification sound, vibration and pop-up.");
            if (sound != null) ord.setSound(sound, attrs);
            ord.enableVibration(true);
            ord.setVibrationPattern(VIBRATE);
            ord.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            ord.setShowBadge(true);
            nm.createNotificationChannel(ord);
        } catch (Exception e) {
            Log.w(TAG, "channels: " + e);
        }
    }

    /* ---------------- lifecycle ---------------- */

    @Override
    public void onCreate() {
        super.onCreate();
        createChannels(this);
        running = true;
        try {
            PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
            if (pm != null) {
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SmileFood:OrderWatch");
                wakeLock.setReferenceCounted(false);
                wakeLock.acquire();
            }
        } catch (Exception e) {
            Log.w(TAG, "wakeLock: " + e);
        }
        thread = new HandlerThread("order-watch");
        thread.start();
        handler = new Handler(thread.getLooper());
        handler.post(pollTask);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        try {
            Notification n = buildServiceNotification(this, true, "");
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
        BootReceiver.schedule(this);
        return START_STICKY;
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        // App swiped from recent apps: keep running and make sure the watchdog alarm is armed.
        try {
            BootReceiver.schedule(this);
        } catch (Exception ignore) {
        }
        super.onTaskRemoved(rootIntent);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (handler != null) handler.removeCallbacksAndMessages(null);
        if (thread != null) {
            try { thread.quitSafely(); } catch (Exception ignore) {
            }
            thread = null;
        }
        if (wakeLock != null) {
            try { if (wakeLock.isHeld()) wakeLock.release(); } catch (Exception ignore) {
            }
            wakeLock = null;
        }
        super.onDestroy();
    }

    /* ---------------- polling loop ---------------- */

    private final Runnable pollTask = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            long started = System.currentTimeMillis();
            try {
                pollOnce();
                onPollState(true, null);
            } catch (Exception e) {
                Log.w(TAG, "poll: " + e);
                onPollState(false, String.valueOf(e.getMessage()));
            }
            // Fixed cadence: subtract the request time so polls start every POLL_MS, not every POLL_MS + request.
            long elapsed = System.currentTimeMillis() - started;
            long delay = Math.max(250L, POLL_MS - elapsed);
            if (running && handler != null) {
                handler.postDelayed(this, delay);
            }
        }
    };

    private void onPollState(boolean ok, String err) {
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        if (ok) {
            sp.edit().putLong(KEY_OK_MS, System.currentTimeMillis()).remove(KEY_ERR).apply();
        } else {
            sp.edit().putString(KEY_ERR, err == null ? "network error" : err).apply();
        }
        boolean was404 = lastErr != null && lastErr.contains("404");
        boolean is404 = err != null && err.contains("404");
        if (ok != lastOk || (!ok && is404 != was404)) {
            lastOk = ok;
            try {
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) nm.notify(ID_SERVICE, buildServiceNotification(this, ok, err));
            } catch (Exception ignore) {
            }
        }
        lastErr = err == null ? "" : err;
    }

    private void pollOnce() throws Exception {
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        long cursor = sp.getLong(KEY_CURSOR, 0L);

        // First run: ask only for the server clock and start the cursor there (no historical alerts).
        if (cursor <= 0L) {
            WatchApi.Snapshot init = WatchApi.fetch(null);
            sp.edit().putLong(KEY_CURSOR, init.nowMs).apply();
            return;
        }

        // 2 s overlap protects against orders sharing the same millisecond as the cursor.
        WatchApi.Snapshot snap = WatchApi.fetch(cursor - 2000L);
        if (snap.orders.isEmpty()) {
            sp.edit().putLong(KEY_CURSOR, Math.max(cursor, snap.nowMs)).apply();
            return;
        }

        Set<String> seen = loadSeen(sp);
        List<WatchApi.Order> fresh = new ArrayList<>();
        long maxMs = snap.nowMs;
        for (WatchApi.Order o : snap.orders) {
            if (o.createdMs > maxMs) maxMs = o.createdMs;
            if (!seen.contains(o.number)) {
                seen.add(o.number);
                fresh.add(o);
            }
        }
        saveSeen(sp, seen);
        sp.edit().putLong(KEY_CURSOR, maxMs).apply();

        if (!fresh.isEmpty()) {
            for (WatchApi.Order o : fresh) notifyOrder(o);
        }
    }

    private static Set<String> loadSeen(SharedPreferences sp) {
        Set<String> out = new HashSet<>();
        try {
            JSONArray a = new JSONArray(sp.getString(KEY_SEEN, "[]"));
            for (int i = 0; i < a.length(); i++) {
                String s = a.optString(i, "");
                if (!s.isEmpty()) out.add(s);
            }
        } catch (Exception ignore) {
        }
        return out;
    }

    private static void saveSeen(SharedPreferences sp, Set<String> seen) {
        try {
            JSONArray a = new JSONArray();
            List<String> list = new ArrayList<>(seen);
            int start = Math.max(0, list.size() - MAX_SEEN);
            for (int i = start; i < list.size(); i++) a.put(list.get(i));
            sp.edit().putString(KEY_SEEN, a.toString()).apply();
        } catch (Exception ignore) {
        }
    }

    /* ---------------- notifications ---------------- */

    private void notifyOrder(WatchApi.Order o) {
        String typeTxt = "pickup".equalsIgnoreCase(o.type) ? "Pickup"
                : "delivery".equalsIgnoreCase(o.type) ? "Delivery" : "";
        String cur = (o.currency == null || o.currency.isEmpty()) ? "DA" : o.currency;
        String title = "New order #" + o.number;
        String body = fmtMoney(o.total) + " " + cur + (typeTxt.isEmpty() ? "" : " • " + typeTxt);
        int id = 8000 + ((o.number.hashCode() & 0x7FFFFFFF) % 100000);
        showOrderNotification(this, title, body, id);
        Log.i(TAG, "alert " + o.number);
    }

    static void showOrderNotification(Context ctx, String title, String body, int id) {
        try {
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;

            Intent open = new Intent(ctx, MainActivity.class);
            open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            PendingIntent pi = PendingIntent.getActivity(ctx, 0, open,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

            Notification.Builder b = Build.VERSION.SDK_INT >= 26
                    ? new Notification.Builder(ctx, CH_ORDERS)
                    : new Notification.Builder(ctx);
            b.setSmallIcon(R.drawable.ic_stat_smile)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(new Notification.BigTextStyle().bigText(body))
                    .setContentIntent(pi)
                    .setAutoCancel(true)
                    .setColor(0xFF92101F)
                    .setCategory(Notification.CATEGORY_MESSAGE)
                    .setVisibility(Notification.VISIBILITY_PUBLIC)
                    .setShowWhen(true)
                    .setWhen(System.currentTimeMillis());
            Bitmap logo = logoBitmap(ctx);
            if (logo != null) b.setLargeIcon(logo); // full-colour restaurant logo in the notification shade
            if (Build.VERSION.SDK_INT < 26) {
                // Android 7: no notification channels — set the normal notification sound + vibration.
                Uri sound = Settings.System.DEFAULT_NOTIFICATION_URI;
                b.setPriority(Notification.PRIORITY_HIGH);
                if (sound != null) b.setSound(sound);
                b.setVibrate(VIBRATE);
            }
            nm.notify(id, b.build());
        } catch (Exception e) {
            Log.w(TAG, "showOrderNotification: " + e);
        }
    }

    /** Posts a test alert on the real "New orders" channel (normal notification sound + vibration). */
    public static void postTestAlert(Context ctx) {
        try {
            if (!hasNotificationPermission(ctx)) return;
            createChannels(ctx);
            showOrderNotification(ctx, "Order alerts are working",
                    "This is how a new order notification will sound and vibrate.", ID_TEST);
        } catch (Exception e) {
            Log.w(TAG, "test alert: " + e);
        }
    }

    private static Notification buildServiceNotification(Context ctx, boolean ok, String err) {
        Intent open = new Intent(ctx, MainActivity.class);
        open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent pi = PendingIntent.getActivity(ctx, 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent test = new Intent(ctx, TestAlertReceiver.class);
        PendingIntent testPi = PendingIntent.getBroadcast(ctx, 2, test,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification.Action testAction = new Notification.Action.Builder(
                Icon.createWithResource(ctx, R.drawable.ic_stat_smile), "Test sound", testPi).build();

        String text;
        if (ok) {
            text = "Order alerts are on — watching for new orders";
        } else if (err != null && err.contains("404")) {
            text = "Order alerts need setup — run supabase/order-push.sql in Supabase";
        } else {
            text = "Order alerts on — connection problem, retrying…";
        }

        Notification.Builder b = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(ctx, CH_SERVICE)
                : new Notification.Builder(ctx);
        Bitmap logo = logoBitmap(ctx);
        if (logo != null) b.setLargeIcon(logo);
        return b.setSmallIcon(R.drawable.ic_stat_smile)
                .setContentTitle("Smile Food Admin")
                .setContentText(text)
                .setContentIntent(pi)
                .addAction(testAction)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setCategory(Notification.CATEGORY_SERVICE)
                .setPriority(Notification.PRIORITY_MIN)
                .build();
    }

    /** The full-colour restaurant logo (launcher icon) shown as the notification's large icon. */
    private static Bitmap logoBitmap(Context ctx) {
        try {
            return BitmapFactory.decodeResource(ctx.getResources(), R.mipmap.ic_launcher);
        } catch (Exception e) {
            return null;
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
}
