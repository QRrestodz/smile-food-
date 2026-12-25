package dz.smilefood.app;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.media.AudioAttributes;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.Log;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Customer announcements & area-offer watcher.
 *
 * Every 10 seconds it calls the public Supabase RPC public.customer_messages_feed
 * (see supabase/customer-messages.sql) over HTTPS with a keep-alive connection:
 *   - Announcements ("announcement"): shown once as a notification with the phone's
 *     normal notification sound + vibration.
 *   - Area messages ("geo"): a circle (center latitude/longitude + radius in meters).
 *     The phone checks its own location and shows the notification once when the
 *     customer is inside the circle. Location never leaves the phone.
 *
 * Runs as a foreground service with a low-importance ongoing notification and a
 * partial wake lock, so alerts keep arriving while the app is closed or the phone
 * is locked. CustomerBootReceiver + a 15-minute watchdog alarm restart it after a
 * reboot or if the phone stops it. Notified message IDs are stored on the phone,
 * so each message alerts once.
 *
 * Every notified message is also saved to the on-phone history (AlertHistory) so customers can
 * re-read it after clearing the notification bar; each poll drops history entries (and their
 * notifications) that the restaurant deleted / stopped, since they leave the feed.
 */
public class CustomerAlertService extends Service {

    static final String PREFS = "sf_customer_alerts";
    private static final String TAG = "SmileCustomer";

    private static final String KEY_FIRST_SRV_MS = "first_srv_ms";     // server clock at first successful sync
    private static final String KEY_NOTIFIED = "notified_ids";         // { messageId: localMsNotified }
    private static final String KEY_OK_MS = "last_ok_ms";
    private static final String KEY_ERR = "last_err";
    private static final String KEY_LOC_MS = "last_loc_ms";            // location fix time (wall clock, ms)
    private static final String KEY_LOC_LAT = "last_loc_lat";
    private static final String KEY_LOC_LNG = "last_loc_lng";
    private static final String KEY_LOC_ACC = "last_loc_acc";          // accuracy in meters (0 = unknown)

    private static final String CH_SERVICE = "sf_cust_watch_v1";
    private static final String CH_ALERTS = "sf_cust_alerts_v1";
    private static final int ID_SERVICE = 7101;
    private static final int ID_WELCOME = 7199;
    private static final int ID_BG_READY = 7198;

    private static final long POLL_MS = 10000L;
    private static final long LOC_MS = 45000L;
    private static final float LOC_M = 25f;
    private static final long FIRST_SYNC_GRACE_MS = 5L * 60L * 1000L; // on first sync only alert announcements this fresh
    private static final long MAX_SEEN = 250;
    private static final long[] VIBRATE = new long[]{0, 400, 200, 400};

    private volatile boolean running;
    private volatile boolean lastOk = true;
    private volatile String lastErr = "";
    private volatile long lastLocMs;
    private volatile boolean singleInFlight;
    private volatile long singleAtMs;

    private HandlerThread thread;
    private Handler handler;
    private PowerManager.WakeLock wakeLock;
    private LocationManager locationManager;
    private LocationListener locationListener;
    private LocationListener singleListener;
    private List<AlertApi.Message> feed = new ArrayList<>();
    private Map<String, Long> notified = new HashMap<>();

    /* ---------------- start / permissions / channels ---------------- */

    public static void start(Context ctx) {
        try {
            Intent i = new Intent(ctx, CustomerAlertService.class);
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i);
            else ctx.startService(i);
            ctx.getSharedPreferences(PREFS, MODE_PRIVATE).edit().putBoolean("alerts", true).apply();
        } catch (Exception e) {
            Log.w(TAG, "start: " + e);
        }
    }

    public static boolean hasNotificationPermission(Context ctx) {
        if (Build.VERSION.SDK_INT < 33) return true;
        try {
            return ctx.checkSelfPermission("android.permission.POST_NOTIFICATIONS")
                    == PackageManager.PERMISSION_GRANTED;
        } catch (Exception e) {
            return true;
        }
    }

    public static boolean hasLocationPermission(Context ctx) {
        try {
            return ctx.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                    || ctx.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        } catch (Exception e) {
            return false;
        }
    }

    public static void createChannels(Context ctx) {
        if (Build.VERSION.SDK_INT < 26) return;
        try {
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;

            NotificationChannel svc = new NotificationChannel(CH_SERVICE,
                    "Smile Food alerts (background)", NotificationManager.IMPORTANCE_LOW);
            svc.setDescription("Keeps Smile Food checking for announcements and nearby offers.");
            svc.setShowBadge(false);
            svc.setSound(null, null);
            svc.enableVibration(false);
            nm.createNotificationChannel(svc);

            // Announcements & area offers: the phone's normal notification sound + vibration.
            Uri sound = Settings.System.DEFAULT_NOTIFICATION_URI;
            AudioAttributes attrs = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build();
            NotificationChannel al = new NotificationChannel(CH_ALERTS, "Announcements & offers",
                    NotificationManager.IMPORTANCE_HIGH);
            al.setDescription("Announcements from Smile Food and offers shown when you enter an area.");
            if (sound != null) al.setSound(sound, attrs);
            al.enableVibration(true);
            al.setVibrationPattern(VIBRATE);
            al.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            al.setShowBadge(true);
            nm.createNotificationChannel(al);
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

        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        lastLocMs = sp.getLong(KEY_LOC_MS, 0L);
        notified = loadNotified(sp);

        try {
            PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
            if (pm != null) {
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SmileFood:CustomerAlerts");
                wakeLock.setReferenceCounted(false);
                wakeLock.acquire();
            }
        } catch (Exception e) {
            Log.w(TAG, "wakeLock: " + e);
        }

        thread = new HandlerThread("customer-alerts");
        thread.start();
        handler = new Handler(thread.getLooper());

        try {
            locationManager = (LocationManager) getSystemService(Context.LOCATION_SERVICE);
        } catch (Exception ignore) {
        }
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
        CustomerBootReceiver.schedule(this);
        return START_STICKY;
    }

    @Override
    public void onTaskRemoved(Intent rootIntent) {
        try {
            CustomerBootReceiver.schedule(this);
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
        unregisterLocation();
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

    /* ---------------- location ---------------- */

    /** Registers location listeners once location permission is available (worker thread only). */
    private void ensureLocationRegistered() {
        if (locationListener != null) return;
        if (!hasLocationPermission(this)) return;
        registerLocation();
    }

    private void registerLocation() {
        try {
            if (locationListener != null || locationManager == null) return;
            if (!hasLocationPermission(this)) return;

            locationListener = new LocationListener() {
                @Override
                public void onLocationChanged(Location location) {
                    postLocation(location);
                }

                @Override
                public void onStatusChanged(String provider, int status, Bundle extras) {
                }

                @Override
                public void onProviderEnabled(String provider) {
                }

                @Override
                public void onProviderDisabled(String provider) {
                }
            };
            singleListener = new LocationListener() {
                @Override
                public void onLocationChanged(Location location) {
                    singleInFlight = false;
                    postLocation(location);
                }

                @Override
                public void onStatusChanged(String provider, int status, Bundle extras) {
                    singleInFlight = false;
                }

                @Override
                public void onProviderEnabled(String provider) {
                }

                @Override
                public void onProviderDisabled(String provider) {
                    singleInFlight = false;
                }
            };

            String[] providers = {LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER};
            long now = System.currentTimeMillis();
            for (String p : providers) {
                try {
                    if (!locationManager.isProviderEnabled(p)) continue;
                    locationManager.requestLocationUpdates(p, LOC_MS, LOC_M, locationListener, Looper.getMainLooper());
                    // Use a recent cached fix right away (e.g. the customer opened the app inside an offer area).
                    Location last = locationManager.getLastKnownLocation(p);
                    if (last != null && now - last.getTime() <= 3L * 60L * 1000L) handleLocation(last);
                } catch (Exception ignore) {
                }
            }
        } catch (Exception e) {
            Log.w(TAG, "registerLocation: " + e);
        }
    }

    private void unregisterLocation() {
        try {
            if (locationManager != null && locationListener != null) {
                locationManager.removeUpdates(locationListener);
            }
        } catch (Exception ignore) {
        }
        locationListener = null;
        singleListener = null;
    }

    /** Called from the location listeners (main thread) — hand over to the worker thread. */
    private void postLocation(final Location loc) {
        if (loc == null || !running) return;
        Handler h = handler;
        if (h == null) return;
        final Location copy = new Location(loc);
        h.post(new Runnable() {
            @Override
            public void run() {
                handleLocation(copy);
            }
        });
    }

    private void handleLocation(Location loc) {
        if (loc == null || !running) return;
        long t = loc.getTime();
        if (t > 0 && t <= lastLocMs) return; // nothing newer than what we already checked
        lastLocMs = t > 0 ? t : System.currentTimeMillis();
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        sp.edit()
                .putLong(KEY_LOC_MS, lastLocMs)
                .putLong(KEY_LOC_LAT, Double.doubleToRawLongBits(loc.getLatitude()))
                .putLong(KEY_LOC_LNG, Double.doubleToRawLongBits(loc.getLongitude()))
                .putFloat(KEY_LOC_ACC, loc.hasAccuracy() ? loc.getAccuracy() : 0f)
                .apply();
        checkGeo(loc);
    }

    /** Ask for a single fresh fix when no location update arrived recently (e.g. the phone is still). */
    @SuppressWarnings("deprecation")
    private void refreshLocationIfStale() {
        try {
            if (locationManager == null || !hasLocationPermission(this)) return;
            long now = System.currentTimeMillis();
            if (now - lastLocMs <= 90L * 1000L) return;
            if (singleInFlight && now - singleAtMs < 30L * 1000L) return;
            String provider = null;
            if (locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                provider = LocationManager.NETWORK_PROVIDER;
            } else if (locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                provider = LocationManager.GPS_PROVIDER;
            }
            if (provider == null) return;
            singleInFlight = true;
            singleAtMs = now;
            locationManager.requestSingleUpdate(provider, singleListener, Looper.getMainLooper());
        } catch (Exception e) {
            singleInFlight = false;
            Log.w(TAG, "refreshLocation: " + e);
        }
    }

    private void checkGeo(Location loc) {
        if (loc == null) return;
        boolean changed = false;
        for (AlertApi.Message m : feed) {
            if (!"geo".equals(m.kind)) continue;
            if (notified.containsKey(m.id)) continue;
            if (Double.isNaN(m.centerLat) || Double.isNaN(m.centerLng) || m.radiusM <= 0) continue;

            float[] res = new float[1];
            Location.distanceBetween(loc.getLatitude(), loc.getLongitude(),
                    m.centerLat, m.centerLng, res);
            double dist = res[0];
            if (dist > m.radiusM) continue;

            // Ignore very imprecise fixes so a cell-tower estimate does not trigger a false offer.
            double acc = loc.hasAccuracy() ? loc.getAccuracy() : 0.0;
            double allowed = Math.max(100.0, m.radiusM * 0.8);
            if (acc > allowed) continue;

            if (notifyMessage(this, m)) {
                notified.put(m.id, System.currentTimeMillis());
                changed = true;
                Log.i(TAG, "geo alert " + m.id + " dist=" + Math.round(dist) + "m acc=" + Math.round(acc) + "m");
            }
        }
        if (changed) saveNotified();
    }

    /* ---------------- polling ---------------- */

    private final Runnable pollTask = new Runnable() {
        @Override
        public void run() {
            if (!running) return;
            long started = System.currentTimeMillis();
            try {
                ensureLocationRegistered();
                pollOnce();
                onPollState(true, null);
            } catch (Exception e) {
                Log.w(TAG, "poll: " + e);
                onPollState(false, String.valueOf(e.getMessage()));
            }
            refreshLocationIfStale();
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
        if (ok != lastOk) {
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
        AlertApi.Snapshot snap = AlertApi.fetchFeed();
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        long firstSrv = sp.getLong(KEY_FIRST_SRV_MS, 0L);
        boolean firstSync = firstSrv <= 0L;
        if (firstSync) {
            firstSrv = snap.nowMs;
            sp.edit().putLong(KEY_FIRST_SRV_MS, firstSrv).apply();
        }

        feed = snap.messages;

        // Keep the on-phone history + notification bar in sync with what the restaurant still
        // has active: deleted / stopped / expired messages leave the feed and disappear here.
        Set<String> activeIds = new HashSet<>();
        for (AlertApi.Message m : snap.messages) activeIds.add(m.id);
        syncWithFeed(activeIds);
        AlertHistory.backfill(this, snap.messages, new HashSet<>(notified.keySet()));

        // 1. Announcements
        boolean changed = false;
        for (AlertApi.Message m : snap.messages) {
            if (!"announcement".equals(m.kind)) continue;
            if (notified.containsKey(m.id)) continue;
            boolean oldOnFirstSync = firstSync && (snap.nowMs - m.createdMs) > FIRST_SYNC_GRACE_MS;
            if (oldOnFirstSync) {
                // Do not blast every old announcement on the first run — just remember it.
                notified.put(m.id, System.currentTimeMillis());
                changed = true;
                continue;
            }
            if (notifyMessage(this, m)) {
                notified.put(m.id, System.currentTimeMillis());
                changed = true;
                Log.i(TAG, "announcement alert " + m.id);
            }
        }
        if (changed) saveNotified();

        // 2. Area messages — checked against the last fresh fix (and on every new fix).
        Location loc = cachedLocation(sp);
        if (loc != null) checkGeo(loc);
    }

    /**
     * Drops history entries and notified markers for messages that are no longer in the feed
     * (the restaurant stopped or deleted them, or they expired) and removes any of their
     * notifications still sitting in the notification bar.
     */
    private void syncWithFeed(Set<String> activeIds) {
        SharedPreferences sp = getSharedPreferences(PREFS, MODE_PRIVATE);
        boolean histChanged = false;
        synchronized (AlertHistory.class) {
            List<AlertHistory.Item> all = AlertHistory.load(sp);
            List<AlertHistory.Item> kept = new ArrayList<>();
            for (AlertHistory.Item h : all) {
                if (h != null && activeIds.contains(h.id)) {
                    kept.add(h);
                } else if (h != null) {
                    histChanged = true;
                    try {
                        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                        if (nm != null) nm.cancel(alertId(h.id));
                    } catch (Exception ignore) {
                    }
                }
            }
            if (histChanged) AlertHistory.save(sp, kept);
        }
        if (histChanged) AlertHistory.notifyChanged(this);

        boolean nChanged = false;
        for (Iterator<Map.Entry<String, Long>> it = notified.entrySet().iterator(); it.hasNext(); ) {
            if (!activeIds.contains(it.next().getKey())) {
                it.remove();
                nChanged = true;
            }
        }
        if (nChanged) saveNotified();
    }

    private Location cachedLocation(SharedPreferences sp) {
        try {
            long latBits = sp.getLong(KEY_LOC_LAT, Long.MIN_VALUE);
            long lngBits = sp.getLong(KEY_LOC_LNG, Long.MIN_VALUE);
            if (latBits == Long.MIN_VALUE || lngBits == Long.MIN_VALUE) return null;
            long t = sp.getLong(KEY_LOC_MS, 0L);
            if (t <= 0L) return null;
            Location l = new Location("cache");
            l.setLatitude(Double.longBitsToDouble(latBits));
            l.setLongitude(Double.longBitsToDouble(lngBits));
            l.setTime(t);
            float acc = sp.getFloat(KEY_LOC_ACC, 0f);
            if (acc > 0f) l.setAccuracy(acc);
            return l;
        } catch (Exception e) {
            return null;
        }
    }

    /* ---------------- notified IDs (persisted on the phone) ---------------- */

    private static Map<String, Long> loadNotified(SharedPreferences sp) {
        Map<String, Long> out = new HashMap<>();
        try {
            JSONObject o = new JSONObject(sp.getString(KEY_NOTIFIED, "{}"));
            Iterator<String> it = o.keys();
            while (it.hasNext()) {
                String k = it.next();
                if (!k.isEmpty()) out.put(k, o.optLong(k, 0L));
            }
        } catch (Exception ignore) {
        }
        return out;
    }

    private void saveNotified() {
        try {
            // Keep the newest MAX_SEEN IDs (ids are only returned by the feed for 30 days anyway).
            List<Map.Entry<String, Long>> list = new ArrayList<>(notified.entrySet());
            java.util.Collections.sort(list, new java.util.Comparator<Map.Entry<String, Long>>() {
                @Override
                public int compare(Map.Entry<String, Long> a, Map.Entry<String, Long> b) {
                    return Long.compare(a.getValue() == null ? 0L : a.getValue(), b.getValue() == null ? 0L : b.getValue());
                }
            });
            JSONObject o = new JSONObject();
            int start = Math.max(0, list.size() - (int) MAX_SEEN);
            for (int i = start; i < list.size(); i++) {
                Map.Entry<String, Long> e = list.get(i);
                o.put(e.getKey(), e.getValue() == null ? 0L : e.getValue());
            }
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString(KEY_NOTIFIED, o.toString()).apply();
        } catch (Exception ignore) {
        }
    }

    /* ---------------- notifications ---------------- */

    private static int alertId(String messageId) {
        return 7200 + ((messageId.hashCode() & 0x7FFFFFFF) % 90000);
    }

    static boolean notifyMessage(Context ctx, AlertApi.Message m) {
        try {
            if (!hasNotificationPermission(ctx)) return false;
            createChannels(ctx);
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return false;

            String title = (m.title == null || m.title.trim().isEmpty())
                    ? ("geo".equals(m.kind) ? "Nearby offer" : "Smile Food")
                    : m.title.trim();
            String body = m.body == null ? "" : m.body.trim();
            long when = m.createdMs > 0L ? m.createdMs : System.currentTimeMillis();

            Notification.Builder b = buildAlert(ctx, title, body, when, alertId(m.id));
            nm.notify(alertId(m.id), b.build());
            AlertHistory.record(ctx, m); // keep it in the in-app history (survives swiping the notification)
            return true;
        } catch (Exception e) {
            Log.w(TAG, "notifyMessage: " + e);
            return false;
        }
    }

    private static Notification.Builder buildAlert(Context ctx, String title, String body, long when, int id) {
        Intent open = new Intent(ctx, MainActivity.class);
        open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent pi = PendingIntent.getActivity(ctx, id, open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification.Builder b = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(ctx, CH_ALERTS)
                : new Notification.Builder(ctx);
        b.setSmallIcon(R.drawable.ic_stat_smile)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setContentIntent(pi)
                .setAutoCancel(true)
                .setColor(0xFF92101F)
                .setCategory(Notification.CATEGORY_RECOMMENDATION)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setShowWhen(true)
                .setWhen(when);
        Bitmap logo = logoBitmap(ctx);
        if (logo != null) b.setLargeIcon(logo); // full-colour restaurant logo in the notification shade
        if (Build.VERSION.SDK_INT < 26) {
            // Android 7: no notification channels — set the normal notification sound + vibration.
            Uri sound = Settings.System.DEFAULT_NOTIFICATION_URI;
            b.setPriority(Notification.PRIORITY_HIGH);
            if (sound != null) b.setSound(sound);
            b.setVibrate(VIBRATE);
        }
        return b;
    }

    /** A welcome notification shown the first time notifications are allowed. */
    public static void postWelcome(Context ctx) {
        try {
            if (!hasNotificationPermission(ctx)) return;
            createChannels(ctx);
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            Notification.Builder b = buildAlert(ctx, "Smile Food",
                    "Notifications are on — announcements and nearby offers from Smile Food will appear here.",
                    System.currentTimeMillis(), ID_WELCOME);
            nm.notify(ID_WELCOME, b.build());
        } catch (Exception e) {
            Log.w(TAG, "welcome: " + e);
        }
    }

    /** Confirmation shown when background usage is allowed. */
    public static void postBackgroundReady(Context ctx) {
        try {
            if (!hasNotificationPermission(ctx)) return;
            createChannels(ctx);
            NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            Notification.Builder b = buildAlert(ctx, "Smile Food",
                    "Background alerts are on — announcements and area offers will arrive even when the app is closed.",
                    System.currentTimeMillis(), ID_BG_READY);
            nm.notify(ID_BG_READY, b.build());
        } catch (Exception e) {
            Log.w(TAG, "background ready: " + e);
        }
    }

    private static Notification buildServiceNotification(Context ctx, boolean ok, String err) {
        Intent open = new Intent(ctx, MainActivity.class);
        open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent pi = PendingIntent.getActivity(ctx, 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        String text;
        if (ok) {
            text = "Announcements & nearby offers are on";
        } else if (err != null && (err.contains("404") || err.contains("PGRST202"))) {
            text = "Alerts need setup — ask the restaurant to run the setup SQL";
        } else {
            text = "Checking for announcements — connection problem, retrying…";
        }

        Notification.Builder b = Build.VERSION.SDK_INT >= 26
                ? new Notification.Builder(ctx, CH_SERVICE)
                : new Notification.Builder(ctx);
        Bitmap logo = logoBitmap(ctx);
        if (logo != null) b.setLargeIcon(logo);
        return b.setSmallIcon(R.drawable.ic_stat_smile)
                .setContentTitle("Smile Food")
                .setContentText(text)
                .setContentIntent(pi)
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
}
