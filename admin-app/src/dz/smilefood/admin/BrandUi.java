package dz.smilefood.admin;

import android.app.Activity;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * Shared visual helpers for Smile Food's branded dialogs, message bars and history screen:
 * cream / deep-red / gold palette matching the website, rounded corners and serif titles.
 */
final class BrandUi {

    static final int RED = Color.parseColor("#92101f");
    static final int RED_DARK = Color.parseColor("#6f0b17");
    static final int RED_LIGHT = Color.parseColor("#b0142b");
    static final int GOLD = Color.parseColor("#f5b800");
    static final int GOLD_LIGHT = Color.parseColor("#ffd24a");
    static final int GOLD_DARK = Color.parseColor("#e8a000");
    static final int GOLD_DEEP = Color.parseColor("#7a4c00");
    static final int CREAM = Color.parseColor("#fbf6ee");
    static final int CARD = Color.parseColor("#fffdf9");
    static final int INK = Color.parseColor("#2a1a17");
    static final int BODY = Color.parseColor("#4a3832");
    static final int MUTED = Color.parseColor("#7a6860");
    static final int LINE = Color.parseColor("#ead9c3");
    static final int SOFT = Color.parseColor("#fff8ee");

    private static final String TAG_TOAST = "sfBrandToast";

    private BrandUi() {
    }

    static int dp(Context c, float v) {
        return Math.round(v * c.getResources().getDisplayMetrics().density);
    }

    static Typeface sans() {
        return Typeface.create("sans-serif", Typeface.NORMAL);
    }

    static Typeface sansMedium() {
        return Typeface.create("sans-serif-medium", Typeface.NORMAL);
    }

    static Typeface sansBold() {
        return Typeface.create("sans-serif", Typeface.BOLD);
    }

    static Typeface serifBold() {
        return Typeface.create("serif", Typeface.BOLD);
    }

    static GradientDrawable roundRect(int color, float radiusDp, Context c) {
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.RECTANGLE);
        g.setColor(color);
        g.setCornerRadius(dp(c, radiusDp));
        return g;
    }

    static GradientDrawable roundRect(int color, float radiusDp, int strokeColor, float strokeDp, Context c) {
        GradientDrawable g = roundRect(color, radiusDp, c);
        g.setStroke(Math.max(1, dp(c, strokeDp)), strokeColor);
        return g;
    }

    static GradientDrawable gradient(int start, int end, float radiusDp, Context c) {
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TL_BR, new int[]{start, end});
        g.setShape(GradientDrawable.RECTANGLE);
        g.setCornerRadius(dp(c, radiusDp));
        return g;
    }

    /** Gradient rectangle rounded only on the top corners (dialog/screen header). */
    static GradientDrawable topRoundedGradient(int start, int end, float radiusDp, Context c) {
        GradientDrawable g = gradient(start, end, 0, c);
        float r = dp(c, radiusDp);
        g.setCornerRadii(new float[]{r, r, r, r, 0, 0, 0, 0});
        return g;
    }

    /** Circular crop of a bitmap (the restaurant logo in headers/badges). */
    static Bitmap circleBitmap(Bitmap src, int sizePx) {
        if (src == null || sizePx <= 0) return src;
        try {
            Bitmap scaled = Bitmap.createScaledBitmap(src, sizePx, sizePx, true);
            Bitmap out = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888);
            Canvas c = new Canvas(out);
            Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
            p.setShader(new BitmapShader(scaled, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP));
            float r = sizePx / 2f;
            c.drawCircle(r, r, r, p);
            return out;
        } catch (Exception e) {
            return src;
        }
    }

    static View dividerLine(Context c, int color, float heightDp) {
        View v = new View(c);
        v.setBackgroundColor(color);
        v.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Math.max(1, dp(c, heightDp))));
        return v;
    }

    /**
     * A rounded brand-coloured message bar floating above the content (replaces the plain
     * system toast for permission / background messages). Positive bars are deep red with a
     * gold check; warnings are dark warm brown with a coral "!" badge.
     */
    static void toast(final Activity a, CharSequence msg, boolean positive, int bottomMarginDp) {
        if (a == null || a.isFinishing()) return;
        if (Build.VERSION.SDK_INT >= 17 && a.isDestroyed()) return;
        if (msg == null || msg.length() == 0) return;
        final ViewGroup content = a.findViewById(android.R.id.content);
        if (content == null) return;

        View old = content.findViewWithTag(TAG_TOAST);
        if (old != null) {
            try { content.removeView(old); } catch (Exception ignore) { }
        }

        LinearLayout row = new LinearLayout(a);
        row.setTag(TAG_TOAST);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(a, 15), dp(a, 12), dp(a, 15), dp(a, 12));
        GradientDrawable bg = gradient(
                positive ? Color.parseColor("#8c0e1c") : Color.parseColor("#3c2c27"),
                positive ? Color.parseColor("#a81227") : Color.parseColor("#4f3a33"),
                18, a);
        bg.setStroke(dp(a, 1.1f), positive ? GOLD : Color.parseColor("#7a6860"));
        row.setBackground(bg);
        row.setElevation(dp(a, 8));

        TextView badge = new TextView(a);
        badge.setText(positive ? "✓" : "!");
        badge.setTextColor(positive ? Color.parseColor("#4a0a12") : Color.WHITE);
        badge.setTextSize(13f);
        badge.setTypeface(sansBold());
        badge.setGravity(Gravity.CENTER);
        GradientDrawable dot = new GradientDrawable();
        dot.setShape(GradientDrawable.OVAL);
        dot.setColor(positive ? GOLD : Color.parseColor("#e4586a"));
        badge.setBackground(dot);
        int ds = dp(a, 26);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(ds, ds);
        blp.setMarginEnd(dp(a, 10));
        row.addView(badge, blp);

        TextView tv = new TextView(a);
        tv.setText(msg);
        tv.setTextColor(Color.WHITE);
        tv.setTextSize(13.8f);
        tv.setTypeface(sansMedium());
        tv.setLineSpacing(dp(a, 2.5f), 1f);
        tv.setMaxLines(4);
        row.addView(tv, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.gravity = Gravity.BOTTOM;
        int side = dp(a, 14);
        lp.setMargins(side, 0, side, dp(a, bottomMarginDp));
        content.addView(row, lp);

        row.setAlpha(0f);
        row.setTranslationY(dp(a, 16));
        row.animate().alpha(1f).translationY(0f).setDuration(220).start();
        final Handler handler = new Handler(Looper.getMainLooper());
        final View bar = row;
        handler.postDelayed(new Runnable() {
            @Override public void run() {
                if (bar.getParent() == null) return;
                bar.animate().alpha(0f).translationY(dp(a, 12)).setDuration(200)
                        .withEndAction(new Runnable() {
                            @Override public void run() {
                                try {
                                    ViewGroup p = (ViewGroup) bar.getParent();
                                    if (p != null) p.removeView(bar);
                                } catch (Exception ignore) {
                                }
                            }
                        }).start();
            }
        }, 5200L);
    }
}
