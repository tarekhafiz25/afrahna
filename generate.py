#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
مولّد الدعوات — يقرأ كل ملفات الطلبات في orders/*.json ويولّد:
  <slug>/index.html   صفحة الدعوة الجاهزة (في جذر المستودع)
  <slug>/qr.html      صفحة QR قابلة للطباعة
  <slug>/share.png    بطاقة مشاركة PNG (og:image) + share.svg بنفس التصميم — بطاقة مشاركة (أسماء + تاريخ + عد تنازلي يوم التوليد) — og:image للدعوة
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
from datetime import datetime, date, timedelta
from pathlib import Path

# ================= إعدادات =================
PUBLIC_BASE = "https://tarekhafiz25.github.io/afrahna"   # الرابط العام للاستضافة (GitHub Pages) — يمكن تغييره لاحقًا إلى دومين مخصص
DEFAULT_PLATFORM_URL = "https://tarekhafiz25.github.io/afrahna/"   # رابط «أفراحنا» أسفل كل دعوة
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
    "rum21-husary": {
        "text": "وَمِنْ آيَاتِهِ أَنْ خَلَقَ لَكُم مِّنْ أَنفُسِكُمْ أَزْوَاجًا لِّتَسْكُنُوا إِلَيْهَا وَجَعَلَ بَيْنَكُم مَّوَدَّةً وَرَحْمَةً ۚ إِنَّ فِي ذَٰلِكَ لَآيَاتٍ لِّقَوْمٍ يَتَفَكَّرُونَ",
        "ref_ar": "سورة الروم — الآية ٢١", "ref_en": "Surah Ar-Rum — Verse 21",
        "basmala": "basmala-husary", "audio": "rum-21-husary",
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
# حقوق الاستخدام التجاري للأناشيد غير موثّقة (خصوصًا ماهر زين/عمر عيسى):
# موقوفة من الاختيار والمعاينة والتوليد، والملفات محفوظة في assets/audio من غير حذف.
# لا تُفعَّل تاني غير بترخيص تجاري موثّق لكل نشيد (تسجيل + أداء/تأليف).
NASHEEDS_ENABLED = False
NASHEEDS = {
    "baraka": "baraka-chorus",          # «بارك الله لكما» من الكورس لآخر النشيد
    "baraka-full": "baraka-full",       # «بارك الله لكما» كامل
    "omar": "omar-esa-wedding",         # نشيد زفاف عمر عيسى
    "truelove": "maher-zain-true-love", # ماهر زين — True Love
    "rest": "wedding-nasheed-2",        # ماهر زين — For the Rest of My Life
    "layla": "fi-layla",                # في ليلة من الليالي
    "talaa": "talaa-vocals",            # طلع البدر علينا — عمر عيسى (للسبوع والميلاد)
    "none": None,
}

# ================= الألوان =================
# المفتاح هو اسم الثيم في القالب (body.c-<key>) واسم صورة الظرف assets/envelope-<key>.webp
COLORS = {
    "emerald": "الأخضر الزمردي",
    "ivory": "الذهبي العاجي",
    "rose": "الوردي الرومانسي",
    "navy": "الكحلي الملكي",
    "burgundy": "العنابي الفاخر",
    "violet": "البنفسجي الملكي",
    "turquoise": "التركوازي",
    "peach": "الخوخي",
    "lavender": "اللافندر",
    "charcoal": "الفحمي الليلي",
}
DEFAULT_COLOR = "emerald"

# ================= الزخارف (ستايلات) =================
# royal = الشكل الحالي الافتراضي، وتُمرَّر للقالب في data-style على <body>
STYLES = {"royal", "floral", "geometric", "minimal"}
DEFAULT_STYLE = "royal"

# ================= رموز المناسبات =================
# شعار ذهبي (SVG خطّي، لونه currentColor) لكل مناسبة: بيتحط في ميدالية ختم الظرف
# وفوق الأسماء جوه الدعوة وعلى صفحة الـ QR — بيُختار تلقائيًا من نوع المناسبة.
def _symbol_svg(inner):
    return ('<svg class="occ-symbol" viewBox="0 0 100 100" fill="none" stroke="currentColor" '
            'stroke-width="4.5" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'
            + inner + '</svg>')


SYMBOLS = {
    # زفاف: خاتمين متشابكين + لمعة
    "rings": '<circle cx="38" cy="56" r="21"/><circle cx="62" cy="56" r="21"/>'
             '<path d="M50 10 L53.5 18.5 L50 27 L46.5 18.5 Z" fill="currentColor" stroke="none"/>',
    # خطوبة: خاتم واحد وقلب صغير
    "ring-heart": '<circle cx="50" cy="59" r="22"/>'
                  '<path d="M50 37 C41 30 31 25 31 18.5 C31 13.5 35 10.5 39.5 10.5 C44 10.5 48 13 50 17 '
                  'C52 13 56 10.5 60.5 10.5 C65 10.5 69 13.5 69 18.5 C69 25 59 30 50 37 Z" fill="currentColor" stroke="none"/>',
    # تخرج: قبعة تخرج بشراشيب
    "cap": '<path d="M50 25 L91 42 L50 59 L9 42 Z" fill="currentColor" stroke="none"/>'
           '<path d="M33 51.5 L50 59 L67 51.5 V65 C67 72.5 33 72.5 33 65 Z" fill="currentColor" stroke="none" opacity=".78"/>'
           '<path d="M91 42 V62"/><circle cx="91" cy="67" r="4.2" fill="currentColor" stroke="none"/>'
           '<circle cx="50" cy="42" r="3.4" fill="currentColor" stroke="none"/>',
    # إجازة قرآن: مصحف مفتوح على كرسي (رحال) بأشعة نور
    "mushaf": '<path d="M50 5 V14 M30.5 9.5 L35.5 16.5 M69.5 9.5 L64.5 16.5"/>'
              '<path d="M50 57 C41 48 27 45 17 49 V27 C27 23 41 26 50 35 C59 26 73 23 83 27 V49 C73 45 59 48 50 57 Z"/>'
              '<path d="M50 35 V57"/>'
              '<path d="M24 33 C31 31 38 32.5 44 36 M24 41 C31 39 38 40.5 44 44 M56 36 C62 32.5 69 31 76 33 M56 44 C62 40.5 69 39 76 41" stroke-width="2.8"/>'
              '<path d="M35 79 L65 61 M65 79 L35 61"/>',
    # سبوع: هلال (دائرتان بقاعدة evenodd — قصّ مضمون في كل المتصفحات) وخشخيشة ونجمة
    "crescent": '<path d="M47 14 A36 36 0 1 0 47 86 A36 36 0 1 0 47 14 Z M61 21 A29 29 0 1 0 61 79 A29 29 0 1 0 61 21 Z" fill="currentColor" stroke="none" fill-rule="evenodd"/>'
                '<path d="M64 29 L66.3 35.7 L73 38 L66.3 40.3 L64 47 L61.7 40.3 L55 38 L61.7 35.7 Z" fill="currentColor" stroke="none"/>'
                '<circle cx="66" cy="63" r="8"/><circle cx="66" cy="63" r="2.4" fill="currentColor" stroke="none"/>'
                '<path d="M72 69 L78 77" stroke-width="5.5"/>',
    # عيد ميلاد: بالونات وتورتة صغيرة
    "balloons": '<ellipse cx="35" cy="30" rx="14" ry="17"/>'
                '<path d="M35 47 L31.8 53.5 H38.2 Z" fill="currentColor" stroke="none"/>'
                '<path d="M35 53.5 C34 57 35 59 36.5 61"/>'
                '<ellipse cx="64" cy="26" rx="12" ry="15"/>'
                '<path d="M64 41 L61 47 H67 Z" fill="currentColor" stroke="none"/>'
                '<path d="M64 47 C63 50.5 62.5 52 61 54"/>'
                '<path d="M44 74 V66.5 M50 74 V64.5 M56 74 V66.5"/>'
                '<ellipse cx="44" cy="62.8" rx="2.4" ry="3.6" fill="currentColor" stroke="none"/>'
                '<ellipse cx="50" cy="60.8" rx="2.4" ry="3.6" fill="currentColor" stroke="none"/>'
                '<ellipse cx="56" cy="62.8" rx="2.4" ry="3.6" fill="currentColor" stroke="none"/>'
                '<path d="M34 88 V75 H66 V88"/><path d="M34 75 C40 79 45 75.5 50 78.5 C55 75.5 60 79 66 75"/>'
                '<path d="M25 88 H75"/>',
    # احتياطي لأي مناسبة غير معروفة: غصن غار (الشكل الأصلي)
    "laurel": '<path d="M50 90 C49 73 49 49 50 31"/>'
              '<path d="M50 29 C45.5 21 45.5 13 50 6 C54.5 13 54.5 21 50 29 Z" fill="currentColor" stroke="none"/>'
              '<path d="M47 61 C38 59 31.5 52 30.5 43 C39.5 45 46 51.5 47 61 Z" fill="currentColor" stroke="none"/>'
              '<path d="M53 61 C62 59 68.5 52 69.5 43 C60.5 45 54 51.5 53 61 Z" fill="currentColor" stroke="none"/>'
              '<path d="M47 76 C39 74.5 33 68.5 32 60 C40.5 61.5 46 67.5 47 76 Z" fill="currentColor" stroke="none"/>'
              '<path d="M53 76 C61 74.5 67 68.5 68 60 C59.5 61.5 54 67.5 53 76 Z" fill="currentColor" stroke="none"/>',
}
OCCASION_SYMBOLS = {"wedding": "rings", "engagement": "ring-heart", "graduation": "cap",
                    "ijazah": "mushaf", "sebo3": "crescent", "birthday": "balloons"}


def symbol_svg(occasion):
    """شعار المناسبة كـ SVG كامل — مناسبة غير معروفة ترجع لغصن الغار."""
    return _symbol_svg(SYMBOLS[OCCASION_SYMBOLS.get(occasion, "laurel")])


def _esc_text(s):
    """هروب XMLي بسيط لنص يُحقن جوه SVG."""
    return str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def initials_for(order):
    """حروف المونوغرام (حرف أول، حرف ثانٍ أو None) — نفس اشتقاق monogram_for:
    من حقل initials الجاهز لو موجود، وإلا حروف إنجليزية من الأسماء الإنجليزية."""
    raw = order.get("initials")
    if raw:
        letters = [c for c in str(raw) if c.isalpha()]
        if letters:
            return letters[0].upper(), (letters[1].upper() if len(letters) > 1 else None)
    occ = order.get("occasion", "wedding")
    if occ in ("wedding", "engagement"):
        g = (order.get("groom_name_en") or order.get("groom_name") or "").strip()[:1].upper()
        b = (order.get("bride_name_en") or order.get("bride_name") or "").strip()[:1].upper()
        return (g or None), (b or None)
    h = (order.get("honoree_name_en") or order.get("honoree_name") or "").strip()[:1].upper()
    return (h or None), None


# سمات نص الحروف داخل الشعار: خط يد انسيابي (Great Vibes) بتدرّج ذهبي وظل محفور
# ناعم، عشان الحروف تبان منسجمة مع ختم الظرف مش جامدة
_TEXT_ATTRS = ('font-family="\'Great Vibes\',\'Amiri\',cursive" '
               'fill="url(#afGold)" stroke="none" text-anchor="middle" dominant-baseline="central" '
               'style="filter:drop-shadow(0 1px 0 rgba(0,0,0,.35)) drop-shadow(0 -.5px 0 rgba(255,246,200,.55))"')

# تدرّج الذهب للحروف + زخرفة انسيابية رقيقة تحت الخاتمين (غصن/انحناءة بسيطة
# بنقطتين ومعيّن صغير) تنسجم مع الظرف من غير زحمة
_MEDALLION_DEFS = ('<defs><linearGradient id="afGold" x1="0" y1="0" x2="1" y2="1">'
                   '<stop offset="0" stop-color="#f9ecb8"/><stop offset=".45" stop-color="#d4af37"/>'
                   '<stop offset=".75" stop-color="#aa771c"/><stop offset="1" stop-color="#f6e27a"/>'
                   '</linearGradient></defs>')
_FLOURISH = ('<g fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" opacity=".55">'
             '<path d="M24 86 C36 94 64 94 76 86"/>'
             '<path d="M24 86 c-4.2.2-6.2-2.8-4.6-5.4 1.4-2.3 4.8-1.7 4.4.8"/>'
             '<path d="M76 86 c4.2.2 6.2-2.8 4.6-5.4-1.4-2.3-4.8-1.7-4.4.8"/></g>'
             '<path d="M50 89.5 L52.2 92.5 L50 95.5 L47.8 92.5 Z" fill="currentColor" stroke="none" opacity=".65"/>'
             '<circle cx="33" cy="90.8" r="1.1" fill="currentColor" stroke="none" opacity=".6"/>'
             '<circle cx="67" cy="90.8" r="1.1" fill="currentColor" stroke="none" opacity=".6"/>')


def _initial_text(x, y, size, label, rot="0"):
    transform = f' transform="rotate({rot} {x} {y})"' if rot != "0" else ""
    return f'<text x="{x}" y="{y}" font-size="{size}"{transform} {_TEXT_ATTRS}>{_esc_text(label)}</text>'


# مناسبات بيتحط الحرف فيها تحت الرمز: key -> (تحويل اختياري لمجموعة الرمز عشان يفضى مكان، y النص، حجم الخط)
_BENEATH = {
    "cap": ("", "90", "22"),
    "mushaf": (' transform="translate(0 -4)"', "92", "20"),
    "balloons": (' transform="translate(50 48) scale(0.84) translate(-50 -48)"', "94", "20"),
    "laurel": (' transform="translate(50 48) scale(0.82) translate(-50 -48)"', "94", "20"),
}


# خاتما الميدالية: متباعدان قليلًا عن خاتمي الرمز العادي عشان كل حرف يقعد جوه خاتمه
# من غير ما يلمس قوس الخاتم التاني (الرمز العادي للـ QR والسطر الصغير يفضل زي ما هو)
MEDALLION_RINGS = ('<circle cx="35" cy="57" r="20"/><circle cx="65" cy="57" r="20"/>'
                   '<path d="M50 10 L53.5 18.5 L50 27 L46.5 18.5 Z" fill="currentColor" stroke="none"/>')


def medallion_svg(order):
    """شعار المناسبة مدموجة فيه حروف المحتفى بهم بشكل انسيابي — لميدالية ختم الظرف وشعار البطل جوه الدعوة.
    الزفاف: حرف العريس في الخاتم الشمال وحرف العروسة في الخاتم اليمين. الخطوبة: الحرفان جوه الخاتم الواحد.
    السبوع: حرف المولود جوه فتحة الهلال. الباقي: الحرف (أو الحرفان) تحت الرمز. من غير حروف يرجع الرمز العادي."""
    occ = order.get("occasion", "wedding")
    key = OCCASION_SYMBOLS.get(occ, "laurel")
    first, second = initials_for(order)
    if not first:
        return symbol_svg(occ)
    inner = SYMBOLS[key]
    if key == "rings":
        inner = _MEDALLION_DEFS + MEDALLION_RINGS + _FLOURISH
        if second:
            inner += _initial_text("35", "59", "24", first, "-5") + _initial_text("65", "59", "24", second, "5")
        else:
            inner += _initial_text("35", "59", "24", first, "-5")
    elif key == "ring-heart":
        label = f"{first} & {second}" if second else first
        inner = _MEDALLION_DEFS + inner + _FLOURISH
        inner += _initial_text("50", "61", "19", label)
    elif key == "crescent":
        inner = _MEDALLION_DEFS + inner + _FLOURISH
        inner += _initial_text("45", "53", "26", first, "-4")
    else:
        transform, y, size = _BENEATH[key]
        if second and key == "cap":
            size = "18"
        label = f"{first} & {second}" if second else first
        if transform:
            inner = f"<g{transform}>" + inner + "</g>"
        inner = _MEDALLION_DEFS + inner
        inner += _initial_text("50", y, size, label)
    return _symbol_svg(inner)


def couple_photo_section(order):
    """قسم صورة العروسين/المحتفى به — يظهر بس لو الطلب فيه صورة (photo/couple_photo)
    ومش نسخة تجريبية. الصورة نفسها couple.jpg جنب الدعوة (بيرفعها الأدمن)."""
    photo = order.get("photo") or order.get("couple_photo")
    if not photo or order.get("demo"):
        return ""
    return ('<section id="photoSec">\n'
            '    <div class="couple-frame"><img src="couple.jpg" alt="" loading="lazy"></div>\n'
            '  </section>')


def _esc_html(s):
    return (str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            .replace('"', "&quot;"))


def story_section(order):
    """قسم حكاية العروسين (خط زمني) — يظهر بس لو الطلب فيه story: [{title_ar/title, text_ar/text,
    title_en, text_en, date}]؛ من غيرها القسم غائب تمامًا."""
    story = order.get("story")
    if not isinstance(story, list) or not story:
        return ""
    events = []
    for ev in story:
        if not isinstance(ev, dict):
            continue
        title_ar = ev.get("title_ar") or ev.get("title") or ""
        text_ar = ev.get("text_ar") or ev.get("text") or ""
        title_en = ev.get("title_en") or title_ar
        text_en = ev.get("text_en") or text_ar
        if not title_ar and not text_ar:
            continue
        date_html = ""
        if ev.get("date"):
            date_html = f'<div class="ev-date">{_esc_html(ev["date"])}</div>'
        photo = ev.get("photo") or ev.get("image") or ""
        photo_html = f'<img class="ev-photo" src="{_esc_html(photo)}" alt="" loading="lazy">' if photo else ""
        events.append(
            '      <div class="ev"><span class="dot"></span>' + date_html
            + f'<div class="ev-title" data-ar="{_esc_html(title_ar)}" data-en="{_esc_html(title_en)}">{_esc_html(title_ar)}</div>'
            + f'<p class="ev-text" data-ar="{_esc_html(text_ar)}" data-en="{_esc_html(text_en)}">{_esc_html(text_ar)}</p>' + photo_html + '</div>')
    if not events:
        return ""
    return ('<section id="storySec">\n'
            '    <h2 class="sec-title" data-ar="حكايتنا" data-en="Our Story">حكايتنا</h2>\n'
            '    <div class="story">\n' + "\n".join(events) + '\n    </div>\n  </section>')


def gallery_section(order):
    """معرض صور منزلق — يظهر بس لو الطلب فيه gallery: [\"gallery-1.jpg\", ...]
    أو [{src, caption_ar/caption, caption_en}]؛ من غيرها القسم غائب تمامًا."""
    gallery = order.get("gallery")
    if not isinstance(gallery, list) or not gallery:
        return ""
    slides = []
    for item in gallery:
        if isinstance(item, dict):
            src = item.get("src") or ""
            cap = item.get("caption_ar") or item.get("caption") or ""
        else:
            src, cap = str(item), ""
        if not src:
            continue
        slides.append(f'<div class="gal-slide" data-cap="{_esc_html(cap)}"><img src="{_esc_html(src)}" alt="" loading="lazy"></div>')
    if not slides:
        return ""
    return ('<section id="gallerySec">\n'
            '    <h2 class="sec-title" data-ar="صورنا" data-en="Our Photos">صورنا</h2>\n'
            '    <div class="gal"><button class="gal-nav gal-prev" id="galPrev" type="button" aria-label="Previous">‹</button>'
            '<div class="gal-track" id="galTrack">' + "".join(slides) + '</div>'
            '<button class="gal-nav gal-next" id="galNext" type="button" aria-label="Next">›</button>'
            '<div class="gal-cap" id="galCap"></div><div class="gal-dots" id="galDots"></div></div>\n  </section>')


def _quote_plus(s):
    """ترميز استعلام URL (مسافة = +) — نفس _quotePlus في admin.html بالظبط:
    الحروف والأرقام و -_.~ كما هي، والباقي %XX من بايتات UTF-8."""
    out = []
    for b in str(s).encode("utf-8"):
        c = chr(b)
        if c.isalnum() and b < 128 or c in "-_.~":
            out.append(c)
        elif c == " ":
            out.append("+")
        else:
            out.append("%%%02X" % b)
    return "".join(out)


def map_embed_section(order):
    """خريطة تفاعلية مضمّنة (Google Maps embed) من اسم القاعة + العنوان — iframe
    كسول التحميل، ونص احتياطي وراه يظهر لو جوجل محجوبة أو مفيش نت (الدعوة
    التجريبية/الأوفلاين ما تتكسرش، وأزرار الاتجاهات موجودة تحتها زي ما هي).
    من غير اسم ولا عنوان مفيش خريطة أصلًا (رابط maps_url المختصر ما ينفعش embed)."""
    query = " ".join(x for x in (str(order.get("hall_name") or "").strip(),
                                 str(order.get("hall_address") or "").strip()) if x)
    if not query:
        return ""
    src = "https://maps.google.com/maps?q=" + _quote_plus(query) + "&amp;output=embed&amp;hl=ar"
    return ('    <div class="map-embed">'
            '<span class="map-fallback" data-ar="الخريطة التفاعلية محتاجة اتصال بالإنترنت — استخدم زرار الاتجاهات تحت" '
            'data-en="The interactive map needs an internet connection — use the Directions button below">'
            'الخريطة التفاعلية محتاجة اتصال بالإنترنت — استخدم زرار الاتجاهات تحت</span>'
            f'<iframe src="{src}" title="خريطة مكان الحفل" loading="lazy" allowfullscreen '
            'referrerpolicy="no-referrer-when-downgrade"></iframe></div>')


# اسم المناسبة في نص العد التنازلي لبطاقة المشاركة
OCCASION_COUNTDOWN_LABELS = {"wedding": "الفرح", "engagement": "الخطوبة", "graduation": "التخرج",
                             "ijazah": "الإجازة", "sebo3": "السبوع", "birthday": "عيد الميلاد"}


def _countdown_text(occasion, days):
    """نص «باقي كام يوم» لبطاقة المشاركة — محسوب يوم التوليد (مش حيّ)."""
    label = OCCASION_COUNTDOWN_LABELS.get(occasion, "المناسبة")
    if days == 0:
        return f"اليوم يوم {label}"
    if days < 0:
        return "تمّت المناسبة بحمد الله"
    if days == 1:
        return f"باقي يوم واحد على {label}"
    if days == 2:
        return f"باقي يومان على {label}"
    if days <= 10:
        return f"باقي {days} أيام على {label}"
    return f"باقي {days} يومًا على {label}"


def share_svg(order, names_ar, date_text, today=None):
    """بطاقة مشاركة SVG (1200×630، عاجي وذهبي) بتتولّد جنب الدعوة كـ share.svg
    وبتتشاور عليها og:image. فيها الأسماء والتاريخ والقاعة والعد التنازلي
    محسوبًا يوم التوليد — من غير أي أرقام واتساب (خصوصية النسختين سليمة).
    today اختياري (date أو 'YYYY-MM-DD') للاختبار الحتمي؛ الافتراضي النهاردة."""
    occ = order.get("occasion") or "wedding"
    event = date.fromisoformat(order["date"])
    if today is None:
        today_d = date.today()
    elif isinstance(today, str):
        today_d = date.fromisoformat(today)
    else:
        today_d = today
    days = (event - today_d).days
    hall = str(order.get("hall_name") or "").strip()
    symbol = symbol_svg(occ).replace(
        "<svg ", '<svg x="545" y="40" width="110" height="110" color="#b08a2e" ', 1)
    name_size = 76 if len(names_ar) <= 18 else (64 if len(names_ar) <= 24 else 54)
    lines = [
        '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630" role="img">',
        '<defs>'
        '<linearGradient id="shareBg" x1="0" y1="0" x2="0" y2="1">'
        '<stop offset="0" stop-color="#fffdf6"/><stop offset="1" stop-color="#f3ead3"/></linearGradient>'
        '<linearGradient id="shareGold" x1="0" y1="0" x2="1" y2="1">'
        '<stop offset="0" stop-color="#f9ecb8"/><stop offset=".45" stop-color="#d4af37"/>'
        '<stop offset=".75" stop-color="#aa771c"/><stop offset="1" stop-color="#f6e27a"/></linearGradient>'
        '</defs>',
        '<rect width="1200" height="630" fill="url(#shareBg)"/>',
        '<rect x="24" y="24" width="1152" height="582" fill="none" stroke="#b08a2e" stroke-width="3"/>',
        '<rect x="40" y="40" width="1120" height="550" fill="none" stroke="#d4af37" stroke-width="1"/>',
        '<g fill="#b08a2e">'
        '<path d="M40 26 L54 40 L40 54 L26 40 Z"/><path d="M1160 26 L1174 40 L1160 54 L1146 40 Z"/>'
        '<path d="M40 576 L54 590 L40 604 L26 590 Z"/><path d="M1160 576 L1174 590 L1160 604 L1146 590 Z"/></g>',
        symbol,
        '<text x="600" y="188" text-anchor="middle" font-family="\'Cairo\',sans-serif" font-size="30" font-weight="700" fill="#b08a2e">دعوة إلكترونية</text>',
        f'<text x="600" y="268" text-anchor="middle" font-family="\'Amiri\',serif" font-size="{name_size}" font-weight="700" fill="#46351f">{_esc_text(names_ar)}</text>',
        '<g stroke="#d4af37" stroke-width="2"><path d="M430 300 H570"/><path d="M630 300 H770"/></g>',
        '<path d="M600 288 L612 300 L600 312 L588 300 Z" fill="#b08a2e"/>',
        f'<text x="600" y="350" text-anchor="middle" direction="ltr" font-family="\'Cairo\',sans-serif" font-size="34" font-weight="700" fill="#8a6d1f">{_esc_text(date_text)}</text>',
    ]
    if hall:
        lines.append(f'<text x="600" y="398" text-anchor="middle" font-family="\'Cairo\',sans-serif" font-size="30" fill="#6b5a33">{_esc_text(hall)}</text>')
    lines += [
        '<rect x="380" y="428" width="440" height="60" rx="30" fill="url(#shareGold)"/>',
        f'<text x="600" y="460" text-anchor="middle" dominant-baseline="central" font-family="\'Cairo\',sans-serif" font-size="30" font-weight="800" fill="#241a02">{_esc_text(_countdown_text(occ, days))}</text>',
    ]
    if order.get("vip"):
        lines.append('<text x="600" y="528" text-anchor="middle" font-family="\'Cairo\',sans-serif" font-size="24" font-weight="800" letter-spacing="6" fill="#b08a2e">✦ VIP ✦</text>')
    lines += [
        '<text x="600" y="556" text-anchor="middle" font-family="\'Amiri\',serif" font-size="26" font-weight="700" fill="#8a6d1f">أفراحنا</text>',
        '<text x="600" y="584" text-anchor="middle" direction="ltr" font-family="\'Cairo\',sans-serif" font-size="18" fill="#8a764f">tarekhafiz25.github.io/afrahna</text>',
        '</svg>',
    ]
    return "\n".join(lines) + "\n"


def share_png(order, names_ar, date_text, today=None):
    """بطاقة مشاركة PNG (1200×630) جنب الدعوة كـ share.png — og:image اللي
    واتساب وفيسبوك بيعرضوه فعلًا (SVG غالبًا بيتم تجاهله). نفس تصميم share.svg:
    عاجي وذهبي، أسماء وتاريخ وقاعة وعد تنازلي يوم التوليد، من غير أرقام واتساب.
    بيستخدم Pillow لو متاحة (اختيارية — المولّد الأساسي مكتبة قياسية)؛ لو مش
    متاحة أو الخط العربي مش موجود بيرجع None و share.svg يفضل موجود.
    تشكيل العربي سليم عبر libraqm (direction='rtl')."""
    try:
        from PIL import Image, ImageDraw, ImageFont
    except Exception:
        return None
    import io as _io
    font_candidates = [
        ("/usr/share/fonts/truetype/noto/NotoNaskhArabic-Bold.ttf",
         "/usr/share/fonts/truetype/noto/NotoKufiArabic-Bold.ttf"),
        ("/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf",
         "/usr/share/fonts/truetype/noto/NotoKufiArabic-Regular.ttf"),
    ]
    serif_path = sans_path = None
    for a, b in font_candidates:
        if Path(a).exists() and Path(b).exists():
            serif_path, sans_path = a, b
            break
    if not serif_path:
        return None
    occ = order.get("occasion") or "wedding"
    event = date.fromisoformat(order["date"])
    if today is None:
        today_d = date.today()
    elif isinstance(today, str):
        today_d = date.fromisoformat(today)
    else:
        today_d = today
    days = (event - today_d).days
    hall = str(order.get("hall_name") or "").strip()
    W, H = 1200, 630
    img = Image.new("RGB", (W, H), (255, 253, 246))
    d = ImageDraw.Draw(img)
    for y in range(H):  # تدرج عاجي زي SVG
        t = y / H
        d.line([(0, y), (W, y)], fill=(int(255 + (243 - 255) * t),
                                       int(253 + (234 - 253) * t),
                                       int(246 + (211 - 246) * t)))
    gold, gold2, ink, muted = (176, 138, 46), (212, 175, 55), (70, 53, 31), (138, 118, 79)
    d.rectangle([24, 24, W - 25, H - 25], outline=gold, width=3)
    d.rectangle([40, 40, W - 41, H - 41], outline=gold2, width=1)
    for cx, cy in [(40, 40), (W - 40, 40), (40, H - 40), (W - 40, H - 40)]:
        d.polygon([(cx, cy - 14), (cx + 14, cy), (cx, cy + 14), (cx - 14, cy)], fill=gold)
    # خاتمان متداخلان (رمز الزفاف/عام) — رسم بسيط بالذهبي
    d.ellipse([545, 55, 625, 135], outline=gold, width=5)
    d.ellipse([575, 55, 655, 135], outline=gold2, width=5)

    def font(path, size):
        return ImageFont.truetype(path, size)
    latin_path = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
    if not Path(latin_path).exists():
        latin_path = sans_path

    def center(text, y, fnt, fill, rtl=True):
        d.text((W / 2, y), text, font=fnt, fill=fill, anchor="mm",
               direction="rtl" if rtl else "ltr")

    center("دعوة إلكترونية", 175, font(sans_path, 32), gold)
    name_size = 76 if len(names_ar) <= 18 else (64 if len(names_ar) <= 24 else 54)
    center(names_ar, 252, font(serif_path, name_size), ink)
    d.line([(430, 300), (570, 300)], fill=gold2, width=2)
    d.line([(630, 300), (770, 300)], fill=gold2, width=2)
    d.polygon([(600, 288), (612, 300), (600, 312), (588, 300)], fill=gold)
    center(date_text, 345, font(latin_path, 36), (138, 109, 31), rtl=False)
    if hall:
        center(hall, 395, font(sans_path, 32), (107, 90, 51))
    d.rounded_rectangle([380, 428, 820, 488], radius=30, fill=gold2)
    center(_countdown_text(occ, days), 459, font(sans_path, 32), (36, 26, 2))
    if order.get("vip"):
        center("VIP", 522, font(latin_path, 26), gold, rtl=False)
    center("أفراحنا", 542, font(serif_path, 30), (138, 109, 31))
    center("tarekhafiz25.github.io/afrahna", 574, font(latin_path, 18), muted, rtl=False)
    buf = _io.BytesIO()
    img.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def og_texts(order, names_ar, date_text):
    """عنوان ووصف og:/twitter: (مهربان لسمات HTML) — نفس ogTexts في admin.html."""
    hall = str(order.get("hall_name") or "").strip()
    title = f"{names_ar} — {date_text}"
    desc = f"يسعدنا دعوتكم لحضور حفل {names_ar} يوم {date_text}"
    if hall:
        desc += f" في {hall}"
    desc += " — افتح الدعوة للتفاصيل والعد التنازلي وموقع القاعة."
    return _esc_html(title), _esc_html(desc)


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
    nasheed_id = order.get("nasheed", "none")
    # طول ما الأناشيد موقوفة: أي اختيار قديم أو nasheed_file مخصص يُتجاهل،
    # والدعوة بتتولّد بالتلاوة فقط.
    nasheed = None
    if NASHEEDS_ENABLED:
        nasheed = audio.get("nasheed_file") or NASHEEDS.get(nasheed_id)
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
  .sym { width:54px; margin:0 auto 12px; color:#b8912f; }
  .sym svg { width:100%; height:auto; display:block; }
  #qr svg { width:min(76vw,380px); height:auto; }
  .url { direction:ltr; font-size:13.5px; color:#6b5a33; word-break:break-all; margin-top:16px; }
  .hint { margin-top:8px; font-size:15px; }
  button { font-family:inherit; margin-top:20px; background:linear-gradient(160deg,#e9cd6d,#b8912f); border:2px solid #C9A227; color:#241a02; font-weight:800; font-size:16px; padding:12px 34px; border-radius:999px; cursor:pointer; }
  @media print { button { display:none; } body { background:#fff; } }
</style>
</head>
<body>
  <div class="card">
    <h1>%%NAMES%%</h1>
    <div class="date">%%DATE_TEXT%%</div>
    <div class="sym">%%SYMBOL%%</div>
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


def story_video_section(order):
    """فيديو قصير داخل الدعوة — يظهر فقط عند وجود ملف فعلي story_video_file
    (يرفعه الأدمن بجانب الدعوة)، فلا نعد بفيديو غير موجود."""
    src = order.get("story_video_file") or ""
    if not src or order.get("demo"):
        return ""
    return ('<section id="storyVideoSec">\n'
            '    <h2 class="sec-title" data-ar="فيديو قصتنا" data-en="Our Story Video">فيديو قصتنا</h2>\n'
            f'    <video class="story-video" src="{_esc_html(src)}" controls playsinline preload="metadata"></video>\n'
            '  </section>')


def normalize_vip(order):
    """VIP +149 يشمل: ألبوم الضيوف، فيديو القصة، اللينك القصير، التذكير،
    تعديلًا مجانيًا وأولوية تنفيذ. تطبيع واحد يمنع اختلاف المتجر/الأدمن/المولد."""
    if order.get("vip"):
        for key in ("guest_photos", "story_video", "custom_link", "reminder",
                    "free_extra_edit", "vip_priority"):
            order[key] = True
    return order


def rsvp_section(order, slug):
    """عدّاد ضيوف مجاني في كل دعوة حقيقية — لوحة خاصة لكل نسخة على حدة."""
    if order.get("demo"):
        return ""
    return ('<section id="rsvpSec">\n'
            '  <h2 class="sec-title" data-ar="تأكيد الحضور" data-en="RSVP">تأكيد الحضور</h2>\n'
            '  <p class="invite-line" data-ar="أكّد حضورك وعدد مرافقينك عشان نجهز لاستقبالك — تأكيدك بيظهر فورًا في لوحة صاحب الدعوة الخاصة." data-en="Confirm attendance and companions.">أكّد حضورك وعدد مرافقينك عشان نجهز لاستقبالك — تأكيدك بيظهر فورًا في لوحة صاحب الدعوة الخاصة.</p>\n'
            '  <label class="f" for="rsvpName" data-ar="اسمك" data-en="Your name">اسمك</label>\n'
            '  <input type="text" id="rsvpName" maxlength="80" autocomplete="name">\n'
            '  <label class="f" data-ar="هتحضر؟" data-en="Will you attend?">هتحضر؟</label>\n'
            '  <div class="seg"><label><input type="radio" name="rsvpAttend" value="yes" checked><span data-ar="سأحضر بإذن الله" data-en="Attending">سأحضر بإذن الله</span></label><label><input type="radio" name="rsvpAttend" value="no"><span data-ar="أعتذر عن الحضور" data-en="Cannot attend">أعتذر عن الحضور</span></label></div>\n'
            '  <label class="f" for="rsvpCompanions" data-ar="عدد المرافقين" data-en="Companions">عدد المرافقين</label>\n'
            '  <input type="number" id="rsvpCompanions" min="0" max="20" value="0" inputmode="numeric">\n'
            '  <label class="f" for="rsvpPhone" data-ar="رقم واتساب (اختياري)" data-en="WhatsApp number (optional)">رقم واتساب (اختياري)</label>\n'
            '  <input type="tel" id="rsvpPhone" dir="ltr" inputmode="tel" autocomplete="tel" placeholder="01xxxxxxxxx" style="text-align:left;direction:ltr">\n'
            '  <label style="display:flex;gap:10px;align-items:flex-start;margin-top:12px;line-height:1.8;cursor:pointer"><input type="checkbox" id="rsvpReminderConsent" style="width:22px;height:22px;flex:0 0 auto;margin-top:4px"><span data-ar="ابعتلي تذكير على واتساب تاني يوم الفرح عشان أرفع صور الفرح" data-en="Send me a WhatsApp reminder the day after the wedding to upload wedding photos">ابعتلي تذكير على واتساب تاني يوم الفرح عشان أرفع صور الفرح</span></label>\n'
            '  <p class="invite-line" data-ar="رقمك مش هيتحفظ ولا هيظهر إلا لصاحب الدعوة، ومش هنستخدمه إلا لو فعّلت الموافقة." data-en="Your number is only kept with your consent and shown only to the invitation owner.">رقمك مش هيتحفظ ولا هيظهر إلا لصاحب الدعوة، ومش هنستخدمه إلا لو فعّلت الموافقة.</p>\n'
            '  <div style="text-align:center; margin-top:16px;"><button class="btn btn-gold" id="rsvpSubmitBtn" type="button" data-ar="تأكيد الحضور" data-en="Confirm RSVP">تأكيد الحضور</button></div>\n'
            '  <p id="rsvpErr" style="color:#B01E28;font-weight:700;"></p>\n'
            '  <p id="rsvpDone"></p>\n'
            '</section>')


def guest_album_slug(order, slug):
    """ألبوم صور الضيوف: slug الألبوم = slug الدعوة الأساسي (نسخة العروسة تشارك نفس الألبوم)."""
    if order.get("demo") or not order.get("guest_photos"):
        return ""
    return order.get("guest_album_slug") or (slug[:-6] if slug.endswith("-bride") else slug)


def guest_photos_section(order, slug):
    """قسم رفع صور الضيوف — يظهر بس لو الطلب فيه guest_photos (إضافة مدفوعة)."""
    if not guest_album_slug(order, slug):
        return ""
    close = date.fromisoformat(order["date"]) + timedelta(days=7)
    close_txt = f"{close.day}/{close.month}/{close.year}"
    return (
        '<section id="guestPhotosSec">\n'
        '  <h2 class="sec-title" data-ar="ألبوم صور الضيوف" data-en="Guest Photo Album">ألبوم صور الضيوف</h2>\n'
        '  <p class="invite-line" data-ar="صوّرت صور حلوة في الفرح؟ ارفعها هنا وهتوصل للعريس في ألبومه الخاص — الصور مش بتتنشر لأي حد." data-en="Took nice photos at the wedding? Upload them here and they will reach the groom in his private album.">صوّرت صور حلوة في الفرح؟ ارفعها هنا وهتوصل للعريس في ألبومه الخاص — الصور مش بتتنشر لأي حد.</p>\n'
        '  <label class="f" for="gpName" data-ar="اسمك (اختياري)" data-en="Your name (optional)">اسمك (اختياري)</label>\n'
        '  <input type="text" id="gpName" maxlength="80" autocomplete="name">\n'
        '  <label class="f" for="gpFiles" data-ar="الصور (حتى 20 صورة في المرة)" data-en="Photos (up to 20 at a time)">الصور (حتى 20 صورة في المرة)</label>\n'
        '  <input type="file" id="gpFiles" accept="image/jpeg,image/png,image/webp" multiple>\n'
        '  <div style="text-align:center; margin-top:16px;"><button class="btn btn-gold" id="gpUploadBtn" type="button" data-ar="رفع الصور للعريس" data-en="Upload photos">رفع الصور للعريس</button></div>\n'
        '  <p id="gpErr" style="color:#B01E28;font-weight:700;"></p>\n'
        '  <p id="gpDone"></p>\n'
        f'  <p class="demo-note" data-ar="الرفع بيقفل بعد الفرح بأسبوع — آخر يوم {close_txt}." data-en="Uploads close one week after the wedding.">الرفع بيقفل بعد الفرح بأسبوع — آخر يوم {close_txt}.</p>\n'
        '</section>'
    )


def close_after_iso(order):
    """إغلاق تلقائي: دعوة الفرح الحقيقية (مش demo) تُغلق بعد أسبوع من تاريخ الفرح،
    في نهاية اليوم السابع بتوقيت مصر. باقي المناسبات والديموهات لا تُغلق (قيمة فارغة)."""
    if order.get("demo") or (order.get("occasion") or "wedding") != "wedding":
        return ""
    return f"{date.fromisoformat(order['date']) + timedelta(days=7)}T23:59:59{EGYPT_TZ}"


def render_invitation(order, template_html, slug, recipient, archive_order, today=None):
    """يبني دعوة واحدة برقم مستلم واحد فقط: index.html + qr.html + order.json تحت <slug>/.
    رقم المستلم الثاني لا يصل إلى هذه الدعوة أبدًا (لا في الصفحة ولا في نسخة الطلب المؤرشفة)."""
    occ = order.get("occasion", "wedding")
    verse = VERSES[order.get("verse") or DEFAULT_VERSE.get(occ, "rum21")]
    color = order.get("color") or DEFAULT_COLOR
    if color not in COLORS:
        print(f"  ⚠ لون غير معروف: {color} — سيُستخدم {DEFAULT_COLOR}")
        color = DEFAULT_COLOR
    style = order.get("style") or DEFAULT_STYLE
    if style not in STYLES:
        print(f"  ⚠ زخرفة غير معروفة: {style} — ستُستخدم {DEFAULT_STYLE}")
        style = DEFAULT_STYLE
    names_ar, names_en = names_lines(order)
    date_ar, date_en = date_texts(order["date"])
    og_title, og_description = og_texts(order, names_ar, date_ar)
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
        "CLOSE_AFTER_ISO": close_after_iso(order),
        "GUEST_ALBUM_SLUG": guest_album_slug(order, slug),
        "GUEST_PHOTOS_SECTION": guest_photos_section(order, slug),
        "RSVP_SECTION": rsvp_section(order, slug),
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
        "COLOR": color,
        "STYLE": style,
        # نسخة VIP (order.vip): كلاس إضافي على <body> بيشغّل زخارف ذهبية أغنى في القالب
        "VIP_CLASS": " vip" if order.get("vip") else "",
        "OCCASION_SYMBOL": symbol_svg(occ),
        "OCCASION_MEDALLION": medallion_svg(order),
        "COUPLE_PHOTO_SECTION": couple_photo_section(order),
        "STORY_SECTION": story_section(order),
        "GALLERY_SECTION": gallery_section(order),
        "STORY_VIDEO_SECTION": story_video_section(order),
        "MAP_EMBED_SECTION": map_embed_section(order),
        "PROGRAM_JSON": json.dumps(order.get("program") or [], ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/"),
        "MONOGRAM": monogram_for(order),
        "VERSE_TEXT": order.get("verse_text") or verse["text"],
        "VERSE_REF_AR": verse["ref_ar"],
        "VERSE_REF_EN": verse["ref_en"],
        "AUDIO_PLAYLIST": build_playlist(order, verse),
        "HALL_PHOTO": "1" if order.get("hall_photo") else "0",
        # توقيع المنصة أسفل الدعوة موحّد في كل الأوضاع (عادي وتجريبي): رابط موقع المنصة العام
        "PLATFORM_URL": DEFAULT_PLATFORM_URL,
        "OG_TITLE": og_title,
        "OG_DESCRIPTION": og_description,
        "SHARE_IMAGE_URL": f"{PUBLIC_BASE}/{slug}/share.png",
    }
    html = template_html
    for k, v in values.items():
        html = html.replace(f"%%{k}%%", str(v))
    leftovers = sorted(set(re.findall(r"%%[A-Z_0-9]+%%", html)))

    out = ROOT / slug
    out.mkdir(parents=True, exist_ok=True)
    (out / "index.html").write_text(html, encoding="utf-8")
    (out / "share.svg").write_text(share_svg(order, names_ar, date_ar, today), encoding="utf-8")
    png = share_png(order, names_ar, date_ar, today)
    if png:
        (out / "share.png").write_bytes(png)
    (out / "order.json").write_text(json.dumps(archive_order, ensure_ascii=False, indent=2), encoding="utf-8")
    qr = (QR_TEMPLATE
          .replace("%%NAMES%%", names_ar)
          .replace("%%DATE_TEXT%%", date_ar)
          .replace("%%SYMBOL%%", symbol_svg(occ))
          .replace("%%URL%%", public_url(slug)))
    (out / "qr.html").write_text(qr, encoding="utf-8")
    return slug, names_ar, date_ar, leftovers


def generate_order(order, template_html, today=None):
    """يولّد دعوة الطلب — ودعوة ثانية مستقلة للعروسة لو فيه رقم واتساب ثانٍ (whatsapp2).

    نموذج الخصوصية: نسخة العريس <slug>/ فيها رقمه بس، ونسخة العروسة <slug>-bride/
    فيها رقمها بس — بلينك وQR خاصين بيها — ورقم أي طرف لا يظهر في نسخة الطرف التاني أبدًا.
    الطلبات برقم واحد (أو التجريبية demo) تتولّد دعوة واحدة زي ما هي بالظبط.
    يرجّع قائمة نتائج: (slug, names, date, leftovers, label) — label فاضي للأساسية
    و«نسخة العروسة» لنسخة العروسة عشان تتعرض في list.html."""
    order = normalize_vip(dict(order))
    slug = order["slug"]
    demo = bool(order.get("demo"))
    wa1 = "" if demo else str(order.get("whatsapp", "") or "").strip()
    wa2 = "" if demo else str(order.get("whatsapp2", "") or "").strip()

    # نسخة الطلب المؤرشفة جوه مجلد العريس: من غير رقم العروسة
    groom_archive = dict(order)
    if wa2:
        groom_archive["whatsapp2"] = ""
    results = [(*render_invitation(order, template_html, slug, wa1, groom_archive, today), "")]

    if wa2:
        bride_slug = f"{slug}-bride"
        # نسخة الطلب المؤرشفة جوه مجلد العروسة: رقمها هي في خانة المستلم، ومن غير رقم العريس
        bride_archive = dict(order)
        bride_archive["slug"] = bride_slug
        bride_archive["whatsapp"] = wa2
        bride_archive["whatsapp2"] = ""
        results.append((*render_invitation(order, template_html, bride_slug, wa2, bride_archive, today), "نسخة العروسة"))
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
            print(f"✓ {slug}: {names} — {d}{tag} → {slug}/index.html + qr.html + share.png")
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
