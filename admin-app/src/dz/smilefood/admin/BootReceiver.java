package dz.smilefood.admin;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Restarts the background order watcher after the phone reboots or the app is updated. */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        try {
            boolean watch = context.getSharedPreferences(OrderWatchService.PREFS, Context.MODE_PRIVATE)
                    .getBoolean("watch", false);
            if (watch) OrderWatchService.start(context);
        } catch (Exception ignore) {
        }
    }
}
