package dz.smilefood.app;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/**
 * In-app notification history for the customer app (opened from the bell button in the site
 * header). Shows every announcement / nearby offer the customer was notified about — even if
 * they swiped it away from the notification bar. Entries disappear automatically as soon as
 * the restaurant stops / deletes the message (the background service keeps the list synced
 * with the public feed).
 */
public class HistoryActivity extends Activity {

    private String lang = "en";
    private boolean rtl;
    private LinearLayout listBox;
    private boolean receiverOn;

    private final BroadcastReceiver historyReceiver = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent intent) {
            render();
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        lang = normalize(getIntent() == null ? null : getIntent().getStringExtra("lang"));
        rtl = "ar".equals(lang);

        try {
            getWindow().setStatusBarColor(BrandUi.RED_DARK);
            getWindow().setNavigationBarColor(BrandUi.RED_DARK);
        } catch (Exception ignore) {
        }

        // Make sure the watcher is running so deletions by the restaurant show up while this is open.
        CustomerAlertService.start(this);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(BrandUi.CREAM);
        root.setLayoutDirection(rtl ? View.LAYOUT_DIRECTION_RTL : View.LAYOUT_DIRECTION_LTR);

        // ---- deep-red header with back button, logo and title ----
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.VERTICAL);
        header.setBackground(BrandUi.gradient(BrandUi.RED_LIGHT, BrandUi.RED_DARK, 0, this));
        int hp = BrandUi.dp(this, 16);
        header.setPadding(hp, BrandUi.dp(this, 14), hp, BrandUi.dp(this, 16));

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);

        TextView back = new TextView(this);
        back.setText(rtl ? "→" : "←");
        back.setTextColor(Color.WHITE);
        back.setTextSize(22f);
        back.setTypeface(BrandUi.sansBold());
        back.setGravity(Gravity.CENTER);
        back.setBackground(BrandUi.roundRect(Color.parseColor("#33FFFFFF"), 999, this));
        back.setContentDescription(t("back"));
        back.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                finish();
            }
        });
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(BrandUi.dp(this, 40), BrandUi.dp(this, 40));
        blp.setMarginEnd(BrandUi.dp(this, 12));
        row.addView(back, blp);

        ImageView logo = circularLogo(44, 2f);
        LinearLayout.LayoutParams llp = new LinearLayout.LayoutParams(BrandUi.dp(this, 44), BrandUi.dp(this, 44));
        llp.setMarginEnd(BrandUi.dp(this, 12));
        row.addView(logo, llp);
        LinearLayout titles = new LinearLayout(this);
        titles.setOrientation(LinearLayout.VERTICAL);
        TextView kicker = new TextView(this);
        kicker.setText("Smile Food");
        kicker.setTextColor(BrandUi.GOLD);
        kicker.setTextSize(10.5f);
        kicker.setTypeface(BrandUi.sansBold());
        kicker.setAllCaps(true);
        kicker.setLetterSpacing(0.14f);
        titles.addView(kicker);
        TextView title = new TextView(this);
        title.setText(t("title"));
        title.setTextColor(Color.WHITE);
        title.setTextSize(23f);
        title.setTypeface(BrandUi.serifBold());
        title.setLineSpacing(BrandUi.dp(this, 1), 1f);
        titles.addView(title);
        row.addView(titles, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        header.addView(row, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        TextView subtitle = new TextView(this);
        subtitle.setText(t("subtitle"));
        subtitle.setTextColor(Color.parseColor("#FFE9C4"));
        subtitle.setTextSize(12.5f);
        subtitle.setTypeface(BrandUi.sansMedium());
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        slp.topMargin = BrandUi.dp(this, 11);
        header.addView(subtitle, slp);
        root.addView(header, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // ---- scrollable body: info note + list of messages ----
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setBackgroundColor(BrandUi.CREAM);

        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        int cp = BrandUi.dp(this, 16);
        content.setPadding(cp, BrandUi.dp(this, 14), cp, BrandUi.dp(this, 30));

        LinearLayout info = new LinearLayout(this);
        info.setOrientation(LinearLayout.HORIZONTAL);
        info.setGravity(Gravity.CENTER_VERTICAL);
        info.setBackground(BrandUi.roundRect(Color.parseColor("#FFF4DC"), 16,
                Color.parseColor("#EBD7B4"), 1f, this));
        int ip = BrandUi.dp(this, 11);
        info.setPadding(ip, ip, BrandUi.dp(this, 13), ip);

        TextView ib = new TextView(this);
        ib.setText("i");
        ib.setTextColor(Color.parseColor("#4a0a12"));
        ib.setTextSize(12f);
        ib.setTypeface(BrandUi.serifBold());
        ib.setGravity(Gravity.CENTER);
        GradientDrawable circle = new GradientDrawable();
        circle.setShape(GradientDrawable.OVAL);
        circle.setColor(BrandUi.GOLD);
        ib.setBackground(circle);
        LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(BrandUi.dp(this, 23), BrandUi.dp(this, 23));
        ilp.setMarginEnd(BrandUi.dp(this, 10));
        info.addView(ib, ilp);

        TextView itv = new TextView(this);
        itv.setText(t("info"));
        itv.setTextColor(BrandUi.BODY);
        itv.setTextSize(12.5f);
        itv.setTypeface(BrandUi.sans());
        itv.setLineSpacing(BrandUi.dp(this, 2.5f), 1f);
        info.addView(itv, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        content.addView(info, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        listBox = new LinearLayout(this);
        listBox.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams listLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        listLp.topMargin = BrandUi.dp(this, 13);
        content.addView(listBox, listLp);

        scroll.addView(content, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        root.addView(scroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        setContentView(root);
        render();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (!receiverOn) {
            try {
                IntentFilter f = new IntentFilter(AlertHistory.ACTION_CHANGED);
                if (Build.VERSION.SDK_INT >= 33) {
                    registerReceiver(historyReceiver, f, Context.RECEIVER_NOT_EXPORTED);
                } else {
                    registerReceiver(historyReceiver, f);
                }
                receiverOn = true;
            } catch (Exception ignore) {
            }
        }
        render();
    }

    @Override
    protected void onPause() {
        if (receiverOn) {
            try {
                unregisterReceiver(historyReceiver);
            } catch (Exception ignore) {
            }
            receiverOn = false;
        }
        super.onPause();
    }

    /* ---------------- rendering ---------------- */

    private void render() {
        if (listBox == null) return;
        listBox.removeAllViews();
        List<AlertHistory.Item> items;
        synchronized (AlertHistory.class) {
            SharedPreferences sp = getSharedPreferences(CustomerAlertService.PREFS, MODE_PRIVATE);
            items = AlertHistory.load(sp);
        }
        if (items.isEmpty()) {
            listBox.addView(buildEmpty());
            return;
        }
        for (AlertHistory.Item it : items) {
            listBox.addView(buildCard(it));
        }
    }

    private View buildEmpty() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setGravity(Gravity.CENTER_HORIZONTAL);
        box.setPadding(BrandUi.dp(this, 18), BrandUi.dp(this, 26),
                BrandUi.dp(this, 18), BrandUi.dp(this, 12));

        ImageView logo = new ImageView(this);
        try {
            Bitmap bm = BitmapFactory.decodeResource(getResources(), R.mipmap.ic_launcher);
            if (bm != null) logo.setImageBitmap(bm);
        } catch (Exception ignore) {
        }
        logo.setAlpha(0.94f);
        int ls = BrandUi.dp(this, 86);
        box.addView(logo, new LinearLayout.LayoutParams(ls, ls));

        TextView tt = new TextView(this);
        tt.setText(t("emptyTitle"));
        tt.setTextColor(BrandUi.INK);
        tt.setTextSize(21.5f);
        tt.setTypeface(BrandUi.serifBold());
        tt.setGravity(Gravity.CENTER);
        tt.setLineSpacing(BrandUi.dp(this, 1.5f), 1f);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        tlp.topMargin = BrandUi.dp(this, 18);
        box.addView(tt, tlp);

        TextView bb = new TextView(this);
        bb.setText(t("emptyBody"));
        bb.setTextColor(BrandUi.MUTED);
        bb.setTextSize(14.2f);
        bb.setTypeface(BrandUi.sans());
        bb.setGravity(Gravity.CENTER);
        bb.setLineSpacing(BrandUi.dp(this, 3f), 1f);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        blp.topMargin = BrandUi.dp(this, 9);
        box.addView(bb, blp);
        return box;
    }

    private View buildCard(AlertHistory.Item it) {
        boolean geo = "geo".equals(it.kind);

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(BrandUi.roundRect(BrandUi.CARD, 20, BrandUi.LINE, 1.1f, this));
        card.setElevation(BrandUi.dp(this, 1.5f));
        int p = BrandUi.dp(this, 15);
        card.setPadding(p, BrandUi.dp(this, 13), p, p);
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        clp.bottomMargin = BrandUi.dp(this, 11);
        card.setLayoutParams(clp);

        LinearLayout top = new LinearLayout(this);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setGravity(Gravity.CENTER_VERTICAL);

        LinearLayout chip = new LinearLayout(this);
        chip.setOrientation(LinearLayout.HORIZONTAL);
        chip.setGravity(Gravity.CENTER_VERTICAL);
        chip.setBackground(BrandUi.roundRect(
                geo ? Color.parseColor("#FBE4E6") : Color.parseColor("#FFF1C9"), 999, this));
        chip.setPadding(BrandUi.dp(this, 9), BrandUi.dp(this, 4),
                BrandUi.dp(this, 11), BrandUi.dp(this, 4));

        View dot = new View(this);
        GradientDrawable dg = new GradientDrawable();
        dg.setShape(GradientDrawable.OVAL);
        dg.setColor(geo ? Color.parseColor("#d03945") : BrandUi.GOLD_DARK);
        dot.setBackground(dg);
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(BrandUi.dp(this, 7), BrandUi.dp(this, 7));
        dlp.setMarginEnd(BrandUi.dp(this, 6));
        chip.addView(dot, dlp);

        TextView chipText = new TextView(this);
        chipText.setText(t(geo ? "kindGeo" : "kindAnn"));
        chipText.setTextColor(geo ? BrandUi.RED : BrandUi.GOLD_DEEP);
        chipText.setTextSize(11f);
        chipText.setTypeface(BrandUi.sansBold());
        chip.addView(chipText);
        top.addView(chip, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        top.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1f));

        TextView when = new TextView(this);
        when.setText(whenText(it.when));
        when.setTextColor(BrandUi.MUTED);
        when.setTextSize(11.5f);
        when.setTypeface(BrandUi.sansMedium());
        top.addView(when, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        card.addView(top, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        String title = it.title == null ? "" : it.title.trim();
        if (!title.isEmpty()) {
            TextView tv = new TextView(this);
            tv.setText(title);
            tv.setTextColor(BrandUi.INK);
            tv.setTextSize(18f);
            tv.setTypeface(BrandUi.serifBold());
            tv.setLineSpacing(BrandUi.dp(this, 1.5f), 1f);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = BrandUi.dp(this, 10);
            card.addView(tv, lp);
        }

        TextView body = new TextView(this);
        body.setText(it.body);
        body.setTextColor(BrandUi.BODY);
        body.setTextSize(14.8f);
        body.setTypeface(BrandUi.sans());
        body.setLineSpacing(BrandUi.dp(this, 3f), 1f);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        blp.topMargin = BrandUi.dp(this, title.isEmpty() ? 10 : 4);
        card.addView(body, blp);

        return card;
    }

    private ImageView circularLogo(int sizeDp, float ringDp) {
        ImageView logo = new ImageView(this);
        try {
            Bitmap bm = BitmapFactory.decodeResource(getResources(), R.mipmap.ic_launcher);
            if (bm != null) {
                int inner = BrandUi.dp(this, sizeDp - 2 * ringDp);
                logo.setImageBitmap(BrandUi.circleBitmap(bm, inner));
            }
        } catch (Exception ignore) {
        }
        int ring = BrandUi.dp(this, ringDp);
        logo.setPadding(ring, ring, ring, ring);
        logo.setBackground(BrandUi.roundRect(Color.WHITE, 999, this));
        logo.setLayoutParams(new LinearLayout.LayoutParams(BrandUi.dp(this, sizeDp), BrandUi.dp(this, sizeDp)));
        return logo;
    }

    /* ---------------- texts ---------------- */

    private static String normalize(String s) {
        if (s == null) return "en";
        s = s.trim().toLowerCase(Locale.US);
        if (s.startsWith("ar")) return "ar";
        if (s.startsWith("fr")) return "fr";
        return "en";
    }

    private String t(String k) {
        if ("fr".equals(lang)) {
            if (k.equals("title")) return "Notifications";
            if (k.equals("subtitle")) return "Annonces et offres à proximité";
            if (k.equals("info")) return "Les messages restent ici même si vous les effacez de la barre de notifications. Ils disparaissent automatiquement quand Smile Food les supprime.";
            if (k.equals("emptyTitle")) return "Aucune notification pour le moment";
            if (k.equals("emptyBody")) return "Les annonces et offres à proximité de Smile Food apparaîtront ici — même si vous les effacez par erreur de la barre de notifications.";
            if (k.equals("kindAnn")) return "Annonce";
            if (k.equals("kindGeo")) return "Offre à proximité";
            if (k.equals("today")) return "Aujourd'hui";
            if (k.equals("yesterday")) return "Hier";
            if (k.equals("back")) return "Retour";
            return k;
        }
        if ("ar".equals(lang)) {
            if (k.equals("title")) return "الإشعارات";
            if (k.equals("subtitle")) return "الإعلانات والعروض القريبة";
            if (k.equals("info")) return "تبقى الرسائل هنا حتى إذا مسحتها من شريط الإشعارات، وتختفي تلقائياً عندما يحذفها مطعم Smile Food.";
            if (k.equals("emptyTitle")) return "لا توجد إشعارات بعد";
            if (k.equals("emptyBody")) return "ستظهر هنا إعلانات Smile Food والعروض القريبة — حتى إذا مسحتها من شريط الإشعارات بالخطأ.";
            if (k.equals("kindAnn")) return "إعلان";
            if (k.equals("kindGeo")) return "عرض قريب";
            if (k.equals("today")) return "اليوم";
            if (k.equals("yesterday")) return "أمس";
            if (k.equals("back")) return "رجوع";
            return k;
        }
        if (k.equals("title")) return "Notifications";
        if (k.equals("subtitle")) return "Announcements & nearby offers";
        if (k.equals("info")) return "Messages stay here even if you clear them from the notification bar. They disappear automatically when Smile Food removes them.";
        if (k.equals("emptyTitle")) return "No notifications yet";
        if (k.equals("emptyBody")) return "Announcements and nearby offers from Smile Food will appear here — even if you accidentally clear them from the notification bar.";
        if (k.equals("kindAnn")) return "Announcement";
        if (k.equals("kindGeo")) return "Nearby offer";
        if (k.equals("today")) return "Today";
        if (k.equals("yesterday")) return "Yesterday";
        if (k.equals("back")) return "Back";
        return k;
    }

    private String whenText(long when) {
        if (when <= 0L) return "";
        try {
            Calendar now = Calendar.getInstance();
            Calendar t = Calendar.getInstance();
            t.setTimeInMillis(when);
            String hm = new SimpleDateFormat("HH:mm", Locale.US).format(new Date(when));
            boolean sameDay = now.get(Calendar.YEAR) == t.get(Calendar.YEAR)
                    && now.get(Calendar.DAY_OF_YEAR) == t.get(Calendar.DAY_OF_YEAR);
            if (sameDay) return t("today") + " · " + hm;
            Calendar y = (Calendar) now.clone();
            y.add(Calendar.DAY_OF_YEAR, -1);
            boolean yesterday = y.get(Calendar.YEAR) == t.get(Calendar.YEAR)
                    && y.get(Calendar.DAY_OF_YEAR) == t.get(Calendar.DAY_OF_YEAR);
            if (yesterday) return t("yesterday") + " · " + hm;
            String d = new SimpleDateFormat("dd/MM/yyyy", Locale.US).format(new Date(when));
            return d + " · " + hm;
        } catch (Exception e) {
            return "";
        }
    }
}
