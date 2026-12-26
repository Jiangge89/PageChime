#!/usr/bin/env python3
"""Builds the website in site/ from content/<language>.json.

Each language gets a home page, a support page and a privacy policy: English at
the top (/, /support/, /privacy/), the others in a folder (/zh-hans/, /ja/ …),
which is where the app's own links point. The invite page (site/join) and
style.css, which only it uses, are written by hand.

    python3 scripts/site/build.py          the pages
    python3 scripts/site/build.py --cards  also the pictures shown with shared links (needs Chrome)

Pictures and sounds come from scripts/site/media.sh. See docs/website.md.
"""
import html
import json
import os
import re
import subprocess
import sys
import tempfile
from urllib.parse import quote

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SITE = os.path.join(ROOT, "site")
ORIGIN = "https://pagechime.cliffdao.com"
MAIL = "pagechime@cliffdao.com"

# Fill in when the app is on sale: https://apps.apple.com/app/id6841565894
# (and APP_STORE_URL in site/join/index.html). Until then the button says "soon".
APP_STORE_URL = ""

LANGS = {"en": "English", "zh-Hans": "简体中文", "zh-Hant": "繁體中文", "es": "Español", "fr": "Français",
         "de": "Deutsch", "ja": "日本語", "ko": "한국어", "pt": "Português"}
SHOTS = ["reading", "home", "pages", "door", "recap", "family"]
FEATURE_SHOTS = [["home", "pages"], ["door"], ["recap"], ["family"]]
LOOPS = {"rain_light", "campfire"}

esc = lambda text: html.escape(text, quote=True)


def load(name):
    with open(name, encoding="utf-8") as file:
        return json.load(file)


CONTENT = {lang: load(os.path.join(HERE, "content", f"{lang}.json")) for lang in LANGS}
SOUNDS = load(os.path.join(ROOT, "PageChime", "Sounds.xcstrings"))["strings"]
SOUND_COUNT = len(load(os.path.join(ROOT, "backend", "library-dist", "library.json"))["sounds"])


def shape(value):
    """The structure without the text, to catch a sentence missing in one language."""
    if isinstance(value, dict):
        return {key: shape(item) for key, item in value.items()}
    if isinstance(value, list):
        return [shape(item) for item in value]
    return bool(value)


for lang in LANGS:
    assert shape(CONTENT[lang]) == shape(CONTENT["en"]), f"{lang} has other sentences than en"


def path(lang, page=""):
    return ("/" if lang == "en" else f"/{lang.lower()}/") + (f"{page}/" if page else "")


def rich(text, lang):
    """Escapes the text and fills in its links: {mail}, {support:words} …"""
    home = CONTENT[lang]["home"]
    links = {
        "support": path(lang, "support"),
        "privacy": path(lang, "privacy"),
        "android": f"mailto:{MAIL}?subject={quote(home['android'])}",
    }
    text = esc(text).replace("{mail}", f'<a href="mailto:{MAIL}">{MAIL}</a>')
    return re.sub(r"\{(\w+):([^}]+)\}", lambda m: f'<a href="{links[m[1]]}">{m[2]}</a>', text)


def phrases(text):
    """Keeps each phrase of a headline on one line where it fits."""
    parts = [part for part in re.split(r"(?<=[，、。])|(?<=[.,]) ", text) if part]
    return " ".join(f"<span>{esc(part)}</span>" for part in parts) if " " in text else "".join(f"<span>{esc(part)}</span>" for part in parts)


def page(lang, name, title, description, body, script=""):
    home = CONTENT[lang]["home"]
    alternates = "".join(f'<link rel="alternate" hreflang="{other}" href="{ORIGIN}{path(other, name)}">\n' for other in LANGS)
    menu = "".join(
        f'<li><a href="{path(other, name)}" lang="{other}" hreflang="{other}"{" aria-current=\"page\"" if other == lang else ""}>{own}</a></li>'
        for other, own in LANGS.items())
    anchors = ["how", "screens", "faq"]
    nav = "".join(f'<a href="{"" if not name else path(lang)}#{anchor}">{esc(label)}</a>' for anchor, label in zip(anchors, home["nav"]))
    offers = {other.lower(): [CONTENT[other]["home"]["offer"], path(other, name)] for other in LANGS if other != lang}
    footer = "".join(f'<a href="{path(lang, target)}"{" aria-current=\"page\"" if target == name else ""}>{esc(label)}</a>'
                     for target, label in zip(["support", "privacy"], home["footer"]))
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<meta name="description" content="{esc(description)}">
<meta name="theme-color" content="#0f1430">
<link rel="icon" href="/favicon.png">
<link rel="apple-touch-icon" href="/icon.png">
<link rel="canonical" href="{ORIGIN}{path(lang, name)}">
{alternates}<link rel="alternate" hreflang="x-default" href="{ORIGIN}{path("en", name)}">
<meta property="og:type" content="website">
<meta property="og:title" content="{esc(title)}">
<meta property="og:description" content="{esc(description)}">
<meta property="og:url" content="{ORIGIN}{path(lang, name)}">
<meta property="og:image" content="{ORIGIN}/img/{lang.lower()}/card.jpg">
<meta name="twitter:card" content="summary_large_image">
<link rel="stylesheet" href="/site.css">
</head>
<body>
<p class="offer" id="offer" hidden><a></a></p>
<header class="bar">
  <a class="brand" href="{path(lang)}"><img src="/icon.png" alt="" width="36" height="36">PageChime</a>
  <nav>{nav}</nav>
  <details class="langs"><summary aria-label="{esc(home["language"])}">{LANGS[lang]}</summary><ul>{menu}</ul></details>
</header>
{body}
<footer class="foot"><nav>{footer}</nav><span>© 2026 duftee</span></footer>
<script>
(function () {{
  // Offers the reader's own language, unless they picked one from the menu.
  var offers = {json.dumps(offers, ensure_ascii=False)}, store = {{}};
  try {{ store = localStorage; }} catch (e) {{}}
  var menu = document.querySelector(".langs");
  menu.addEventListener("click", function (e) {{ if (e.target.closest("a")) try {{ store.setItem("picked", "1"); }} catch (e) {{}} }});
  document.addEventListener("click", function (e) {{ if (!menu.contains(e.target)) menu.open = false; }});
  document.addEventListener("keydown", function (e) {{ if (e.key === "Escape") menu.open = false; }});
  var want = (navigator.language || "").toLowerCase();
  want = want.indexOf("zh") === 0 || want.indexOf("yue") === 0 ? (/hant|tw|hk|mo|yue/.test(want) ? "zh-hant" : "zh-hans") : want.split("-")[0];
  if (offers[want] && !store.picked) {{
    var offer = document.getElementById("offer"), link = offer.firstChild;
    link.textContent = offers[want][0]; link.href = offers[want][1]; link.lang = want; offer.hidden = false;
  }}
}})();
</script>{script}
</body>
</html>
"""


def store_button(home):
    if APP_STORE_URL:
        return f'<a class="btn" href="{APP_STORE_URL}">{esc(home["get"])}</a>'
    return f'<span class="btn soon">{esc(home["soon"])}</span>'


def home_page(lang):
    home = CONTENT[lang]["home"]
    captions = dict(zip(SHOTS, home["shots"]))

    def phone(shot, eager=False):
        loading = 'fetchpriority="high"' if eager else 'loading="lazy"'
        return (f'<div class="phone"><img src="/img/{lang.lower()}/{shot}.webp" width="640" height="1390" '
                f'alt="{esc(captions[shot][1])}" {loading}></div>')

    def spoken(text):
        def word(match):
            sound = match[1]
            entry = SOUNDS[sound]["localizations"][lang]["stringUnit"]["value"]
            loop = " data-loop" if sound in LOOPS else ""
            return f'<span class="cue" role="button" tabindex="0" data-sound="{sound}" data-name="{esc(entry)}"{loop}>{match[2]}</span>'
        return re.sub(r"\[(\w+):([^\]]+)\]", word, esc(text))

    features = ""
    for (title, text, note), shots in zip(home["features"], FEATURE_SHOTS):
        note = f'<p class="note">{esc(note)}</p>' if note else ""
        features += (f'<article class="feature rv"><div class="copy"><h2>{esc(title)}</h2><p>{esc(text)}</p>{note}</div>'
                     f'<div class="shots">{"".join(map(phone, shots))}</div></article>\n')
    gallery = "".join(f"<figure>{phone(shot)}<figcaption>{esc(captions[shot][0])}</figcaption></figure>" for shot in SHOTS)
    numbers = "".join(f"<li><b>{number}</b><span>{esc(label)}</span></li>" for number, label in zip([9, SOUND_COUNT, 6], home["langs"]["numbers"]))
    cards = "".join(f'<div class="card"><h3>{esc(title)}</h3><p>{esc(text)}</p></div>' for title, text in home["privacy"]["cards"])
    faq = "".join(f"<details><summary>{esc(question)}</summary><p>{rich(answer, lang)}</p></details>\n" for question, answer in home["faq"][1])
    body = f"""<main class="wrap">
<div class="hero">
  <div class="intro">
    <h1>{phrases(home["h1"])}</h1>
    <p class="lead">{esc(home["lead"])}</p>
    <p class="cta">{store_button(home)}</p>
    <ul class="facts">{"".join(f"<li>{esc(fact)}</li>" for fact in home["facts"])}</ul>
  </div>
  <div class="stage"><i class="ring"></i><i class="ring"></i><i class="ring"></i>{phone("reading", eager=True)}</div>
</div>

<section class="try rv" id="try">
  <h2>{esc(home["demo"]["h"])}</h2>
  <p class="sub">{esc(home["demo"]["p"])}</p>
  <div class="book">
    <img src="/img/fox.webp" width="1100" height="950" alt="" loading="lazy">
    <div class="text">{"".join(f"<p>{spoken(text)}</p>" for text in home["demo"]["story"])}<p class="now" aria-live="polite"></p></div>
  </div>
</section>

<section id="how">
{features}</section>

<section id="screens" class="rv">
  <h2>{esc(home["gallery"][0])}</h2>
  <p class="sub">{esc(home["gallery"][1])}</p>
  <div class="gallery" tabindex="0" role="group" aria-label="{esc(home["nav"][1])}">{gallery}</div>
</section>

<section class="about rv">
  <div><h2>{esc(home["langs"]["h"])}</h2>{"".join(f"<p>{esc(text)}</p>" for text in home["langs"]["p"])}</div>
  <ul class="numbers">{numbers}</ul>
</section>

<section class="rv">
  <h2>{esc(home["privacy"]["h"])}</h2>
  <div class="cards">{cards}</div>
  <p><a href="{path(lang, "privacy")}">{esc(home["privacy"]["link"])}</a></p>
</section>

<section id="faq" class="rv">
  <h2>{esc(home["faq"][0])}</h2>
{faq}</section>

<section class="closing rv">
  <img src="/icon.png" alt="" width="88" height="88">
  <h2>{esc(home["closing"])}</h2>
  <p class="cta">{store_button(home)}</p>
</section>
</main>"""
    return page(lang, "", home["title"], home["desc"], body, HOME_SCRIPT)


HOME_SCRIPT = """
<script>
(function () {
  // The page to try: a marked word plays its sound; rain and fire go on
  // until tapped again, under the others.
  var players = {}, now = document.querySelector(".now"), cues = document.querySelectorAll(".cue");
  function show() {
    var on = [];
    cues.forEach(function (cue) { if (cue.classList.contains("on")) on.push(cue.dataset.name); });
    now.textContent = on.join(" · ");
  }
  function press(cue) {
    var player = players[cue.dataset.sound];
    if (!player) {
      player = players[cue.dataset.sound] = new Audio("/sounds/" + cue.dataset.sound + ".m4a");
      player.loop = "loop" in cue.dataset;
      player.volume = player.loop ? 0.5 : 0.9;
      ["ended", "pause", "error"].forEach(function (name) {
        player.addEventListener(name, function () { cue.classList.remove("on"); show(); });
      });
    }
    if (!player.paused) { player.pause(); player.currentTime = 0; return; }
    player.currentTime = 0;
    cue.classList.add("on");
    show();
    player.play().catch(function () { cue.classList.remove("on"); show(); });
  }
  cues.forEach(function (cue) {
    cue.addEventListener("click", function () { press(cue); });
    cue.addEventListener("keydown", function (e) { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); press(cue); } });
  });
  document.addEventListener("visibilitychange", function () {
    if (document.hidden) Object.keys(players).forEach(function (name) { players[name].pause(); });
  });

  // Sections rise in as they're reached.
  if (!("IntersectionObserver" in window) || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  var seen = new IntersectionObserver(function (entries) {
    entries.forEach(function (entry) { if (entry.isIntersecting) { entry.target.classList.remove("wait"); seen.unobserve(entry.target); } });
  }, { rootMargin: "0px 0px 15% 0px" });
  document.querySelectorAll(".rv").forEach(function (part) {
    if (part.getBoundingClientRect().top > innerHeight) { part.classList.add("wait"); seen.observe(part); }
  });
})();
</script>"""


def support_page(lang):
    title, intro, cards = CONTENT[lang]["support"]
    body = f'<main class="page">\n<h1>{esc(title)}</h1>\n<p>{rich(intro, lang)}</p>\n'
    body += "".join(f'<section class="card"><h2>{esc(heading)}</h2><p>{rich(text, lang)}</p></section>\n' for heading, text in cards)
    return page(lang, "support", f"{title} · PageChime", intro.replace("{mail}", MAIL), body + "</main>")


def privacy_page(lang):
    p = CONTENT[lang]["privacy"]
    colon = {"zh-Hans": "：", "zh-Hant": "：", "ja": "：", "ko": ": "}.get(lang, " ")
    named = lambda items: "<ul>" + "".join(f"<li><strong>{esc(name)}</strong>{colon}{rich(text, lang)}</li>" for name, text in items) + "</ul>"
    heads, rows = p["server"][1], p["server"][2]
    table = ("<table><thead><tr>" + "".join(f"<th>{esc(head)}</th>" for head in heads) + "</tr></thead><tbody>"
             + "".join("<tr>" + "".join(f'<td data-head="{esc(head)}">{rich(cell, lang)}</td>' for head, cell in zip(heads, row)) + "</tr>\n" for row in rows)
             + "</tbody></table>")
    prevails = f'<p class="muted">{esc(p["prevails"])}</p>' if lang != "en" else ""
    body = f"""<main class="page">
<h1>{esc(p["title"])}</h1>
<p class="muted">{esc(p["date"])}</p>
{prevails}
{"".join(f"<p>{rich(text, lang)}</p>" for text in p["intro"])}
<h2>{esc(p["phone"][0])}</h2>
{named(p["phone"][1])}
<h2>{esc(p["server"][0])}</h2>
{table}
<h3>{esc(p["shared"][0])}</h3>
<p>{rich(p["shared"][1], lang)}</p>
<h2>{esc(p["who"][0])}</h2>
{named(p["who"][1])}
<h2>{esc(p["children"][0])}</h2>
<p>{rich(p["children"][1], lang)}</p>
<h2>{esc(p["choices"][0])}</h2>
<ul>{"".join(f"<li>{rich(text, lang)}</li>" for text in p["choices"][1])}</ul>
<h2>{esc(p["changes"][0])}</h2>
<p>{rich(p["changes"][1], lang)}</p>
</main>"""
    return page(lang, "privacy", f"{p['title']} · PageChime", p["intro"][0], body)


def write(name, text):
    name = os.path.join(SITE, name.lstrip("/"))
    os.makedirs(os.path.dirname(name), exist_ok=True)
    with open(name, "w", encoding="utf-8") as file:
        file.write(text)


def cards():
    """The 1200 × 630 picture shown where a link to the site is shared."""
    chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    for lang in LANGS:
        home, folder = CONTENT[lang]["home"], os.path.join(SITE, "img", lang.lower())
        with tempfile.TemporaryDirectory() as temp:
            source, shot = os.path.join(temp, "card.html"), os.path.join(temp, "card.png")
            with open(source, "w", encoding="utf-8") as file:
                file.write(f"""<!doctype html><html lang="{lang}"><meta charset="utf-8"><link rel="stylesheet" href="file://{SITE}/site.css">
<body style="width:1200px;height:630px;overflow:hidden;display:flex;align-items:center;gap:60px;padding:0 90px;background:radial-gradient(ellipse at 78% 50%,#33418a,#0f1430 60%)">
<div style="flex:1"><p style="display:flex;align-items:center;gap:18px;font-size:34px;font-weight:600;margin:0 0 30px"><img src="file://{SITE}/icon.png" width="72" style="border-radius:17px">PageChime</p>
<h1 style="font-size:66px;margin:0">{phrases(home["h1"])}</h1></div>
<div class="phone" style="width:310px;flex:none;margin-top:150px"><img src="file://{folder}/reading.webp"></div></body></html>""")
            subprocess.run([chrome, "--headless=new", f"--user-data-dir={temp}/chrome", f"--screenshot={shot}", "--window-size=1200,630",
                            "--allow-file-access-from-files", "--hide-scrollbars", f"file://{source}"], capture_output=True, timeout=60)
            subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "82", shot, "--out", os.path.join(folder, "card.jpg")],
                           capture_output=True, check=True)


for lang in LANGS:
    write(path(lang) + "index.html", home_page(lang))
    write(path(lang, "support") + "index.html", support_page(lang))
    write(path(lang, "privacy") + "index.html", privacy_page(lang))
urls = "".join(f"<url><loc>{ORIGIN}{path(lang, name)}</loc></url>\n" for name in ["", "support", "privacy"] for lang in LANGS)
write("sitemap.xml", f'<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n{urls}</urlset>\n')
if "--cards" in sys.argv:
    cards()
print(f"{3 * len(LANGS)} pages in {len(LANGS)} languages")
