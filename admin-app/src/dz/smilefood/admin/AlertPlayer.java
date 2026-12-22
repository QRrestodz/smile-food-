package dz.smilefood.admin;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.MediaPlayer;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.provider.Settings;
import android.util.Log;

/**
 * Plays the phone's alarm ringtone on the alarm stream (audible even when the ringer is on
 * silent / vibrate) and vibrates with a long pattern. Used for new-order alerts and the
 * "Test sound" action. Stops automatically after 12 seconds or when the app is opened.
 */
final class AlertPlayer {

    private static final String TAG = "SmileAlert";
    private static final long RING_MS = 12000L;
    private static final long[] PATTERN =
            new long[]{0, 800, 300, 800, 300, 1200, 400, 800, 300, 800, 300, 1200};

    private static final Object LOCK = new Object();
    private static final Handler HANDLER = new Handler(Looper.getMainLooper());
    private static MediaPlayer player;
    private static Runnable stopTask;

    private AlertPlayer() {
    }

    static void alert(Context ctx) {
        playSound(ctx);
        vibrate(ctx);
    }

    static void playSound(Context ctx) {
        synchronized (LOCK) {
            stopLocked();
            Uri uri = alarmUri(ctx);
            if (uri == null) return;
            try {
                boolean alarmVolume = true;
                AudioManager am = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
                if (am != null && am.getStreamVolume(AudioManager.STREAM_ALARM) <= 0) alarmVolume = false;
                AudioAttributes attrs = new AudioAttributes.Builder()
                        .setUsage(alarmVolume ? AudioAttributes.USAGE_ALARM : AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build();
                final MediaPlayer mp = new MediaPlayer();
                mp.setAudioAttributes(attrs);
                mp.setDataSource(ctx, uri);
                mp.setLooping(true);
                mp.prepare();
                mp.start();
                player = mp;
                stopTask = new Runnable() {
                    @Override
                    public void run() {
                        synchronized (LOCK) {
                            if (player == mp) stopLocked();
                        }
                    }
                };
                HANDLER.postDelayed(stopTask, RING_MS);
            } catch (Exception e) {
                Log.w(TAG, "playSound: " + e);
            }
        }
    }

    @SuppressWarnings("deprecation")
    static void vibrate(Context ctx) {
        try {
            Vibrator v;
            if (Build.VERSION.SDK_INT >= 31) {
                VibratorManager vm = (VibratorManager) ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
                v = vm != null ? vm.getDefaultVibrator() : null;
            } else {
                v = (Vibrator) ctx.getSystemService(Context.VIBRATOR_SERVICE);
            }
            if (v == null || !v.hasVibrator()) return;
            if (Build.VERSION.SDK_INT >= 26) {
                v.vibrate(VibrationEffect.createWaveform(PATTERN, -1));
            } else {
                v.vibrate(PATTERN, -1);
            }
        } catch (Exception e) {
            Log.w(TAG, "vibrate: " + e);
        }
    }

    static void stop() {
        synchronized (LOCK) {
            stopLocked();
        }
    }

    private static void stopLocked() {
        if (stopTask != null) {
            try { HANDLER.removeCallbacks(stopTask); } catch (Exception ignore) {
            }
            stopTask = null;
        }
        if (player != null) {
            try { if (player.isPlaying()) player.stop(); } catch (Exception ignore) {
            }
            try { player.release(); } catch (Exception ignore) {
            }
            player = null;
        }
    }

    /** The phone's alarm sound; falls back to notification sound if no alarm is set. */
    static Uri alarmUri(Context ctx) {
        Uri u = null;
        try { u = Settings.System.DEFAULT_ALARM_ALERT_URI; } catch (Exception ignore) {
        }
        if (u == null) {
            try { u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM); } catch (Exception ignore) {
            }
        }
        if (u == null) {
            try { u = Settings.System.DEFAULT_NOTIFICATION_URI; } catch (Exception ignore) {
            }
        }
        if (u == null) {
            try { u = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION); } catch (Exception ignore) {
            }
        }
        return u;
    }
}
