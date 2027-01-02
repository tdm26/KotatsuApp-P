#!/usr/bin/env python3
"""Mark sites in Kotatsu/Resources/sites.json that didn't work in a check of every site.

The check is the "Check every site" option of the iPhone app workflow. Its result is a tab separated
list: SITE, id, language, result, message, front page. A marked site gets options.down with the day of the check;
a site that works again loses the mark. The first entry lists every site that did open, as "working". Robot checks, blocks and slow answers say nothing about the
site itself (the check runs in a data center), so those never add a mark.

Usage: python3 ios/scripts/mark_sites.py sites.tsv 2026-12-24
"""
import json
import os
import re
import sys

TARGET = os.path.join(os.path.dirname(__file__), "..", "Kotatsu", "Resources", "sites.json")
# The address is gone or the server behind it is: name not found, 404/410, Cloudflare "origin down" codes.
GONE = re.compile(r"HTTP (404|410|52[1-6]|530)\b|could not be found|could not be reached")

# Too slow for the check, or the data center isn't welcome (Blogger answers it with HTTP 429).
SAYS_NOTHING = re.compile(r"No answer within|could not be reached|blocked the request|HTTP 429")


def is_down(result: str, message: str, home: str) -> bool:
    if "wp-manga" in home:
        return False  # The site is there, the app just can't read it yet.
    if home.startswith("home: 429"):
        return False  # Too many requests from the data center.
    return result == "empty-list" or (result == "error-list" and bool(GONE.search(message)))


def main(results: str, day: str) -> None:
    checked = {}
    for line in open(results, encoding="utf-8"):
        parts = line.rstrip("\n").split("\t") + ["", ""]
        if parts[0] != "SITE" or len(parts) < 6:
            continue
        checked[parts[1]] = (parts[3], parts[4], parts[5])
    with open(TARGET, encoding="utf-8") as fh:
        sites = json.load(fh)
    # Apps only take a downloaded list that isn't older than their own, so every change needs a higher version.
    old = max((s.get("listVersion", 0) for s in sites), default=0)
    version = max(old + 1, int(day.replace("-", "")) * 100)
    was_working = next((s["working"] for s in sites if "working" in s), [])
    sites = [{"listVersion": version}] + [s for s in sites if "id" in s]
    marked = cleared = 0
    for site in sites:
        if site.get("id") not in checked:
            continue
        result, message, home = checked[site["id"]]
        options = site.get("options", {})
        if is_down(result, message, home):
            marked += "down" not in options
            options.setdefault("down", day)
        elif result == "ok" and options.pop("down", None):
            cleared += 1
        if options:
            site["options"] = options
        else:
            site.pop("options", None)
    # Sites that opened a chapter are listed as working. An answer that says nothing about the site keeps the old one.
    working = set(was_working)
    for site_id, (result, message, _) in checked.items():
        if site_id.startswith("DNS-"):
            continue  # The check of the private DNS option, not a site.
        if result == "ok":
            working.add(site_id)
        elif result != "robot-check" and not SAYS_NOTHING.search(message):
            working.discard(site_id)
    sites[0]["working"] = sorted(working)
    with open(TARGET, "w", encoding="utf-8") as fh:
        json.dump(sites, fh, ensure_ascii=False, indent=0, sort_keys=True)
        fh.write("\n")
    print(f"marked {marked}, cleared {cleared}, down now {sum('down' in s.get('options', {}) for s in sites)} of {len(sites) - 1}, list version {version}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
