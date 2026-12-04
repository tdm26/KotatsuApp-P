#!/usr/bin/env python3
"""Generate Kotatsu/Resources/sites.json (the generated site list) from a kotatsu-parsers checkout.

Only Madara and MangaReader sites that are pure configuration (a domain plus simple
string/bool overrides) are exported. Sites marked @Broken, sites with custom code
(overridden functions) and sites that need special cookies are skipped, because the
iPhone engines can't run that Kotlin logic.

Usage: python3 ios/scripts/generate_sites.py /path/to/kotatsu-parsers
"""
import json
import os
import re
import sys

# Sources that have a hand-written iPhone implementation.
NATIVE_IDS = {"TOPMANHUA", "MANGADEX"}
FAMILIES = {
    "madara": "MadaraParser",
    "mangareader": "MangaReaderParser",
    "zeistmanga": "ZeistMangaParser",
    "onemanga": "OneMangaParser",
    "keyoapp": "KeyoappParser",
    "madtheme": "MadthemeParser",
}
# Sites whose Android code overrides functions, but only in ways the iPhone engine supports
# through options. Checked by hand against kotatsu-parsers; the override code itself is ignored.
KNOWN_CUSTOM = {
    "MANGABUDDY": {"pagesCdn": "sb.mbcdn.xyz"},
    "MANGACUTE": {"pagesCdn": "sb.mbcdn.xyz"},
    "MANGAFOREST": {"pagesCdn": "sb.mbcdn.xyz"},
    "MANGAPUMA": {"pagesCdn": "sb.mbcdn.xyz"},
    "MANGAXYZ": {"pagesCdn": "sb.mbcdn.xyz"},
    "MANGAJINX": {"listUrl": "search", "madthemeVariant": "jinx"},
    "MANHUASCAN": {"madthemeVariant": "kaliscan"},
    # Madara sites whose overrides do what the iPhone Madara engine already does
    # (ajax or inline chapter lists, plain reader images).
    "MANHWADEN": {}, "MANHUAPLUS": {}, "QUAANHDAOCUTEO": {}, "NEOX_SCANS": {}, "TITANMANGA": {},
    "LEKMANGACOM": {}, "MANHWATOP": {}, "TRUYENTRANHDAMMYY": {}, "TOONFR": {}, "HENTAIXDICKGIRL": {},
    "MANGA_DISTRICT": {},
    # Checked against the live site in Dec 2026: standard Madara markup and ajax chapters.
    "MANGAGG": {},
}
# Sites the regex above can't read (named constructor arguments, or a moved domain),
# checked by hand against the live sites in Dec 2026.
EXTRA_SITES = [
    {"id": "ROKARICOMICS", "title": "Rokari Comics", "lang": "en", "domain": "rokaricomics.com",
     "adult": False, "family": "mangareader", "config": {}, "locale": None},
    {"id": "VIOLETSCANS", "title": "VioletScans", "lang": "en", "domain": "violetmanga.com",
     "adult": False, "family": "mangareader", "config": {"listUrl": "/comics"}, "locale": None},
    {"id": "LELMANGA", "title": "LelManga", "lang": "fr", "domain": "www.lelmanga.com",
     "adult": False, "family": "mangareader", "config": {}, "locale": None},
]
STRING_PROPS = {
    "datePattern", "listUrl", "tagPrefix", "selectPage", "selectChapter", "selectDesc", "stylePage",
    "selectMangaList", "selectGenre", "selectMangaListImg", "selectBodyPage", "selectDate",
    "detailsDescriptionSelector", "selectTestScript", "selectMangaListTitle", "postDataReq",
    "selectTestAsync", "mangaCategory", "selectTags", "selectTag", "selectAuthor", "selectState",
}
BOOL_PROPS = {"postReq", "withoutAjax", "encodedSrc"}
IGNORED_OVERRIDES = {
    "filterCapabilities", "availableSortOrders", "sourceLocale", "authorSearchSupported",
    "fetchAvailableTags", "getFilterOptions", "onCreateConfig", "selectAlt",
    "getOrCreateTagMap", "userAgentKey", "sateOngoing", "sateFinished", "sateAbandoned",
}
LOCALE_RE = re.compile(r'override val sourceLocale[^=]*=\s*Locale(?:\.([A-Z]+)|\("([a-zA-Z_-]+)"(?:,\s*"([A-Za-z]+)")?\))')


def swift_string(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def parse(path: str, family: str):
    text = open(path, encoding="utf-8").read()
    if "@Broken" in text:
        return None
    base = FAMILIES[family]
    ctor = re.search(base + r"\(\s*context\s*,\s*MangaParserSource\.(\w+)\s*,\s*\"([^\"]+)\"([^)]*)\)", text)
    if not ctor:
        return None
    annotation = re.search(r'@MangaSourceParser\(\s*"(\w+)"\s*,\s*"([^"]+)"\s*,\s*"([^"]*)"\s*(?:,\s*(?:type\s*=\s*)?ContentType\.(\w+))?', text)
    if not annotation:
        return None
    source_id, title, lang, ctype = annotation.groups()
    domain = ctor.group(2)
    known = source_id in KNOWN_CUSTOM
    config = dict(KNOWN_CUSTOM.get(source_id, {}))
    for match in re.finditer(r"override\s+(?:suspend\s+)?(val|var|fun)\s+(\w+)", text):
        kind, name = match.groups()
        if name in IGNORED_OVERRIDES:
            continue
        if kind == "fun" and known:
            continue
        if known and name not in STRING_PROPS and name not in BOOL_PROPS:
            continue
        if kind == "fun" or name == "isNetShieldProtected" or name == "configKeyDomain" or name == "authUrl":
            return None
        line = text[match.start():text.find("\n", match.start())]
        if name in STRING_PROPS:
            value = re.search(r'=\s*"((?:[^"\\]|\\.)*)"\s*$', line)
            if not value:
                return None
            config[name] = value.group(1).replace('\\"', '"').replace("\\\\", "\\").replace("\\$", "$")
        elif name in BOOL_PROPS:
            value = re.search(r"=\s*(true|false)\s*$", line)
            if not value:
                return None
            config[name] = value.group(1) == "true"
        else:
            return None
    locale = None
    loc = LOCALE_RE.search(text)
    if loc:
        locale = (loc.group(1) or "") if loc.group(1) else "_".join(x for x in loc.groups()[1:] if x)
    return {
        "id": source_id, "title": title, "lang": lang or "multi", "domain": domain,
        "adult": ctype == "HENTAI", "family": family, "config": config, "locale": locale,
    }


def main(root: str):
    site_root = os.path.join(root, "src/main/kotlin/org/koitharu/kotatsu/parsers/site")
    sites = []
    for family in FAMILIES:
        for dirpath, _, files in os.walk(os.path.join(site_root, family)):
            for name in files:
                if name.endswith(".kt") and name != FAMILIES[family] + ".kt":
                    site = parse(os.path.join(dirpath, name), family)
                    if site and site["id"] not in NATIVE_IDS:
                        sites.append(site)
    known_ids = {s["id"] for s in sites}
    sites += [s for s in EXTRA_SITES if s["id"] not in known_ids]
    sites.sort(key=lambda s: (s["family"], s["lang"], s["title"].lower()))
    records = []
    for s in sites:
        record = {"id": s["id"], "name": s["title"], "language": s["lang"], "domain": s["domain"], "engine": s["family"]}
        if s["adult"]:
            record["isAdult"] = True
        if s["config"]:
            record["options"] = {k: ("true" if v is True else "false" if v is False else v) for k, v in sorted(s["config"].items())}
        records.append(record)
    target = os.path.join(os.path.dirname(__file__), "..", "Kotatsu", "Resources", "sites.json")
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "w", encoding="utf-8") as fh:
        json.dump(records, fh, ensure_ascii=False, indent=0, sort_keys=True)
        fh.write("\n")
    counts = {}
    for s in sites:
        counts[s["family"]] = counts.get(s["family"], 0) + 1
    print(f"wrote {len(sites)} sites {counts} -> {os.path.normpath(target)}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
