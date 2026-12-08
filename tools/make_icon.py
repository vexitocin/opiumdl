#!/usr/bin/env python3
"""
Generates Resources/Opium.icns (app icon) and Resources/MenuIcon.png (menu bar glyph).
Needs Pillow + numpy.

    python3 tools/make_icon.py            # round, glossy OS X style (default)
    python3 tools/make_icon.py squircle   # modern rounded square
"""
import io, math, os, struct, sys
import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

SHAPE = sys.argv[1] if len(sys.argv) > 1 else "round"
HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, "..", "Resources")
os.makedirs(RES, exist_ok=True)

S = 2048          # supersampled canvas
OUT = 1024
C = S / 2

def blank(): return Image.new("RGBA", (S, S), (0, 0, 0, 0))

def petals(orbit, radius, color, rot=0.0, n=5, cy_off=0.0):
    layer = blank()
    d = ImageDraw.Draw(layer)
    for i in range(n):
        a = math.radians(-90 + rot + i * 360 / n)
        px, py = C + orbit * math.cos(a), C + cy_off + orbit * math.sin(a)
        d.ellipse((px - radius, py - radius, px + radius, py + radius), fill=color)
    return layer

# ---------------- shape mask ----------------
mask = Image.new("L", (S, S), 0)
md = ImageDraw.Draw(mask)
if SHAPE == "round":
    R = S * 0.43
    md.ellipse((C - R, C - R, C + R, C + R), fill=255)
else:
    m = int(S * 0.098)
    md.rounded_rectangle((m, m, S - m, S - m), int((S - 2 * m) * 0.225), fill=255)
    R = (S - 2 * m) / 2

# ---------------- background gradient ----------------
yy, xx = np.mgrid[0:S, 0:S].astype(np.float32)
t = (xx * 0.40 + yy * 0.60) / S
stops = [(0.0, (26, 10, 66)), (0.5, (78, 40, 178)), (1.0, (190, 72, 214))]
rgb = np.zeros((S, S, 3), np.float32)
for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
    sel = (t >= t0) & (t <= t1)
    k = ((t - t0) / (t1 - t0))[sel][:, None]
    rgb[sel] = np.array(c0) * (1 - k) + np.array(c1) * k
# light bouncing up from the bottom edge, like classic Aqua-era icons
d2 = np.sqrt((xx - C) ** 2 + (yy - (C + R * 0.80)) ** 2)
glow = np.clip(1 - d2 / (R * 1.05), 0, 1) ** 2
rgb += glow[..., None] * np.array([120, 70, 150], np.float32) * 0.55
bg = Image.fromarray(rgb.clip(0, 255).astype(np.uint8), "RGB").convert("RGBA")

canvas = blank()

# ---------------- drop shadow ----------------
sh = Image.new("L", (S, S), 0)
ImageDraw.Draw(sh).ellipse((C - R, C - R + S * 0.03, C + R, C + R + S * 0.03), fill=150) if SHAPE == "round" \
    else ImageDraw.Draw(sh).rounded_rectangle((S * 0.098, S * 0.098 + S * 0.03, S * 0.902, S * 0.902 + S * 0.03),
                                              int(S * 0.18), fill=150)
sh = sh.filter(ImageFilter.GaussianBlur(S * 0.02))
shadow = Image.new("RGBA", (S, S), (8, 0, 24, 0))
shadow.putalpha(sh)
canvas = Image.alpha_composite(canvas, shadow)

# ---------------- disc ----------------
disc = Image.new("RGBA", (S, S), (0, 0, 0, 0))
disc.paste(bg, (0, 0), mask)
canvas = Image.alpha_composite(canvas, disc)

# ---------------- glossy highlight (top half) ----------------
if SHAPE == "round":
    box = (C - R * 0.84, C - R * 0.97, C + R * 0.84, C + R * 0.06)
else:
    box = (C - R * 0.86, C - R * 0.97, C + R * 0.86, C - R * 0.10)
gm = Image.new("L", (S, S), 0)
ImageDraw.Draw(gm).ellipse(box, fill=255)
gm = gm.filter(ImageFilter.GaussianBlur(S * 0.002))
ramp = np.clip((box[3] - yy) / (box[3] - box[1]), 0, 1) ** 1.3          # 1 at top, 0 at bottom of the ellipse
gloss_a = (np.array(gm, np.float32) / 255.0) * ramp * 0.46
gloss_a = gloss_a * (np.array(mask, np.float32) / 255.0)
gloss = Image.new("RGBA", (S, S), (255, 255, 255, 0))
gloss.putalpha(Image.fromarray((gloss_a * 255).astype(np.uint8), "L"))
canvas = Image.alpha_composite(canvas, gloss)

# ---------------- rim ----------------
inner = mask.filter(ImageFilter.MinFilter(1))
ring_in = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(19)))        # ~9px band inside the edge
rim_light = Image.new("RGBA", (S, S), (255, 255, 255, 0))
rim_light.putalpha(ring_in.point(lambda v: int(v * 0.22)))
canvas = Image.alpha_composite(canvas, rim_light)
edge = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(5)))
rim_dark = Image.new("RGBA", (S, S), (10, 0, 30, 0))
rim_dark.putalpha(edge.point(lambda v: int(v * 0.35)))
canvas = Image.alpha_composite(canvas, rim_dark)

# ---------------- poppy ----------------
k = 0.92 if SHAPE == "round" else 1.0
pshadow = petals(S * 0.145 * k, S * 0.185 * k, (10, 0, 30, 150), cy_off=S * 0.012)
pshadow = pshadow.filter(ImageFilter.GaussianBlur(S * 0.02))
pshadow.putalpha(ImageChops.multiply(pshadow.getchannel("A"), mask))
canvas = Image.alpha_composite(canvas, pshadow)

canvas = Image.alpha_composite(canvas, petals(S * 0.145 * k, S * 0.185 * k, (255, 244, 250, 255)))
canvas = Image.alpha_composite(canvas, petals(S * 0.125 * k, S * 0.135 * k, (255, 196, 228, 255), rot=36))
canvas = Image.alpha_composite(canvas, petals(S * 0.085 * k, S * 0.085 * k, (240, 120, 190, 255)))
d = ImageDraw.Draw(canvas)
r = S * 0.058 * k
d.ellipse((C - r, C - r, C + r, C + r), fill=(28, 10, 70, 255))
for i in range(12):
    a = math.radians(i * 30)
    rr, q = S * 0.088 * k, S * 0.0095 * k
    px, py = C + rr * math.cos(a), C + rr * math.sin(a)
    d.ellipse((px - q, py - q, px + q, py + q), fill=(28, 10, 70, 255))

icon = canvas.resize((OUT, OUT), Image.LANCZOS)

# ---------------- icns ----------------
types = {"icp4": 16, "icp5": 32, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024,
         "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512}
chunks = b""
for code, px in types.items():
    buf = io.BytesIO()
    icon.resize((px, px), Image.LANCZOS).save(buf, "PNG")
    data = buf.getvalue()
    chunks += code.encode() + struct.pack(">I", len(data) + 8) + data
with open(os.path.join(RES, "Opium.icns"), "wb") as f:
    f.write(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
icon.save(os.path.join(HERE, "icon_preview.png"))

# ---------------- menu bar glyph (template: black + alpha) ----------------
G, SS = 72, 8
W = G * SS
gc = W / 2
m = Image.new("L", (W, W), 0)
md = ImageDraw.Draw(m)

def gpetals(orbit, radius, fill, rot=0.0):
    for i in range(5):
        a = math.radians(-90 + rot + i * 72)
        px, py = gc + orbit * W * math.cos(a), gc + orbit * W * math.sin(a)
        rr = radius * W
        md.ellipse((px - rr, py - rr, px + rr, py + rr), fill=fill)

gpetals(0.165, 0.255, 255)                 # outer petals, solid
gpetals(0.105, 0.175, 0, rot=36)           # carve a gap, leaving petal rims showing
gpetals(0.070, 0.118, 255, rot=36)         # inner petals, solid
md.ellipse((gc - 0.055 * W, gc - 0.055 * W, gc + 0.055 * W, gc + 0.055 * W), fill=0)   # centre hole
alpha = m.resize((G, G), Image.LANCZOS)
glyph = Image.new("RGBA", (G, G), (0, 0, 0, 0))
glyph.putalpha(alpha)
glyph.save(os.path.join(RES, "MenuIcon.png"))

# preview of the glyph at real size on a light and a dark bar
prev = Image.new("RGB", (400, 120), (236, 236, 236))
dk = Image.new("RGB", (200, 120), (40, 40, 44))
prev.paste(dk, (200, 0))
for x0, col in ((20, (0, 0, 0)), (220, (255, 255, 255))):
    for scale, y0, px in ((1, 20, 18), (4, 40, 72)):
        g = Image.new("RGBA", (px, px), col + (0,))
        g.putalpha(alpha.resize((px, px), Image.LANCZOS))
        prev.paste(g, (x0, y0 if scale == 1 else 36), g)
prev = prev.resize((800, 240), Image.NEAREST)
prev.save(os.path.join(HERE, "menuicon_preview.png"))
print("wrote Opium.icns and MenuIcon.png (%s)" % SHAPE)
