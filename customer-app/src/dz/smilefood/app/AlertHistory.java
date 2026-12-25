package dz.smilefood.app;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Set;

/**
 * On-phone notification history for the customer app.
 *
 * Every announcement / area offer that was actually shown as a notification is kept here, so
 * the customer can still read it after accidentally clearing it from the notification bar.
 * The history is synced with the restaurant's public feed on every poll: as soon as a message
 * is stopped / deleted by the restaurant (or expires) it leaves the feed and is removed from
 * this history (and from the notification bar) automatically.
 *
 * Stored in SharedPreferences (same file as the alert service) — nothing is sent anywhere.
 */
final class AlertHistory {

    static final String KEY = "history_v1";
    static final String ACTION_CHANGED = "dz.smilefood.app.ALERT_HISTORY_CHANGED";
    static final int MAX = 100;

    static final class Item {
        String id = "";
        String kind = "";   // "announcement" | "geo"
        String title = "";
        String body = "";
        long when;          // local time (ms) when the notification was shown
    }

    private AlertHistory() {
    }

    static List<Item> load(SharedPreferences sp) {
        List<Item> out = new ArrayList<>();
        try {
            JSONArray arr = new JSONArray(sp.getString(KEY, "[]"));
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o == null) continue;
                Item it = new Item();
                it.id = o.optString("id", "");
                it.kind = o.optString("kind", "");
                it.title = o.optString("title", "");
                it.body = o.optString("body", "");
                it.when = o.optLong("when", 0L);
                if (it.id.isEmpty() || it.body.isEmpty()) continue;
                out.add(it);
            }
        } catch (Exception ignore) {
        }
        return out;
    }

    static void save(SharedPreferences sp, List<Item> list) {
        try {
            JSONArray arr = new JSONArray();
            int n = Math.min(list == null ? 0 : list.size(), MAX);
            for (int i = 0; i < n; i++) {
                Item it = list.get(i);
                if (it == null || it.id == null || it.id.isEmpty()) continue;
                JSONObject o = new JSONObject();
                o.put("id", it.id);
                o.put("kind", it.kind == null ? "" : it.kind);
                o.put("title", it.title == null ? "" : it.title);
                o.put("body", it.body == null ? "" : it.body);
                o.put("when", it.when);
                arr.put(o);
            }
            sp.edit().putString(KEY, arr.toString()).apply();
        } catch (Exception ignore) {
        }
    }

    /** Remembers a message that was just shown as a notification (newest first). */
    static void record(Context ctx, AlertApi.Message m) {
        if (ctx == null || m == null || m.id == null || m.id.isEmpty()) return;
        SharedPreferences sp = ctx.getApplicationContext()
                .getSharedPreferences(CustomerAlertService.PREFS, Context.MODE_PRIVATE);
        synchronized (AlertHistory.class) {
            List<Item> list = load(sp);
            for (Iterator<Item> it = list.iterator(); it.hasNext(); ) {
                Item x = it.next();
                if (m.id.equals(x.id)) it.remove();
            }
            Item item = fromMessage(m);
            item.when = System.currentTimeMillis();
            list.add(0, item);
            while (list.size() > MAX) list.remove(list.size() - 1);
            save(sp, list);
        }
        notifyChanged(ctx);
    }

    /**
     * Upgrade helper: messages that were already notified by an older app version have no
     * history entry yet — add them (still-active ones only) so the history is complete.
     */
    static void backfill(Context ctx, List<AlertApi.Message> feed, Set<String> notifiedIds) {
        if (ctx == null || feed == null || feed.isEmpty() || notifiedIds == null || notifiedIds.isEmpty()) return;
        boolean added = false;
        SharedPreferences sp = ctx.getApplicationContext()
                .getSharedPreferences(CustomerAlertService.PREFS, Context.MODE_PRIVATE);
        synchronized (AlertHistory.class) {
            List<Item> list = load(sp);
            Set<String> have = new HashSet<>();
            for (Item x : list) have.add(x.id);
            long now = System.currentTimeMillis();
            // feed is newest-first; walk backwards and insert at 0 so newest ends up first.
            for (int i = feed.size() - 1; i >= 0; i--) {
                AlertApi.Message m = feed.get(i);
                if (m == null || m.id == null || !notifiedIds.contains(m.id) || have.contains(m.id)) continue;
                Item item = fromMessage(m);
                item.when = (m.createdMs > 0L && m.createdMs <= now) ? m.createdMs : now;
                list.add(0, item);
                have.add(m.id);
                added = true;
            }
            if (added) {
                while (list.size() > MAX) list.remove(list.size() - 1);
                save(sp, list);
            }
        }
        if (added) notifyChanged(ctx);
    }

    private static Item fromMessage(AlertApi.Message m) {
        Item item = new Item();
        item.id = m.id == null ? "" : m.id;
        item.kind = m.kind == null ? "" : m.kind;
        item.title = m.title == null ? "" : m.title;
        item.body = m.body == null ? "" : m.body;
        item.when = System.currentTimeMillis();
        return item;
    }

    /** Lets an open history screen refresh itself as soon as the background service changes it. */
    static void notifyChanged(Context ctx) {
        try {
            Intent i = new Intent(ACTION_CHANGED);
            i.setPackage(ctx.getPackageName());
            ctx.sendBroadcast(i);
        } catch (Exception ignore) {
        }
    }
}
