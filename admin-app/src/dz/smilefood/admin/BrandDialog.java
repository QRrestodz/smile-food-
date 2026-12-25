package dz.smilefood.admin;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.StateListDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.Window;
import android.view.WindowManager;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Branded Smile Food dialog used for the update prompt and every system-permission /
 * battery message: a rounded cream card with a deep-red gradient header, the restaurant logo,
 * serif title, gold primary button and soft outlined secondary buttons.
 */
public class BrandDialog extends Dialog {

    /** Texts and callbacks for one dialog. */
    public static final class Options {
        public int kicker = 0;          // string resource (0 = app name)
        public int title = 0;           // string resource or use titleText
        public int message = 0;         // string resource or use messageText
        public String kickerText;
        public String titleText;
        public String messageText;
        public String primary;
        public Runnable onPrimary;
        public String secondary;
        public Runnable onSecondary;
        public String neutral;
        public Runnable onNeutral;
    }

    private final Activity activity;

    public static BrandDialog show(Activity a, Options o) {
        BrandDialog d = new BrandDialog(a, o);
        try {
            d.show();
        } catch (Exception ignore) {
        }
        return d;
    }

    private BrandDialog(Activity a, final Options o) {
        super(a, android.R.style.Theme_Material_Light_Dialog_NoActionBar);
        this.activity = a;
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        setCanceledOnTouchOutside(true);

        final String kicker = o.kickerText != null ? o.kickerText
                : (o.kicker != 0 ? a.getString(o.kicker) : "Smile Food");
        final String title = o.titleText != null ? o.titleText
                : (o.title != 0 ? a.getString(o.title) : "");
        final String message = o.messageText != null ? o.messageText
                : (o.message != 0 ? a.getString(o.message) : "");

        FrameLayout wrap = new FrameLayout(a);
        int wp = BrandUi.dp(a, 12);
        wrap.setPadding(wp, BrandUi.dp(a, 12), wp, BrandUi.dp(a, 12));

        LinearLayout card = new LinearLayout(a);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(BrandUi.roundRect(BrandUi.CARD, 26, BrandUi.LINE, 1.2f, a));
        card.setElevation(BrandUi.dp(a, 10));

        // ---- header: logo + kicker + title on deep-red gradient ----
        LinearLayout header = new LinearLayout(a);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        int hp = BrandUi.dp(a, 17);
        header.setPadding(hp, hp, hp, hp);
        header.setBackground(BrandUi.topRoundedGradient(BrandUi.RED_LIGHT, BrandUi.RED_DARK, 26, a));

        ImageView logo = new ImageView(a);
        Bitmap bm = BitmapFactory.decodeResource(a.getResources(), R.mipmap.ic_launcher);
        if (bm != null) {
            int sz = BrandUi.dp(a, 49);
            logo.setImageBitmap(BrandUi.circleBitmap(bm, sz));
        }
        logo.setPadding(BrandUi.dp(a, 2.5f), BrandUi.dp(a, 2.5f), BrandUi.dp(a, 2.5f), BrandUi.dp(a, 2.5f));
        logo.setBackground(BrandUi.roundRect(Color.WHITE, 999, a));
        LinearLayout.LayoutParams llp = new LinearLayout.LayoutParams(BrandUi.dp(a, 54), BrandUi.dp(a, 54));
        llp.setMarginEnd(BrandUi.dp(a, 13));
        header.addView(logo, llp);

        LinearLayout titles = new LinearLayout(a);
        titles.setOrientation(LinearLayout.VERTICAL);
        TextView kv = new TextView(a);
        kv.setText(kicker);
        kv.setTextColor(BrandUi.GOLD);
        kv.setTextSize(10.5f);
        kv.setTypeface(BrandUi.sansBold());
        kv.setAllCaps(true);
        kv.setLetterSpacing(0.13f);
        kv.setSingleLine(true);
        kv.setEllipsize(TextUtils.TruncateAt.END);
        titles.addView(kv);

        TextView tv = new TextView(a);
        tv.setText(title);
        tv.setTextColor(Color.WHITE);
        tv.setTextSize(20.5f);
        tv.setTypeface(BrandUi.serifBold());
        tv.setLineSpacing(BrandUi.dp(a, 1), 1f);
        titles.addView(tv, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        header.addView(titles, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        card.addView(header, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // gold accent strip separating the header from the body
        android.view.View accent = new android.view.View(a);
        accent.setBackground(BrandUi.gradient(BrandUi.GOLD, Color.parseColor("#ee6f2d"), 0, a));
        card.addView(accent, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, BrandUi.dp(a, 3)));

        // ---- body: message + buttons ----
        LinearLayout body = new LinearLayout(a);
        body.setOrientation(LinearLayout.VERTICAL);
        int bp = BrandUi.dp(a, 18);
        body.setPadding(bp, BrandUi.dp(a, 16), bp, bp);

        TextView mv = new TextView(a);
        mv.setText(message);
        mv.setTextColor(BrandUi.BODY);
        mv.setTextSize(14.5f);
        mv.setLineSpacing(BrandUi.dp(a, 3.2f), 1f);
        mv.setTypeface(BrandUi.sans());
        body.addView(mv, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        if (!TextUtils.isEmpty(o.primary)) {
            TextView p = makeButton(a, o.primary, true);
            p.setOnClickListener(new android.view.View.OnClickListener() {
                @Override public void onClick(android.view.View v) {
                    dismiss();
                    runQuietly(o.onPrimary);
                }
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, BrandUi.dp(a, 50));
            lp.topMargin = BrandUi.dp(a, 18);
            body.addView(p, lp);
        }

        if (!TextUtils.isEmpty(o.secondary) || !TextUtils.isEmpty(o.neutral)) {
            LinearLayout row = new LinearLayout(a);
            row.setOrientation(LinearLayout.HORIZONTAL);
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            rlp.topMargin = BrandUi.dp(a, 10);
            boolean two = !TextUtils.isEmpty(o.secondary) && !TextUtils.isEmpty(o.neutral);
            if (!TextUtils.isEmpty(o.secondary)) {
                TextView s = makeButton(a, o.secondary, false);
                s.setOnClickListener(new android.view.View.OnClickListener() {
                    @Override public void onClick(android.view.View v) {
                        dismiss();
                        runQuietly(o.onSecondary);
                    }
                });
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                        0, BrandUi.dp(a, 44), 1f);
                if (two) lp.setMarginEnd(BrandUi.dp(a, 10));
                row.addView(s, lp);
            }
            if (!TextUtils.isEmpty(o.neutral)) {
                TextView n = makeButton(a, o.neutral, false);
                n.setOnClickListener(new android.view.View.OnClickListener() {
                    @Override public void onClick(android.view.View v) {
                        dismiss();
                        runQuietly(o.onNeutral);
                    }
                });
                row.addView(n, new LinearLayout.LayoutParams(0, BrandUi.dp(a, 44), 1f));
            }
            body.addView(row, rlp);
        }

        card.addView(body, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        wrap.addView(card, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        setContentView(wrap);

        Window w = getWindow();
        if (w != null) {
            w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.dimAmount = 0.58f;
            w.setAttributes(lp);
            w.setGravity(Gravity.CENTER);
        }
    }

    private static void runQuietly(Runnable r) {
        if (r == null) return;
        try {
            r.run();
        } catch (Exception ignore) {
        }
    }

    private static TextView makeButton(Context c, String label, boolean primary) {
        TextView b = new TextView(c);
        b.setText(label);
        b.setGravity(Gravity.CENTER);
        b.setSingleLine(true);
        b.setEllipsize(TextUtils.TruncateAt.END);
        b.setClickable(true);
        b.setFocusable(true);
        b.setAllCaps(false);
        b.setContentDescription(label);
        if (primary) {
            StateListDrawable sd = new StateListDrawable();
            sd.addState(new int[]{android.R.attr.state_pressed},
                    BrandUi.roundRect(Color.parseColor("#e3a400"), 16, c));
            sd.addState(new int[]{},
                    BrandUi.gradient(BrandUi.GOLD_LIGHT, BrandUi.GOLD_DARK, 16, c));
            b.setBackground(sd);
            b.setTextColor(Color.parseColor("#4a0a12"));
            b.setTextSize(15.5f);
            b.setTypeface(BrandUi.sansBold());
        } else {
            StateListDrawable sd = new StateListDrawable();
            sd.addState(new int[]{android.R.attr.state_pressed},
                    BrandUi.roundRect(Color.parseColor("#f4e6d3"), 14, c));
            sd.addState(new int[]{},
                    BrandUi.roundRect(BrandUi.SOFT, 14, BrandUi.LINE, 1.2f, c));
            b.setBackground(sd);
            b.setTextColor(BrandUi.RED);
            b.setTextSize(13.5f);
            b.setTypeface(BrandUi.sansBold());
        }
        int px = BrandUi.dp(c, 10);
        b.setPadding(px, 0, px, 0);
        return b;
    }

    @Override
    protected void onStart() {
        super.onStart();
        try {
            Window w = getWindow();
            if (w == null || activity == null) return;
            int screen = activity.getResources().getDisplayMetrics().widthPixels;
            int wpx = Math.min(screen - BrandUi.dp(activity, 20), BrandUi.dp(activity, 400));
            w.setLayout(wpx, ViewGroup.LayoutParams.WRAP_CONTENT);
        } catch (Exception ignore) {
        }
    }
}
