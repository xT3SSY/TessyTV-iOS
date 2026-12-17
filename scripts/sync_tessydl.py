#!/usr/bin/env python3
"""Aggiunge/aggiorna TessyDL (TessyDownloader) nella sorgente AltStore/SideStore di TessyTV.

Legge le Release pubbliche di xT3SSY/TessyDownloader-iOS (ognuna contiene TessyDownloader.ipa)
e riscrive la voce dell'app in altstore/source.json. Le altre app (TessyTV) restano intatte.
Esce con codice 0 anche se non cambia nulla; il workflow fa il commit solo se il file è cambiato.
"""
import json
import os
import urllib.request
from pathlib import Path

REPO = "xT3SSY/TessyDownloader-iOS"
RAW = f"https://raw.githubusercontent.com/{REPO}/main"
SOURCE_FILE = Path(__file__).resolve().parent.parent / "altstore" / "source.json"
BUNDLE_ID = "com.mattia.tessydownloader.ios"
ASSET = "TessyDownloader.ipa"
MAX_VERSIONS = 10


def releases() -> list:
    req = urllib.request.Request(
        f"https://api.github.com/repos/{REPO}/releases?per_page=30",
        headers={"Accept": "application/vnd.github+json", "User-Agent": "tessy-altstore-sync"},
    )
    token = os.environ.get("GITHUB_TOKEN")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def app_entry(versions: list) -> dict:
    return {
        "name": "TessyDL",
        "bundleIdentifier": BUNDLE_ID,
        "developerName": "xT3SSY",
        "subtitle": "Scarica foto e video dai social, senza pubblicità",
        "localizedDescription": (
            "Incolla il link di un post, reel o video (Instagram, TikTok, X, YouTube, Facebook, "
            "Pinterest e molti altri) e TessyDL scarica foto e video con l'audio, pronti per il rullino.\n\n"
            "Post con più foto: scegli cosa tenere. Funziona senza PC: i motori yt-dlp e gallery-dl "
            "sono dentro l'app e si aggiornano dalle Impostazioni."
        ),
        "iconURL": f"{RAW}/Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
        "tintColor": "#F5A640",
        "category": "utilities",
        "versions": versions,
        "appPermissions": {"entitlements": [], "privacy": {
            "NSPhotoLibraryAddUsageDescription": "Per salvare in Foto le immagini e i video scaricati."
        }},
    }


def main() -> None:
    versions = []
    for rel in releases():
        if rel.get("draft") or rel.get("prerelease"):
            continue
        asset = next((a for a in rel.get("assets", []) if a.get("name") == ASSET), None)
        if not asset:
            continue
        version = rel["tag_name"].lstrip("v")
        versions.append({
            "version": version,
            "buildVersion": version.split(".")[-1],
            "date": rel.get("published_at") or rel.get("created_at"),
            "localizedDescription": (rel.get("body") or "").strip().splitlines()[0] if (rel.get("body") or "").strip() else f"TessyDL {version}",
            "downloadURL": asset["browser_download_url"],
            "size": asset["size"],
            "minOSVersion": "16.0",
        })
        if len(versions) >= MAX_VERSIONS:
            break
    if not versions:
        print("Nessuna Release di TessyDL trovata: nulla da fare.")
        return

    source = json.loads(SOURCE_FILE.read_text(encoding="utf-8"))
    entry = app_entry(versions)
    apps = source.setdefault("apps", [])
    for i, a in enumerate(apps):
        if a.get("bundleIdentifier") == BUNDLE_ID:
            apps[i] = entry
            break
    else:
        apps.append(entry)
    source["name"] = "TessySource"
    source["iconURL"] = "https://raw.githubusercontent.com/xT3SSY/TessyTV-iOS/main/altstore/icon.png"
    source["subtitle"] = "Le app di Tessy per iPhone"
    source["description"] = "Sorgente di TessyTV e TessyDL per AltStore e SideStore."

    new = json.dumps(source, indent=2, ensure_ascii=False) + "\n"
    if new != SOURCE_FILE.read_text(encoding="utf-8"):
        SOURCE_FILE.write_text(new, encoding="utf-8")
        print(f"Sorgente aggiornata: TessyDL {versions[0]['version']}")
    else:
        print(f"Già aggiornata: TessyDL {versions[0]['version']}")


if __name__ == "__main__":
    main()
