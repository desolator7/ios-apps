"""Require an explicit Android counterpart for each iPhone regression test."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def names(root, extension, expression):
    return {match for file in (ROOT / root).rglob("*." + extension)
            for match in re.findall(expression, file.read_text())}


swift = names("WanderNavi/Tests", "swift", r"\bfunc (test\w+)\s*\(")
kotlin = names("WanderNaviAndroid/app/src", "kt", r"@Test\s+fun (\w+)\s*\(")
links = {}
for row in (ROOT / "tests/parity.tsv").read_text().splitlines():
    original, counterpart = row.split("\t")
    if original in links or counterpart not in kotlin:
        raise SystemExit(f"Duplicate or invalid test pair: {row}")
    links[original] = counterpart
if not swift or set(links) != swift:
    raise SystemExit(f"Reconcile iPhone tests in tests/parity.tsv: {sorted(swift ^ set(links))}")
print(f"Verified {len(links)} iPhone test references across {len(kotlin)} Android tests")
