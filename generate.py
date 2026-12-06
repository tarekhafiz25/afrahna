#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
مولّد الدعوات — يقرأ كل ملفات الطلبات في orders/*.json ويولّد:
  <slug>/index.html   صفحة الدعوة الجاهزة (في جذر المستودع)
  <slug>/qr.html      صفحة QR قابلة للطباعة
  <slug>/order.json   نسخة من الطلب للأرشيف
  <slug>-bride/       لو الطلب فيه رقم واتساب ثانٍ (whatsapp2): دعوة مستقلة للعروسة
                      بنفس الشكل (index.html + qr.html + order.json) وبرقمها هي بس —
                      خصوصية كاملة: رقم أي طرف لا يظهر في دعوة الطرف التاني
  list.html           قائمة بكل الدعوات في جذر المستودع (index.html في الجذر هي صفحة البيع الرئيسية — لا تُمسّ)
تشغيل: python3 generate.py   (مكتبة قياسية فقط)
"""
import json
import re
import sys
from datetime import datetime, date
from pathlib import Path

# ================= إعدادات =================
PUBLIC_BASE = "https://tarekhafiz25.github.io/afrahna"   # الرابط العام للاستضافة (GitHub Pages) — يمكن تغييره لاحقًا إلى دومين مخصص
DEFAULT_PLATFORM_URL = "https://wa.me/201000783581"   # رابط «أفراحنا» أسفل كل دعوة
EGYPT_TZ = "+02:00"

ROOT = Path(__file__).resolve().parent
TEMPLATE = ROOT / "template" / "invitation.html"
ORDERS_DIR = ROOT / "orders"
ASSETS_AUDIO = ROOT / "assets" / "audio"

# ================= الآيات =================
VERSES = {
    "rum21": {
        "text": "وَمِنْ آيَاتِهِ أَنْ خَلَقَ لَكُم مِّنْ أَنفُسِكُمْ أَزْوَاجًا لِّتَسْكُنُوا إِلَيْهَا وَجَعَلَ بَيْنَكُم مَّوَدَّةً وَرَحْمَةً ۚ إِنَّ فِي ذَٰلِكَ لَآيَاتٍ لِّقَوْمٍ يَتَفَكَّرُونَ",
        "ref_ar": "سورة الروم — الآية ٢١", "ref_en": "Surah Ar-Rum — Verse 21",
        "basmala": "basmala-alafasy", "audio": "rum-21-alafasy",
    },
    "rum21-minshawi": {
        "text": "وَمِنْ آيَاتِهِ أَنْ خَلَقَ لَكُم مِّنْ أَنفُسِكُمْ أَزْوَاجًا لِّتَسْكُنُوا إِلَيْهَا وَجَعَلَ بَيْنَكُم مَّوَدَّةً وَرَحْمَةً ۚ إِنَّ فِي ذَٰلِكَ لَآيَاتٍ لِّقَوْمٍ يَتَفَكَّرُونَ",
        "ref_ar": "سورة الروم — الآية ٢١", "ref_en": "Surah Ar-Rum — Verse 21",
        "basmala": "basmala-minshawi", "audio": "rum-21-minshawi",
    },
    "taha114": {
        "text": "وَقُل رَّبِّ زِدْنِي عِلْمًا",
        "ref_ar": "سورة طه — الآية ١١٤", "ref_en": "Surah Ta-Ha — Verse 114",
        "basmala": "basmala-alafasy", "audio": "taha-114-alafasy",
    },
    "mujadila11": {
        "text": "يَرْفَعِ اللَّهُ الَّذِينَ آمَنُوا مِنكُمْ وَالَّذِينَ أُوتُوا الْعِلْمَ دَرَجَاتٍ ۗ وَاللَّهُ بِمَا تَعْمَلُونَ خَبِيرٌ",
        "ref_ar": "سورة المجادلة — الآية ١١", "ref_en": "Surah Al-Mujadila — Verse 11",
        "basmala": "basmala-alafasy", "audio": "mujadila-11-alafasy",
    },
    "isra9": {
        "text": "إِنَّ هَٰذَا الْقُرْآنَ يَهْدِي لِلَّتِي هِيَ أَقْوَمُ وَيُبَشِّرُ الْمُؤْمِنِينَ الَّذِينَ يَعْمَلُونَ الصَّالِحَاتِ أَنَّ لَهُمْ أَجْرًا كَبِيرًا",
        "ref_ar": "سورة الإسراء — الآية ٩", "ref_en": "Surah Al-Isra — Verse 9",
        "basmala": "basmala-alafasy", "audio": "isra-9-alafasy",
    },
    "muzammil4": {
        "text": "وَرَتِّلِ الْقُرْآنَ تَرْتِيلًا",
        "ref_ar": "سورة المزمل — الآية ٤", "ref_en": "Surah Al-Muzzammil — Verse 4",
        "basmala": "basmala-alafasy", "audio": "muzammil-4-alafasy",
    },
    "kahf46": {
        "text": "الْمَالُ وَالْبَنُونَ زِينَةُ الْحَيَاةِ الدُّنْيَا ۖ وَالْبَاقِيَاتُ الصَّالِحَاتُ خَيْرٌ عِندَ رَبِّكَ ثَوَابًا وَخَيْرٌ أَمَلًا",
        "ref_ar": "سورة الكهف — الآية ٤٦", "ref_en": "Surah Al-Kahf — Verse 46",
        "basmala": "basmala-alafasy", "audio": "kahf-46-alafasy",
    },
}
DEFAULT_VERSE = {"wedding": "rum21", "engagement": "rum21", "graduation": "taha114",
                 "ijazah": "isra9", "sebo3": "kahf46", "birthday": "kahf46"}

# ================= الأناشيد (أسماء ملفات بدون .mp3) =================
NASHEEDS = {
    "baraka": "baraka-chorus",          # «بارك الله لكما» من الكورس لآخر النشيد
    "baraka-full": "baraka-full",       # «بارك الله لكما» كامل
    "omar": "omar-esa-wedding",         # نشيد زفاف عمر عيسى
    "truelove": "maher-zain-true-love", # ماهر زين — True Love
    "layla": "fi-layla",                # في ليلة من الليالي
    "none": None,
}

WEEKDAYS_AR = ["الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت", "الأحد"]
MONTHS_AR = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو",
             "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]
WEEKDAYS_EN = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
MONTHS_EN = ["January", "February", "March", "April", "May", "June",
             "July", "August", "September", "October", "November", "December"]
AR_DIGITS = str.maketrans("0123456789", "٠١٢٣٤٥٦٧٨٩")


def ar_num(s):
    return str(s).translate(AR_DIGITS)


def fmt_time_12h(hhmm):
    """'19:30' -> '7:30 PM'"""
    h, m = (int(x) for x in hhmm.split(":"))
    suffix = "AM" if h < 12 else "PM"
    return f"{h % 12 or 12}:{m:02d} {suffix}"


def date_texts(iso_date):
    # التاريخ يُعرض بالإنجليزية دائمًا (أرقام لاتينية) — طلب صاحب المنصة لأن العرض العربي كان يظهر بشكل خاطئ
    d = date.fromisoformat(iso_date)
    wd = d.weekday()  # Monday=0
    en = f"{WEEKDAYS_EN[wd]}, {MONTHS_EN[d.month - 1]} {d.day}, {d.year}"
    return en, en


def cap_en(name):
    """تنسيق الاسم الإنجليزي للعرض: أول حرف من كل كلمة كبير (Mohamed / Asmaa) مهما كانت طريقة كتابته في الطلب."""
    return str(name).title()


def public_url(slug):
    return f"{PUBLIC_BASE}/{slug}/"


def build_playlist(order, verse):
    """قائمة تشغيل نسبية من صفحة الدعوة: ../assets/audio/..."""
    names = []
    audio = order.get("audio") or {}
    basmala = audio.get("basmala", verse["basmala"])
    verse_audio = audio.get("verse", verse["audio"])
    nasheed_id = order.get("nasheed", "baraka")
    nasheed = audio.get("nasheed_file") or NASHEEDS.get(nasheed_id, NASHEEDS["baraka"])
    for n in (basmala, verse_audio, nasheed):
        if n:
            names.append(n if n.endswith(".mp3") else n + ".mp3")
    missing = [n for n in names if not (ASSETS_AUDIO / n).exists()]
    if missing:
        print(f"  ⚠ ملفات صوت غير موجودة في assets/audio: {missing}")
    return json.dumps([f"../assets/audio/{n}" for n in names], ensure_ascii=False)


def monogram_for(order):
    if order.get("initials"):
        return order["initials"]
    occ = order.get("occasion", "wedding")
    if occ in ("wedding", "engagement"):
        g = (order.get("groom_name_en") or order.get("groom_name") or "?").strip()[:1].upper()
        b = (order.get("bride_name_en") or order.get("bride_name") or "?").strip()[:1].upper()
        return f"{g} & {b}"
    return order.get("honoree_name") or order.get("honoree_name_en") or ""


def names_lines(order):
    occ = order.get("occasion", "wedding")
    if occ in ("wedding", "engagement"):
        ar = f"{order.get('groom_name','')} و {order.get('bride_name','')}"
        en = f"{cap_en(order.get('groom_name_en',''))} & {cap_en(order.get('bride_name_en',''))}"
    else:
        ar = order.get("honoree_name", "")
        en = cap_en(order.get("honoree_name_en", "")) or ar
    return ar, en


QR_TEMPLATE = """<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>QR — %%NAMES%%</title>
<link href="https://fonts.googleapis.com/css2?family=Amiri:wght@700&family=Cairo:wght@600;800&display=swap" rel="stylesheet">
<style>
  body { font-family:'Cairo',sans-serif; background:#fdfaf2; color:#3d2c10; text-align:center; padding:34px 16px; }
  .card { max-width:520px; margin:0 auto; background:#fff; border:2px solid #d4af37; border-radius:20px; padding:30px 22px 26px; }
  h1 { font-family:'Amiri',serif; font-size:30px; color:#8a6d1f; margin:0 0 4px; }
  .date { color:#8a764f; margin-bottom:18px; }
  #qr svg { width:min(76vw,380px); height:auto; }
  .url { direction:ltr; font-size:13.5px; color:#6b5a33; word-break:break-all; margin-top:16px; }
  .hint { margin-top:8px; font-size:15px; }
  button { font-family:inherit; margin-top:20px; background:linear-gradient(160deg,#e9cd6d,#b8912f); border:none; color:#241a02; font-weight:800; font-size:16px; padding:12px 34px; border-radius:999px; cursor:pointer; }
  @media print { button { display:none; } body { background:#fff; } }
</style>
</head>
<body>
  <div class="card">
    <h1>%%NAMES%%</h1>
    <div class="date">%%DATE_TEXT%%</div>
    <div id="qr"></div>
    <div class="hint">امسح الكود بكاميرا الموبايل لفتح الدعوة</div>
    <div class="url">%%URL%%</div>
    <button onclick="window.print()">طباعة</button>
  </div>
  <script src="../assets/qrcode.js"></script>
  <script>
    var qr = qrcode(0, 'M');
    qr.addData('%%URL%%');
    qr.make();
    document.getElementById('qr').innerHTML = qr.createSvgTag(6, 14);
  </script>
</body>
</html>
"""


def render_invitation(order, template_html, slug, recipient, archive_order):
    """يبني دعوة واحدة برقم مستلم واحد فقط: index.html + qr.html + order.json تحت <slug>/.
    رقم المستلم الثاني لا يصل إلى هذه الدعوة أبدًا (لا في الصفحة ولا في نسخة الطلب المؤرشفة)."""
    occ = order.get("occasion", "wedding")
    verse = VERSES[order.get("verse") or DEFAULT_VERSE.get(occ, "rum21")]
    names_ar, names_en = names_lines(order)
    date_ar, date_en = date_texts(order["date"])
    time_from, time_to = order.get("time_from", "19:30"), order.get("time_to", "23:00")

    values = {
        "OCCASION": occ,
        "SLUG": slug,
        "GROOM_NAME": order.get("groom_name", ""),
        "BRIDE_NAME": order.get("bride_name", ""),
        "HONOREE_NAME": order.get("honoree_name", ""),
        "NAMES_LINE_AR": names_ar,
        "NAMES_LINE_EN": names_en,
        "DATE_ISO": f"{order['date']}T{time_from}:00{EGYPT_TZ}",
        "DATE_TEXT_AR": date_ar,
        "DATE_TEXT_EN": date_en,
        "TIME_FROM": fmt_time_12h(time_from),
        "TIME_TO": fmt_time_12h(time_to),
        "TIME_FROM_24": time_from,
        "TIME_TO_24": time_to,
        "CAKE_TIME": fmt_time_12h(order.get("cake_time", "21:00")),
        "DINNER_TIME": fmt_time_12h(order.get("dinner_time", "22:00")),
        "HALL_NAME": order.get("hall_name", ""),
        "HALL_ADDRESS": order.get("hall_address", ""),
        "MAPS_URL": order.get("maps_url", ""),
        # كل دعوة فيها رقم مستلم واحد فقط (نموذج الخصوصية): الرقم الثاني لا يُمرَّر أبدًا،
        # فلا يظهر زرار التبديل بين العريس والعروسة داخل أي دعوة.
        # وفي وضع التجربة (demo) لا تُستخدم أي أرقام مخزّنة — الزائر يكتب رقمه بنفسه داخل الدعوة.
        "WHATSAPP_NUMBER": "" if order.get("demo") else recipient,
        "WHATSAPP_NUMBER_2": "",
        "DEMO": "1" if order.get("demo") else "0",
        "COLOR": order.get("color", "emerald"),
        "MONOGRAM": monogram_for(order),
        "VERSE_TEXT": order.get("verse_text") or verse["text"],
        "VERSE_REF_AR": verse["ref_ar"],
        "VERSE_REF_EN": verse["ref_en"],
        "AUDIO_PLAYLIST": build_playlist(order, verse),
        "HALL_PHOTO": "1" if order.get("hall_photo") else "0",
        # توقيع المنصة أسفل الدعوة موحّد في كل الأوضاع (عادي وتجريبي): رابط موقع المنصة العام
        "PLATFORM_URL": PUBLIC_BASE,
    }
    html = template_html
    for k, v in values.items():
        html = html.replace(f"%%{k}%%", str(v))
    leftovers = sorted(set(re.findall(r"%%[A-Z_0-9]+%%", html)))

    out = ROOT / slug
    out.mkdir(parents=True, exist_ok=True)
    (out / "index.html").write_text(html, encoding="utf-8")
    (out / "order.json").write_text(json.dumps(archive_order, ensure_ascii=False, indent=2), encoding="utf-8")
    qr = (QR_TEMPLATE
          .replace("%%NAMES%%", names_ar)
          .replace("%%DATE_TEXT%%", date_ar)
          .replace("%%URL%%", public_url(slug)))
    (out / "qr.html").write_text(qr, encoding="utf-8")
    return slug, names_ar, date_ar, leftovers


def generate_order(order, template_html):
    """يولّد دعوة الطلب — ودعوة ثانية مستقلة للعروسة لو فيه رقم واتساب ثانٍ (whatsapp2).

    نموذج الخصوصية: نسخة العريس <slug>/ فيها رقمه بس، ونسخة العروسة <slug>-bride/
    فيها رقمها بس — بلينك وQR خاصين بيها — ورقم أي طرف لا يظهر في نسخة الطرف التاني أبدًا.
    الطلبات برقم واحد (أو التجريبية demo) تتولّد دعوة واحدة زي ما هي بالظبط.
    يرجّع قائمة نتائج: (slug, names, date, leftovers, label) — label فاضي للأساسية
    و«نسخة العروسة» لنسخة العروسة عشان تتعرض في list.html."""
    slug = order["slug"]
    demo = bool(order.get("demo"))
    wa1 = "" if demo else str(order.get("whatsapp", "") or "").strip()
    wa2 = "" if demo else str(order.get("whatsapp2", "") or "").strip()

    # نسخة الطلب المؤرشفة جوه مجلد العريس: من غير رقم العروسة
    groom_archive = dict(order)
    if wa2:
        groom_archive["whatsapp2"] = ""
    results = [(*render_invitation(order, template_html, slug, wa1, groom_archive), "")]

    if wa2:
        bride_slug = f"{slug}-bride"
        # نسخة الطلب المؤرشفة جوه مجلد العروسة: رقمها هي في خانة المستلم، ومن غير رقم العريس
        bride_archive = dict(order)
        bride_archive["slug"] = bride_slug
        bride_archive["whatsapp"] = wa2
        bride_archive["whatsapp2"] = ""
        results.append((*render_invitation(order, template_html, bride_slug, wa2, bride_archive), "نسخة العروسة"))
    return results


def write_list(generated):
    rows = "\n".join(
        f'<li><a href="{slug}/">{names}</a> — {d} · <a href="{slug}/qr.html">QR</a>{f" · ({label})" if label else ""}</li>'
        for slug, names, d, label in generated)
    html = f"""<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>أفراحنا — كل الدعوات</title>
<link href="https://fonts.googleapis.com/css2?family=Cairo:wght@600;800&display=swap" rel="stylesheet">
<style>body{{font-family:'Cairo',sans-serif;background:#faf5ea;color:#46351f;padding:30px 18px;max-width:640px;margin:0 auto}}a{{color:#b08a2e;font-weight:700}}li{{margin:10px 0;line-height:1.9}}</style>
</head>
<body>
<h1>كل الدعوات</h1>
<ul>
{rows}
</ul>
</body>
</html>
"""
    (ROOT / "list.html").write_text(html, encoding="utf-8")


def main():
    template_html = TEMPLATE.read_text(encoding="utf-8")
    order_files = sorted(ORDERS_DIR.glob("*.json"))
    if not order_files:
        print("لا توجد طلبات في orders/")
        return 0
    generated, problems = [], []
    for f in order_files:
        order = json.loads(f.read_text(encoding="utf-8"))
        for slug, names, d, leftovers, label in generate_order(order, template_html):
            generated.append((slug, names, d, label))
            tag = f" ({label})" if label else ""
            print(f"✓ {slug}: {names} — {d}{tag} → {slug}/index.html + qr.html")
            if leftovers:
                problems.append((slug, leftovers))
                print(f"  ⚠ عناصر لم تُستبدل في {slug}: {leftovers}")
    write_list(generated)
    print(f"\nتم توليد {len(generated)} دعوة + list.html في الجذر.")
    for slug, names, d, label in generated:
        print(f"  {public_url(slug)}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
