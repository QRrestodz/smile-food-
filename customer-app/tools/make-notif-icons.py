# Generates the notification status-bar icon (res/drawable-*/ic_stat_smile.png) from
# tools/icon-source.png: the restaurant logo (chef hat + smiley) as a white silhouette
# with transparency, so Android can tint it in the status bar (status-bar icons are
# always single-colour). The full-colour launcher icon (mipmap ic_launcher) is shown as
# the notification's large icon in the notification shade.
#
# Usage:  python tools/make-notif-icons.py        (needs Pillow + numpy)
from PIL import Image
import numpy as np
import os

root = os.path.dirname(os.path.abspath(__file__))
res = os.path.normpath(os.path.join(root, "..", "res"))
src = Image.open(os.path.join(root, "icon-source.png")).convert("RGB")
a = np.asarray(src).astype(np.float32)

# The logo emblem (cream hat + yellow band/eyes/smile) has a high green channel;
# the red background does not. Soft threshold keeps the anti-aliased edges smooth.
g = a[:, :, 1]
alpha = np.clip((g - 70.0) / 50.0, 0.0, 1.0)

ys, xs = np.where(alpha > 0.06)
x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
crop = alpha[y0:y1, x0:x1]
h, w = crop.shape

canvas = np.zeros((h, w, 4), dtype=np.uint8)
canvas[:, :, :3] = 255
canvas[:, :, 3] = np.round(crop * 255).astype(np.uint8)
emblem = Image.fromarray(canvas, "RGBA")

RESAMPLE = getattr(Image, "Resampling", Image).LANCZOS
# 24dp status-bar icon by Android convention, with 1dp padding around the 22dp logo.
densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
for name, scale in densities.items():
    box = int(round(24 * scale))
    inner = int(round(22 * scale))
    r = inner / float(max(w, h))
    nw, nh = max(1, int(round(w * r))), max(1, int(round(h * r)))
    out = Image.new("RGBA", (box, box), (0, 0, 0, 0))
    glyph = emblem.resize((nw, nh), RESAMPLE)
    out.alpha_composite(glyph, ((box - nw) // 2, (box - nh) // 2))
    d = os.path.join(res, "drawable-" + name)
    os.makedirs(d, exist_ok=True)
    out.save(os.path.join(d, "ic_stat_smile.png"), optimize=True)
    print("wrote", os.path.join(d, "ic_stat_smile.png"), out.size)
