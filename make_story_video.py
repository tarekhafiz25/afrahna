#!/usr/bin/env python3
"""Afrahna story teaser generator (local only).

Produces a 1080x1920 vertical MP4 (H.264 + AAC) from an envelope image,
gold Arabic/Latin text overlay, gentle Ken Burns zoom, fades, and a
vocals-only audio snippet (NO music — pass only recitation or tracks with a documented commercial licence; unverified nasheeds are disabled).

Arabic shaping: rendered to a transparent PNG with Pillow + libraqm
(direction='rtl'), so no arabic_reshaper/python-bidi needed. Requires
Pillow built with raqm support and an Arabic font (Noto Naskh/Kufi).

Example:
  python3 make_story_video.py \
    --names-ar "محمود ودينا" --names-en "Mahmoud & Dina" \
    --date-text "الجمعة 15 يناير 2027" \
    --envelope assets/envelope-ivory.webp \
    --audio assets/audio/rum-21-alafasy.mp3 \
    --output ~/workspace/your_files/afrahna-story-demo.mp4
"""
import argparse
import os
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFont, features

W, H = 1080, 1920
GOLD = (232, 200, 119, 255)        # #E8C877
CREAM = (255, 248, 231, 255)
FONT_CANDIDATES = {
    "names": ["/usr/share/fonts/truetype/noto/NotoNaskhArabic-Bold.ttf",
              "/usr/share/fonts/truetype/noto/NotoSansArabic-Bold.ttf"],
    "kufi": ["/usr/share/fonts/truetype/noto/NotoKufiArabic-Bold.ttf",
             "/usr/share/fonts/truetype/noto/NotoSansArabic-Bold.ttf"],
    "latin": ["/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"],
    "latin_bold": ["/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"],
}


def font(kind, size):
    for path in FONT_CANDIDATES[kind]:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    raise SystemExit(f"No font found for {kind}: {FONT_CANDIDATES[kind]}")


def has_arabic(text):
    return any("\u0600" <= ch <= "\u06ff" for ch in text)


def draw_centered(draw, y, text, fnt, fill, stroke=0):
    kw = {}
    if has_arabic(text):
        kw = {"direction": "rtl", "language": "ar"}
    bbox = draw.textbbox((0, 0), text, font=fnt, stroke_width=stroke, **kw)
    x = (W - (bbox[2] - bbox[0])) / 2 - bbox[0]
    draw.text((x, y), text, font=fnt, fill=fill,
              stroke_width=stroke, stroke_fill=(60, 40, 5, 200), **kw)
    return bbox[3] - bbox[1]


def fit_font(draw, text, kind, start_size, max_width):
    size = start_size
    kw = {"direction": "rtl", "language": "ar"} if has_arabic(text) else {}
    while size > 24:
        fnt = font(kind, size)
        bbox = draw.textbbox((0, 0), text, font=fnt, **kw)
        if bbox[2] - bbox[0] <= max_width:
            return fnt
        size -= 6
    return font(kind, size)


def render_overlay(args, path):
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    # Bottom veil: transparent -> deep warm brown, for gold-text contrast
    veil = Image.new("RGBA", (1, H), (0, 0, 0, 0))
    for y in range(H):
        t = max(0.0, (y - H * 0.42) / (H * 0.58))
        veil.putpixel((0, y), (38, 24, 8, int(205 * t ** 1.4)))
    img.alpha_composite(veil.resize((W, H)))
    d = ImageDraw.Draw(img)

    y = 1010
    draw_centered(d, y, "بسم الله الرحمن الرحيم", font("names", 52), GOLD)
    y += 130
    draw_centered(d, y, args.names_ar,
                  fit_font(d, args.names_ar, "names", 128, W - 120),
                  CREAM, stroke=1)
    y += 215
    if args.names_en:
        draw_centered(d, y, args.names_en, font("latin", 46), GOLD)
        y += 95
    # gold divider with center diamond
    d.line([(W / 2 - 220, y), (W / 2 - 28, y)], fill=GOLD, width=3)
    d.line([(W / 2 + 28, y), (W / 2 + 220, y)], fill=GOLD, width=3)
    d.polygon([(W / 2, y - 13), (W / 2 + 13, y), (W / 2, y + 13),
               (W / 2 - 13, y)], fill=GOLD)
    y += 45
    draw_centered(d, y, args.date_text,
                  fit_font(d, args.date_text, "kufi", 62, W - 140), CREAM)
    y += 150
    # CTA pill
    cta_font = font("kufi", 58)
    bbox = d.textbbox((0, 0), args.cta, font=cta_font,
                      direction="rtl", language="ar")
    tw = bbox[2] - bbox[0]
    pw, ph = tw + 130, 118
    x0 = (W - pw) / 2
    d.rounded_rectangle([x0, y, x0 + pw, y + ph], radius=59,
                        fill=(176, 132, 42, 235), outline=GOLD, width=3)
    draw_centered(d, y + (ph - (bbox[3] - bbox[1])) / 2 - bbox[1] + 4,
                  args.cta, cta_font, (255, 252, 240, 255))
    y += ph + 55
    if args.link:
        draw_centered(d, y, args.link, font("latin_bold", 42), GOLD)
    img.save(path)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--names-ar", required=True)
    p.add_argument("--names-en", default="")
    p.add_argument("--date-text", required=True)
    p.add_argument("--envelope", required=True)
    p.add_argument("--audio", required=True, help="vocals-only track only")
    p.add_argument("--output", required=True)
    p.add_argument("--duration", type=float, default=12.0)
    p.add_argument("--audio-start", type=float, default=0.0)
    p.add_argument("--cta", default="افتح الدعوة")
    p.add_argument("--link", default="tarekhafiz25.github.io/afrahna")
    p.add_argument("--fps", type=int, default=30)
    args = p.parse_args()

    if not features.check("raqm"):
        sys.exit("Pillow lacks libraqm; Arabic shaping would break. Aborting.")
    for f in (args.envelope, args.audio):
        if not os.path.exists(f):
            sys.exit(f"Missing input: {f}")

    dur, fps = args.duration, args.fps
    frames = int(dur * fps)
    with tempfile.TemporaryDirectory() as tmp:
        overlay = os.path.join(tmp, "overlay.png")
        render_overlay(args, overlay)
        # Supersample x2 before zoompan to keep the slow zoom smooth.
        vf = (
            f"[0:v]scale={W*2}:{H*2}:force_original_aspect_ratio=increase,"
            f"crop={W*2}:{H*2},"
            f"zoompan=z='1+0.08*on/{frames}':x='iw/2-(iw/zoom/2)':"
            f"y='ih/2-(ih/zoom/2)':d={frames}:s={W}x{H}:fps={fps}[bg];"
            f"[1:v]format=rgba,fade=t=in:st=0.6:d=1.2:alpha=1,"
            f"fade=t=out:st={dur-1.4:.2f}:d=1.0:alpha=1[ov];"
            f"[bg][ov]overlay=0:0,"
            f"fade=t=in:st=0:d=0.8,fade=t=out:st={dur-0.8:.2f}:d=0.8,"
            f"format=yuv420p[v]"
        )
        af = (f"atrim=start={args.audio_start}:duration={dur},"
              f"asetpts=PTS-STARTPTS,afade=t=in:st=0:d=0.8,"
              f"afade=t=out:st={dur-1.6:.2f}:d=1.6")
        cmd = ["ffmpeg", "-y",
               "-loop", "1", "-i", args.envelope,
               "-loop", "1", "-i", overlay,
               "-i", args.audio,
               "-filter_complex", vf, "-map", "[v]", "-map", "2:a",
               "-af", af, "-t", str(dur),
               "-c:v", "libx264", "-preset", "medium", "-crf", "20",
               "-r", str(fps), "-c:a", "aac", "-b:a", "128k",
               "-movflags", "+faststart", args.output]
        print("+", " ".join(cmd))
        subprocess.run(cmd, check=True)
    print("Wrote", args.output)


if __name__ == "__main__":
    main()
