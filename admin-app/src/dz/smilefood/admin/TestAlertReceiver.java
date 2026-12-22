package dz.smilefood.admin;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Handles the "Test sound" action on the ongoing "Order alerts are on" notification. */
public class TestAlertReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        try {
            OrderWatchService.postTestAlert(context);
        } catch (Exception ignore) {
        }
    }
}
