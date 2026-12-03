#!/usr/bin/env python3
"""Verify every tr('...') key in lib/ has an entry in lib/en.dart."""
import re, sys, pathlib
lib = pathlib.Path(__file__).resolve().parent.parent / "lib"
en = (lib / "en.dart").read_text(encoding="utf-8")
have = set(re.findall(r"'((?:[^'\\]|\\.)*)'\s*:", en)) | set(re.findall(r'"((?:[^"\\]|\\.)*)"\s*:', en))
pat = re.compile(r"""\btr\(\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")""")
missing = {}
for f in lib.rglob("*.dart"):
    if f.name == "en.dart": continue
    for m in pat.finditer(f.read_text(encoding="utf-8")):
        k = m.group(1) or m.group(2)
        if k not in have: missing.setdefault(k, f.name)
for k, f in missing.items(): print(f"MISSING in en.dart ({f}): {k}")
print("i18n OK" if not missing else f"{len(missing)} missing")
sys.exit(1 if missing else 0)
