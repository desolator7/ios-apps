"""Import only the two public hostnames from a local WanderNavi deployment."""
import argparse
import os
from pathlib import Path
import re
from urllib.parse import urlsplit


def host(value, issuer=False):
    parsed = urlsplit(value)
    if (parsed.scheme != "https" or not re.fullmatch(r"[a-zA-Z0-9.-]+(:[0-9]+)?", parsed.netloc)
            or parsed.query or parsed.fragment or parsed.port == 0
            or not issuer and parsed.path not in ("", "/")):
        raise ValueError("Ungültige HTTPS-Adresse")
    return parsed.netloc


def configuration(source):
    settings = {}
    for line in source:
        key, _, value = line.partition("=")
        key = key.strip()
        if key in {"ORIGIN", "AUTH_MODE", "OIDC_ISSUER"}:
            settings[key] = value.strip().strip("\"'")
    origin = host(settings.get("ORIGIN", ""))
    auth = host(settings.get("OIDC_ISSUER", ""), issuer=True) if settings.get("AUTH_MODE") == "oidc" else ""
    return f"WANDER_ORIGIN = {origin}\nWANDER_AUTHENTIK = {auth}\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("env", type=Path)
    args = parser.parse_args()
    with args.env.open() as source:
        data = configuration(source)
    target = Path(__file__).resolve().parents[1] / "Private.xcconfig"
    with target.open("x", opener=lambda path, flags: os.open(path, flags, 0o600)) as output:
        output.write(data)
    print("Private.xcconfig für den nächsten lokalen Xcode-Build angelegt.")
