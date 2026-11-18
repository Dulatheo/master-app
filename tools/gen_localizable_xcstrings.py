#!/usr/bin/env python3
"""
Generates ios/MasterApp/MasterApp/Resources/Localizable.xcstrings (Apple's
String Catalog format) from /localization/strings.json.

/localization/strings.json is the single cross-platform source of truth for
every piece of UI copy in the app: one JSON file, keyed the same way as
Strings.swift's namespaces ("auth.phoneTitle", "schedule.addBreakTitle",
...), each with an en/ru/kk value. iOS gets its native Localizable.xcstrings
from this script; an Android project added later under android/ would get
its res/values*/strings.xml from an equivalent generator reading the same
JSON -- so a translator or future contributor edits copy in exactly one
place regardless of which platform(s) ship it.

Re-run this after editing strings.json (e.g. `python3 tools/gen_localizable_xcstrings.py`).
"""
import json
import os
import re

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STRINGS_JSON = os.path.join(REPO_ROOT, "localization", "strings.json")
OUT_PATH = os.path.join(
    REPO_ROOT, "ios", "MasterApp", "MasterApp", "Resources", "Localizable.xcstrings"
)
# Keys "infoPlist.<Key>" localize Info.plist values (the permission prompts) and go to
# InfoPlist.xcstrings under their Info.plist key instead of Localizable.xcstrings.
INFO_PLIST_PREFIX = "infoPlist."
INFO_PLIST_OUT_PATH = os.path.join(
    REPO_ROOT, "ios", "MasterApp", "MasterApp", "Resources", "InfoPlist.xcstrings"
)

SOURCE_LANGUAGE = "en"
LANGUAGES = ["en", "ru", "kk"]


def build_catalog(entries, existing=None):
    # Xcode also extracts interpolation keys from SwiftUI. Keep these
    # native entries (and their metadata) when regenerating shared copy.
    strings = {
        key: value for key, value in (existing or {}).get("strings", {}).items()
        if value.get("extractionState") != "manual"
    }
    for key in sorted(entries.keys()):
        values = entries[key]
        localizations = {}
        for lang in sorted(LANGUAGES):
            value = values.get(lang)
            if not value:
                raise ValueError(f"Missing '{lang}' translation for key '{key}'")
            localizations[lang] = {"stringUnit": {"state": "translated", "value": value}}
        strings[key] = {
            "extractionState": "manual",
            "localizations": localizations,
        }
    order = list((existing or {}).get("strings", {}))
    for key in sorted(strings.keys() - set(order), key=str.casefold):
        index = next((i for i, old in enumerate(order) if old.casefold() > key.casefold()), len(order))
        order.insert(index, key)
    return {
        "sourceLanguage": SOURCE_LANGUAGE,
        "strings": {key: strings[key] for key in order if key in strings},
        "version": "1.0",
    }


def write_catalog(path, entries):
    existing = None
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            existing = json.load(f)
    catalog = build_catalog(entries, existing)

    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        # Match Xcode's spacing to keep translation changes reviewable.
        text = json.dumps(catalog, ensure_ascii=False, indent=2, separators=(",", " : "))
        text = re.sub(r'^(\s*)([^\n]*): \{\}(,?)$',
                      lambda m: m[1] + m[2] + ': {\n\n' + m[1] + '}' + m[3],
                      text, flags=re.MULTILINE)
        f.write(text + "\n")

    # Round-trip check: this is the exact file Xcode will parse, so make
    # sure it's valid JSON before anything gets committed.
    with open(path, encoding="utf-8") as f:
        json.load(f)

    print(f"Wrote {len(entries)} keys x {len(LANGUAGES)} languages to {path}")


def main():
    with open(STRINGS_JSON, encoding="utf-8") as f:
        entries = json.load(f)

    info_plist = {key[len(INFO_PLIST_PREFIX):]: value for key, value in entries.items() if key.startswith(INFO_PLIST_PREFIX)}
    ui = {key: value for key, value in entries.items() if not key.startswith(INFO_PLIST_PREFIX)}
    write_catalog(OUT_PATH, ui)
    write_catalog(INFO_PLIST_OUT_PATH, info_plist)


if __name__ == "__main__":
    main()
