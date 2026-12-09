#!/usr/bin/env python3
"""Write a SideStore / AltStore source (apps.json) for one App Storm release.

Everything that describes the app is read from the IPA itself (bundle ID,
version, build, minimum iOS, privacy strings), so the source can never claim a
version the package does not contain. Pass --expect-version to fail when the
IPA was built with a different version than the release tag.

Usage:
  sidestore.source.py --ipa AppStorm.ipa --repo owner/name --tag v4.3.1 \
      --expect-version 4.3.1 --notes-file notes.md --output sidestore.json
"""

import argparse
import datetime
import json
import os
import plistlib
import sys
import zipfile

ICON_PATH = "AppStorm/App/Assets.xcassets/AppIcon.appiconset/appstorm_512.png"


def read_info_plist(ipa_path):
    with zipfile.ZipFile(ipa_path) as archive:
        candidates = [
            name
            for name in archive.namelist()
            if name.startswith("Payload/")
            and name.endswith(".app/Info.plist")
            and name.count("/") == 2
        ]
        if len(candidates) != 1:
            sys.exit(f"[-] expected one Payload/*.app/Info.plist in {ipa_path}, found {candidates}")
        return plistlib.loads(archive.read(candidates[0]))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--repo", required=True, help="owner/name on GitHub")
    parser.add_argument("--tag", required=True, help="release tag, e.g. v4.3.1")
    parser.add_argument("--expect-version", help="fail unless CFBundleShortVersionString matches")
    parser.add_argument("--notes-file", help="release notes shown in SideStore")
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    info = read_info_plist(args.ipa)
    bundle_id = info.get("CFBundleIdentifier")
    version = info.get("CFBundleShortVersionString")
    build = info.get("CFBundleVersion")
    name = info.get("CFBundleDisplayName") or info.get("CFBundleName") or "App Storm"
    min_os = info.get("MinimumOSVersion", "17.0")

    if not bundle_id or not version or not build:
        sys.exit("[-] IPA Info.plist lacks CFBundleIdentifier, CFBundleShortVersionString or CFBundleVersion")
    if args.expect_version and version != args.expect_version:
        sys.exit(f"[-] IPA version {version} does not match expected {args.expect_version}")

    notes = ""
    if args.notes_file and os.path.exists(args.notes_file):
        with open(args.notes_file, encoding="utf-8-sig") as handle:
            notes = handle.read().strip()

    privacy = {
        key: value
        for key, value in sorted(info.items())
        if key.startswith("NS") and key.endswith("UsageDescription") and isinstance(value, str)
    }

    base = f"https://github.com/{args.repo}"
    raw = f"https://raw.githubusercontent.com/{args.repo}/main"
    today = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    owner = args.repo.split("/")[0]

    ipa_filename = os.path.basename(args.ipa)
    source = {
        "name": f"App Storm ({owner})",
        "identifier": f"io.github.{owner.lower()}.appstorm",
        "subtitle": "Multi-account, multi-region iOS app client",
        "website": base,
        "iconURL": f"{raw}/{ICON_PATH}",
        "apps": [
            {
                "name": name,
                "bundleIdentifier": bundle_id,
                "developerName": owner,
                "subtitle": "Download IPAs from any storefront region",
                "localizedDescription": (
                    "App Storm manages multiple Apple IDs across App Store regions: search, "
                    "acquire licenses for free apps, download signed IPAs and older versions. "
                    "Combining Asspp's iOS interface with ipatool's Store engine."
                ),
                "iconURL": f"{raw}/{ICON_PATH}",
                "category": "utilities",
                "versions": [
                    {
                        "version": version,
                        "buildVersion": str(build),
                        "date": today,
                        "localizedDescription": notes or f"App Storm {version} ({build})",
                        "downloadURL": f"{base}/releases/download/{args.tag}/{ipa_filename}",
                        "size": os.path.getsize(args.ipa),
                        "minOSVersion": min_os,
                    }
                ],
                "appPermissions": {"entitlements": [], "privacy": privacy},
            }
        ],
        "news": [],
    }

    with open(args.output, "w", encoding="utf-8") as handle:
        json.dump(source, handle, ensure_ascii=False, indent=2)
        handle.write("\n")

    print(f"[+] {args.output}: {bundle_id} {version} ({build}), {source['apps'][0]['versions'][0]['size']} bytes")


if __name__ == "__main__":
    main()
