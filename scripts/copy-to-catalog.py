#!/usr/bin/env python3
"""Moves `copy("English", "简体中文")` UI strings into the String Catalog.

Each call whose two arguments are plain string literals becomes
`String(localized: "English")`, and the Chinese text goes into
`PageChime/Localizable.xcstrings` as the zh-Hans translation, with a
zh-Hant translation made from it (Simplified → Traditional plus a few
Taiwan/Hong Kong word choices, see `traditional.swift`).

Safe to run again, e.g. after merging a branch that added `copy(...)` calls:
strings already in the catalog keep their translations (edit them in Xcode),
new ones are added. Calls it can't move (a computed argument, or Chinese
that interpolates something the English doesn't) are left as they are and
listed; `Copy` still shows them in the system's language.

    python3 scripts/copy-to-catalog.py            # rewrite, build, write the catalog
    python3 scripts/copy-to-catalog.py --dry-run  # only list what would move

The keys come from the compiler: the app is built once with
SWIFT_EMIT_LOC_STRINGS, so a key's format specifiers (%lld, %@) are exactly
the ones `String(localized:)` looks up.
"""
import glob
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = [os.path.join(ROOT, "PageChime")]
CATALOG = os.path.join(ROOT, "PageChime", "Localizable.xcstrings")
TRADITIONAL = os.path.join(ROOT, "scripts", "traditional.swift")


# MARK: - Swift string literals

def parse_literal(src, i):
    """Parses the string literal starting at src[i] == '"'. Returns (end, segments),
    segments being ("lit", raw source) and ("expr", interpolated expression source)."""
    assert src[i] == '"'
    if src.startswith('"""', i):
        raise ValueError("multi-line literal")
    i += 1
    segments, buf = [], []
    while i < len(src):
        c = src[i]
        if c == "\\":
            if src[i + 1] == "(":
                if buf:
                    segments.append(("lit", "".join(buf)))
                    buf = []
                j, depth = i + 2, 1
                while depth:
                    if src[j] == '"':
                        j, _ = parse_literal(src, j)
                        continue
                    if src[j] == "(":
                        depth += 1
                    elif src[j] == ")":
                        depth -= 1
                    j += 1
                segments.append(("expr", src[i + 2 : j - 1]))
                i = j
                continue
            buf.append(src[i : i + 2])
            i += 2
            continue
        if c == '"':
            if buf:
                segments.append(("lit", "".join(buf)))
            return i + 1, segments
        if c == "\n":
            raise ValueError("unterminated literal")
        buf.append(c)
        i += 1
    raise ValueError("unterminated literal")


def unescape(raw):
    def repl(m):
        e = m.group(1)
        if e.startswith("u{"):
            return chr(int(e[2:-1], 16))
        return {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}[e]

    return re.sub(r"\\(u\{[0-9a-fA-F]+\}|.)", repl, raw)


def skip_space(src, i):
    while i < len(src) and src[i] in " \t\n\r":
        i += 1
    return i


CALL = re.compile(r"(?<![\w.])copy\(")


def in_comment(src, i):
    line_start = src.rfind("\n", 0, i) + 1
    return "//" in src[line_start:i]


def find_calls(src):
    """Yields (start, end, english segments, chinese segments) for copy("…", "…")."""
    for m in CALL.finditer(src):
        if in_comment(src, m.start()):
            continue
        try:
            i = skip_space(src, m.end())
            if src[i] != '"':
                continue
            i, english = parse_literal(src, i)
            i = skip_space(src, i)
            if src[i] != ",":
                continue
            i = skip_space(src, i + 1)
            if src[i] != '"':
                continue
            i, chinese = parse_literal(src, i)
            i = skip_space(src, i)
            if src[i] != ")":
                continue
            yield m.start(), i + 1, english, chinese
        except (ValueError, IndexError):
            continue


def exprs(segments):
    return [re.sub(r"\s+", "", s) for kind, s in segments if kind == "expr"]


def literal_source(segments):
    return '"' + "".join(s if kind == "lit" else "\\(" + s + ")" for kind, s in segments) + '"'


# MARK: - Keys from the compiler

SPEC = r"%(?:\d+\$)?(?:@|lld|llu|ld|lu|d|u|lf|f|g|e|s|ld)"


def key_pattern(segments):
    parts = []
    has_expr = any(kind == "expr" for kind, _ in segments)
    for kind, s in segments:
        if kind == "lit":
            text = unescape(s)
            if has_expr:
                text = text.replace("%", "%%")
            parts.append(re.escape(text))
        else:
            parts.append("(" + SPEC + ")")
    return re.compile("^" + "".join(parts) + "$", re.S)


def extracted_keys():
    derived = tempfile.mkdtemp(prefix="copy-to-catalog-")
    print("Building to read the keys the compiler extracts…", file=sys.stderr)
    result = subprocess.run(
        [
            "xcodebuild", "build", "-project", os.path.join(ROOT, "PageChime.xcodeproj"), "-scheme", "PageChime",
            "-destination", "generic/platform=iOS Simulator", "-derivedDataPath", derived,
            "SWIFT_EMIT_LOC_STRINGS=YES", "CODE_SIGNING_ALLOWED=NO",
        ],
        capture_output=True, text=True,
    )
    if result.returncode != 0:
        sys.exit(result.stdout[-4000:] + result.stderr[-4000:])
    keys = set()
    for path in glob.glob(os.path.join(derived, "**", "*.stringsdata"), recursive=True):
        with open(path) as f:
            data = json.load(f)
        for entries in data.get("tables", {}).values():
            keys.update(e["key"] for e in entries)
    return keys


def zh_value(english, chinese, key):
    """The Chinese text as a format string matching the key's specifiers."""
    match = key_pattern(english).match(key)
    specs = [re.sub(r"^%\d+\$", "%", s) for s in match.groups()]
    order = exprs(english)
    used = exprs(chinese)
    positional = used != order
    out = []
    for kind, s in chinese:
        if kind == "lit":
            text = unescape(s)
            out.append(text.replace("%", "%%") if order else text)
        else:
            index = order.index(re.sub(r"\s+", "", s))
            spec = specs[index]
            out.append(f"%{index + 1}${spec[1:]}" if positional else spec)
    return "".join(out)


def traditional(texts):
    if not texts:
        return []
    result = subprocess.run(
        ["swift", TRADITIONAL], input=json.dumps(texts), capture_output=True, text=True, check=True
    )
    return json.loads(result.stdout)


# MARK: -

def main():
    dry_run = "--dry-run" in sys.argv
    files = [p for d in SOURCES for p in glob.glob(os.path.join(d, "**", "*.swift"), recursive=True)]
    moves, skipped, rewrites = [], [], []
    for path in sorted(files):
        with open(path) as f:
            src = f.read()
        calls = list(find_calls(src))
        if not calls:
            continue
        out, last = [], 0
        for start, end, english, chinese in calls:
            if not set(exprs(chinese)) <= set(exprs(english)):
                skipped.append((path, src.count("\n", 0, start) + 1, "Chinese interpolates something else"))
                continue
            out.append(src[last:start])
            out.append("String(localized: " + literal_source(english) + ")")
            last = end
            moves.append((english, chinese))
        out.append(src[last:])
        rewrites.append((path, "".join(out)))
    for path, line, why in skipped:
        print(f"left as copy(): {os.path.relpath(path, ROOT)}:{line} ({why})")
    print(f"{len(moves)} strings to move", file=sys.stderr)
    if dry_run or not moves:
        return

    # The keys come from building the rewritten sources; the originals are
    # put back if anything fails, so the script can simply be run again.
    originals = {}
    for path, text in rewrites:
        with open(path) as f:
            originals[path] = f.read()
        with open(path, "w") as f:
            f.write(text)
    try:
        write_catalog(moves)
    except BaseException:
        for path, text in originals.items():
            with open(path, "w") as f:
                f.write(text)
        print("sources put back as they were", file=sys.stderr)
        raise


def write_catalog(moves):
    keys = extracted_keys()
    catalog = {"sourceLanguage": "en", "strings": {}, "version": "1.0"}
    if os.path.exists(CATALOG):
        with open(CATALOG) as f:
            catalog = json.load(f)
    strings = catalog["strings"]
    new = {}
    for english, chinese in moves:
        pattern = key_pattern(english)
        found = [k for k in keys if pattern.match(k)]
        if len(found) != 1:
            sys.exit(f"no single key for {literal_source(english)}: {found}")
        key = found[0]
        if key in strings and "zh-Hans" in strings[key].get("localizations", {}):
            continue  # translated already: keep it
        new[key] = zh_value(english, chinese, key)
    hant = traditional(list(new.values()))
    for (key, hans), hant_value in zip(new.items(), hant):
        entry = strings.setdefault(key, {})
        entry["localizations"] = {
            "zh-Hans": {"stringUnit": {"state": "translated", "value": hans}},
            "zh-Hant": {"stringUnit": {"state": "translated", "value": hant_value}},
        }
    catalog["strings"] = dict(sorted(strings.items()))
    with open(CATALOG, "w") as f:
        json.dump(catalog, f, ensure_ascii=False, indent=2, separators=(",", " : "))
        f.write("\n")
    print(f"{len(new)} new strings in {os.path.relpath(CATALOG, ROOT)}", file=sys.stderr)


if __name__ == "__main__":
    main()
