#!/usr/bin/env python3
"""Aggiorna la sorgente AltStore/SideStore (altstore/source.json) con una nuova versione.

Uso (dal workflow GitHub Actions):
  python3 scripts/update_altstore_source.py <version> <build> <download_url> <size_bytes> <notes>
"""
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

REPO_RAW = "https://raw.githubusercontent.com/xT3SSY/TessyTV-iOS/main"
SOURCE_FILE = Path(__file__).resolve().parent.parent / "altstore" / "source.json"
BUNDLE_ID = "com.mattia.tessytv.ios"
ICON_URL = f"{REPO_RAW}/Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
MAX_VERSIONS = 15


def base_source() -> dict:
    return {
        "name": "TessySource",
        "identifier": "com.mattia.tessytv.source",
        "subtitle": "Lettore IPTV per iPhone",
        "description": "Sorgente ufficiale di TessyTV per AltStore e SideStore: canali Live, film e serie dalla tua lista M3U.",
        "iconURL": f"{REPO_RAW}/altstore/icon.png",
        "website": "https://github.com/xT3SSY/TessyTV-iOS",
        "tintColor": "#3DAEE9",
        "apps": [
            {
                "name": "TessyTV",
                "bundleIdentifier": BUNDLE_ID,
                "developerName": "xT3SSY",
                "subtitle": "Canali Live, film e serie dalla tua lista M3U",
                "localizedDescription": (
                    "TessyTV riproduce la tua lista IPTV (link M3U): canali Live con loghi e guida TV (EPG), "
                    "film e serie TV, download per la visione offline e player con controlli Liquid Glass.\n\n"
                    "TessyTV non fornisce canali né contenuti: riproduce solo le liste inserite dall'utente."
                ),
                "iconURL": ICON_URL,
                "tintColor": "#3DAEE9",
                "category": "entertainment",
                "versions": [],
                "appPermissions": {"entitlements": [], "privacy": {}},
            }
        ],
        "news": [],
    }


def main() -> None:
    version, build, url, size, notes = sys.argv[1:6]
    source = json.loads(SOURCE_FILE.read_text(encoding="utf-8")) if SOURCE_FILE.exists() else base_source()
    app = next(a for a in source["apps"] if a["bundleIdentifier"] == BUNDLE_ID)
    entry = {
        "version": version,
        "buildVersion": build,
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes.strip() or f"TessyTV {version}",
        "downloadURL": url,
        "size": int(size),
        "minOSVersion": "16.0",
    }
    versions = [v for v in app.get("versions", []) if v.get("version") != version]
    app["versions"] = [entry] + versions[: MAX_VERSIONS - 1]
    SOURCE_FILE.parent.mkdir(parents=True, exist_ok=True)
    SOURCE_FILE.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Sorgente aggiornata: TessyTV {version} ({build})")


if __name__ == "__main__":
    main()
