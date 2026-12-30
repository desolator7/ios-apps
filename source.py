"""Generate the SideStore source from the actual IPA before publishing."""
import json
import os
import plistlib
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZipFile

ipa = Path("HalloWelt.ipa")
with ZipFile(ipa) as archive:
    assert archive.testzip() is None
    root = "Payload/HalloWelt.app/"
    info = plistlib.loads(archive.read(root + "Info.plist"))
    assert archive.getinfo(root + info["CFBundleExecutable"]).file_size > 0
    assert info["CFBundleSupportedPlatforms"] == ["iPhoneOS"]

version = info["CFBundleShortVersionString"]
assert version == "1.0." + os.environ["GITHUB_RUN_NUMBER"]
owner, repo = os.environ["GITHUB_REPOSITORY"].split("/")
base = f"https://github.com/{owner}/{repo}/releases"
url = f"{base}/download/v{version}"
icon = f"{url}/Icon.png"
release = {
    "version": version,
    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "downloadURL": f"{url}/{ipa.name}",
    "size": ipa.stat().st_size,
    "minOSVersion": info["MinimumOSVersion"],
    "localizedDescription": "Begrüßung und Zurückwinken testen.",
}
app = {
    "name": info["CFBundleDisplayName"],
    "bundleIdentifier": info["CFBundleIdentifier"],
    "developerName": owner,
    "localizedDescription": "Tippe auf Zurückwinken und die Welt grüßt zurück.",
    "iconURL": icon,
    "tintColor": "1F2952",
    "versions": [release],
    "version": version,
    "versionDate": release["date"],
    "size": release["size"],
    "downloadURL": release["downloadURL"],
    "appPermissions": {"entitlements": [], "privacy": {}},
}
source = {
    "name": f"{owner} · iOS Apps",
    "identifier": f"io.github.{owner}.{repo}",
    "sourceURL": f"{base}/latest/download/apps.json",
    "iconURL": icon,
    "apps": [app],
    "news": [],
}
Path("apps.json").write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
