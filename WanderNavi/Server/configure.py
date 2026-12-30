"""Import the public host name of a local WanderNavi deployment."""
import argparse
import os
from pathlib import Path
import re
from urllib.parse import urlsplit


def host(value):
    parsed = urlsplit(value)
    if (parsed.scheme != "https" or not re.fullmatch(r"[a-zA-Z0-9.-]+(:[0-9]+)?", parsed.netloc)
            or parsed.query or parsed.fragment or parsed.port == 0
            or parsed.path not in ("", "/")):
        raise ValueError("Ungültige HTTPS-Adresse")
    return parsed.netloc


def configuration(source):
    for line in source:
        key, _, value = line.partition("=")
        if key.strip() == "ORIGIN":
            origin = host(value.strip().strip("\"'"))
            return f"WANDER_ORIGIN = {origin}\n"
    raise ValueError("Die Hauptadresse ORIGIN fehlt.")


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
