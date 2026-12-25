package dz.smilefood.app;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.SystemClock;

/**
 * Restarts the background announcement/offer watcher after the phone reboots or the app is
 * updated, and acts as a periodic watchdog that revives the service if the phone stopped it.
 */
public class CustomerBootReceiver extends BroadcastReceiver {

    static final String ACTION_WATCHDOG = "dz.smilefood.app.CUSTOMER_WATCHDOG";
    private static final long WATCHDOG_MS = 15L * 60L * 1000L;

    @Override
    public void onReceive(Context context, Intent intent) {
        try {
            String action = intent != null ? intent.getAction() : null;
            boolean watchdog = ACTION_WATCHDOG.equals(action);
            boolean alerts = context.getSharedPreferences(CustomerAlertService.PREFS, Context.MODE_PRIVATE)
                    .getBoolean("alerts", false);
            if (alerts) {
                CustomerAlertService.start(context);
                if (!watchdog) schedule(context);
            }
        } catch (Exception ignore) {
        }
    }

    /** Schedules a repeating wake-up that pings the service every 15 minutes. */
    static void schedule(Context context) {
        try {
            AlarmManager am = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
            if (am == null) return;
            Intent i = new Intent(context, CustomerBootReceiver.class).setAction(ACTION_WATCHDOG);
            PendingIntent pi = PendingIntent.getBroadcast(context, 4, i,
                    PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            am.setInexactRepeating(AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    SystemClock.elapsedRealtime() + WATCHDOG_MS, WATCHDOG_MS, pi);
        } catch (Exception ignore) {
        }
    }
}
