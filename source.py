"""Update one app in the existing SideStore source from its unsigned IPA."""
import argparse
import hashlib
import json
import os
import plistlib
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZipFile


def app_entry(ipa, repository, date):
    owner, repo = repository.split("/")
    with ZipFile(ipa) as archive:
        root = f"Payload/{ipa.stem}.app/"
        info = plistlib.loads(archive.read(root + "Info.plist"))
        if (archive.testzip() is not None
                or not archive.getinfo(root + info["CFBundleExecutable"]).file_size
                or info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]
                or info["CFBundleIdentifier"] != f"io.github.{owner}.{ipa.stem}"):
            raise ValueError(f"Unexpected IPA contents: {ipa}")

    version = info["CFBundleShortVersionString"]
    base = f"https://github.com/{owner}/{repo}/releases/download"
    if ipa.name == "WanderNavi.ipa":
        tag = f"wandernavi-v{version}"
        icon = (f"https://raw.githubusercontent.com/{repository}/{tag}/"
                "WanderNavi/Assets.xcassets/AppIcon.appiconset/Icon.png")
        color = "FFC327"
        description = "Touren und Orte auf der Karte entdecken, im integrierten Planer bearbeiten, Fotos hinzufügen und GPX-Aufzeichnungen als Begehungen speichern."
    elif ipa.name == "TandoorVorrat.ipa":
        if not info.get("NSCameraUsageDescription"):
            raise ValueError("Missing camera usage description")
        tag = f"tandoor-v{version}"
        icon = (f"https://raw.githubusercontent.com/{repository}/{tag}/"
                "TandoorVorrat/Assets.xcassets/AppIcon.appiconset/Icon.png")
        color = "087B6B"
        description = "Vorräte scannen, Haltbarkeitsdaten erfassen und einzelne Packungen am richtigen Ort verwalten."
    elif ipa.name == "HalloWelt.ipa":
        if version != "1.0." + os.environ["GITHUB_RUN_NUMBER"]:
            raise ValueError("Unexpected Hallo Welt version")
        tag = f"v{version}"
        icon = f"{base}/{tag}/Icon.png"
        color = "1F2952"
        description = "Tippe auf Zurückwinken und die Welt grüßt zurück."
    else:
        raise ValueError(f"Unknown app: {ipa.name}")

    release = {
        "version": version,
        "date": date,
        "downloadURL": f"{base}/{tag}/{ipa.name}",
        "size": ipa.stat().st_size,
        "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(),
        "minOSVersion": info["MinimumOSVersion"],
        "localizedDescription": description,
    }
    return {
        "name": info.get("CFBundleDisplayName") or info["CFBundleName"],
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": owner,
        "localizedDescription": description,
        "iconURL": icon,
        "tintColor": color,
        "versions": [release],
        "version": version,
        "versionDate": date,
        "size": release["size"],
        "downloadURL": release["downloadURL"],
        "appPermissions": {
            "entitlements": [],
            "privacy": {key: value for key, value in info.items() if key.endswith("UsageDescription")},
        },
    }


def update_source(source, entry):
    apps = source["apps"]
    for index, app in enumerate(apps):
        if app["bundleIdentifier"] == entry["bundleIdentifier"]:
            apps[index] = entry
            if source.get("iconURL") == app["iconURL"]:
                source["iconURL"] = entry["iconURL"]
            return
    apps.append(entry)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--date", default=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
    args = parser.parse_args()
    path = Path("apps.json")
    source = json.loads(path.read_text(encoding="utf-8"))
    repository = os.environ["GITHUB_REPOSITORY"]
    if source["sourceURL"] != f"https://github.com/{repository}/releases/latest/download/apps.json":
        raise ValueError("Unexpected SideStore source URL")
    update_source(source, app_entry(args.ipa, repository, args.date))
    path.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
