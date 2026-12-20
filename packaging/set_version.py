"""Copies the one version number (src/backend/version.py) into every file that carries its own.

    python packaging/set_version.py            write them
    python packaging/set_version.py --check    say which differ, change nothing (exit 1 if any)

With DIGIB00AGE_RELEASE_TAG set (e.g. v1.2.0; the build workflows set it), --check also fails if the
tag doesn't match the version and CHANNEL.

A release or development number is changed in src/backend/version.py only. The tablet's `+N` build
counter (pubspec.yaml) is Android's own count and is left alone.
"""

from __future__ import annotations

import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def current() -> str:
    text = (ROOT / "src/backend/version.py").read_text(encoding="utf-8")
    match = re.search(r'^__version__ = "(\d+\.\d+\.\d+)"$', text, re.M)
    if not match:
        raise SystemExit("src/backend/version.py: no __version__ = \"X.Y.Z\" line")
    return match.group(1)


def channel() -> str:
    text = (ROOT / "src/backend/version.py").read_text(encoding="utf-8")
    match = re.search(r'^CHANNEL = "(beta|final)"$', text, re.M)
    if not match:
        raise SystemExit('src/backend/version.py: no CHANNEL = "beta" or "final" line')
    return match.group(1)


def tag_problems(tag: str, version: str, chan: str) -> list[str]:
    """What is wrong with building `tag` from a tree that says `version` and `chan`."""
    m = re.fullmatch(r"v(\d+)\.(\d+)(?:\.(\d+))?(-.+)?", tag)
    if not m:
        return [f"unreadable release tag {tag!r}"]
    problems = []
    if f"{m[1]}.{m[2]}.{m[3] or 0}" != version:
        problems.append(f"tag {tag} but version.py says {version}")
    if chan != ("beta" if m[4] else "final"):
        problems.append(f"tag {tag} but CHANNEL is {chan!r}")
    return problems


# (file, pattern with the number in group 2, what replaces it, how many matches to change)
def targets(v: str) -> list[tuple[str, str, str, int]]:
    num = r"\d+\.\d+\.\d+"
    return [
        ("pyproject.toml", rf'(^version = ")({num})(")', v, 1),
        ("packaging/windows/installer.wxs", rf'(\bVersion=")({num}\.0)(")', f"{v}.0", 1),
        ("src/chrome-extension/manifest.json", rf'(^  "version": ")({num})(")', v, 1),
        ("src/flutter_app/pubspec.yaml", rf"(^version: )({num})(\+\d+)(?=\r?$)", v, 1),
        ("src/flutter_app/lib/services/app_version.dart", rf"(^const String appVersion = ')({num})(';)", v, 1),
        ("src/reader_launcher/package.json", rf'(^  "version": ")({num})(")', v, 1),
        ("src/desktop_reader/package.json", rf'(^  "version": ")({num})(")', v, 1),
        # The lock file names the package twice: at the top, and as the root entry under "packages".
        ("src/reader_launcher/package-lock.json", rf'(^  "version": ")({num})(")', v, 1),
        ("src/reader_launcher/package-lock.json", rf'(^    "": \{{\n      "name": "[^"]+",\n      "version": ")({num})(")', v, 1),
        ("src/desktop_reader/package-lock.json", rf'(^  "version": ")({num})(")', v, 1),
        ("src/desktop_reader/package-lock.json", rf'(^    "": \{{\n      "name": "[^"]+",\n      "version": ")({num})(")', v, 1),
    ]


def run(write: bool) -> list[str]:
    v = current()
    differing: list[str] = []
    for rel, pattern, new, count in targets(v):
        path = ROOT / rel
        text = path.read_bytes().decode("utf-8")
        # `\n` in the patterns must also match a CRLF file.
        flexible = pattern.replace(r"\n", r"\r?\n")
        regex = re.compile(flexible, re.M)
        found = regex.search(text)
        if not found:
            differing.append(f"{rel}: no version line found")
            continue
        if found.group(2) == new:
            continue
        differing.append(f"{rel}: {found.group(2)} (should be {new})")
        if write:
            text = regex.sub(lambda m: m.group(1) + new + m.group(3), text, count=count)
            path.write_bytes(text.encode("utf-8"))
    return differing


if __name__ == "__main__":
    check = "--check" in sys.argv[1:]
    problems = run(write=not check)
    if check:
        tag = os.environ.get("DIGIB00AGE_RELEASE_TAG")
        if tag and tag != "none":
            problems += tag_problems(tag, current(), channel())
        for line in problems:
            print(line)
        sys.exit(1 if problems else 0)
    print(f"version {current()}" + ("; changed: " + "; ".join(problems) if problems else "; already everywhere"))
