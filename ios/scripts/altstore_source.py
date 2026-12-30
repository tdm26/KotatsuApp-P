#!/usr/bin/env python3
"""Write altstore.json, the file AltStore and SideStore read to offer new builds of the iPhone app.

Usage: python3 ios/scripts/altstore_source.py <ipa> <version> <build> <output>
"""
import datetime
import json
import os
import plistlib
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = "https://github.com/tdm26/KotatsuApp-P"
RAW = "https://raw.githubusercontent.com/tdm26/KotatsuApp-P/personal-development/ios"


def main(ipa: str, version: str, build: str, output: str) -> None:
    config = os.path.join(HERE, "..", "Config")
    with open(os.path.join(config, "Info.plist"), "rb") as fh:
        info = plistlib.load(fh)
    with open(os.path.join(config, "Kotatsu.entitlements"), "rb") as fh:
        entitlements = plistlib.load(fh)
    with open(os.path.join(HERE, "..", "Kotatsu", "Resources", "whats-new.txt"), encoding="utf-8") as fh:
        news = fh.read().strip()
    app = {
        "name": "Kotatsu",
        "bundleIdentifier": "com.kotatsu.reader",
        "developerName": "KotatsuApp-P",
        "subtitle": "Manga reader",
        "localizedDescription": "Kotatsu for iPhone, a port of the Kotatsu Android app.",
        "iconURL": f"{RAW}/Kotatsu/Assets.xcassets/AppIcon.appiconset/icon-1024.png",
        "category": "entertainment",
        "versions": [{
            "version": version,
            "buildVersion": build,
            "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "localizedDescription": news,
            "downloadURL": f"{REPO}/releases/download/ios-latest/{os.path.basename(ipa)}",
            "size": os.path.getsize(ipa),
            "minOSVersion": "17.0",
        }],
        # Both stores compare this with the app and refuse it when something is missing here.
        "appPermissions": {
            "entitlements": sorted(entitlements),
            "privacy": {key: value for key, value in sorted(info.items()) if key.endswith("UsageDescription")},
        },
    }
    with open(output, "w", encoding="utf-8") as fh:
        json.dump({"name": "Kotatsu for iPhone", "website": REPO, "apps": [app]}, fh, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main(*sys.argv[1:5])
