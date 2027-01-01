"""The update check (v2.14 Item 12, ADMIN_SPEC.md "Updates").

Asks GitHub for the public release list of the project and works out the newest version of each part
(the server, the Android app) that this install should be told about. It only ever *tells*: nothing is
downloaded or installed. Off unless the person presses Check now or switches on the daily check.

What GitHub sees is an ordinary request from this server's address: no version, library detail or
identifier is sent. The trimmed release list is kept in config.json so the readers can be answered from
it without another request (v2.14 Item 13).
"""

from __future__ import annotations

import logging
import re
from datetime import datetime, timezone
from typing import Any, NamedTuple

import requests

from backend import error_log
from backend.config import get_config, save_config
from backend.version import CHANNEL, __version__

logger = logging.getLogger(__name__)

RELEASES_URL = "https://api.github.com/repos/quixline/digib00age/releases?per_page=30"
TIMEOUT_SECONDS = 10
CHECK_EVERY_SECONDS = 86400

# Which release carries which part: a release counts for a part when it has an asset whose name ends with
# one of these. (The Docker image is pushed before the release, so Docker follows the server's answer.)
PART_ASSETS = {
    "server": ("-setup.msi", "-linux-install.zip"),
    "android": ("-android.zip",),
}
# The Desktop Reader's installers are named digib00age-reader-setup-<v>.exe and digib00age-reader-<v>.deb
# (src/desktop_reader/package.json), so the prefix tells them from the server's own .msi and zips.
_READER_PREFIX = "digib00age-reader-"
_READER_SUFFIXES = (".exe", ".deb")


def carries(asset: str, part: str) -> bool:
    if part == "desktop_reader":
        return asset.startswith(_READER_PREFIX) and asset.endswith(_READER_SUFFIXES)
    return asset.endswith(PART_ASSETS[part])


class Version(NamedTuple):
    major: int
    minor: int
    patch: int
    beta: bool

    @property
    def number(self) -> str:
        return f"{self.major}.{self.minor}.{self.patch}"

    @property
    def sort_key(self) -> tuple[int, int, int, int]:
        # A beta is older than the final of the same number.
        return (self.major, self.minor, self.patch, 0 if self.beta else 1)


_TAG = re.compile(r"^v?(\d+)\.?(\d+)?(?:\.(\d+))?(?:-(.+))?$")


def parse_tag(tag: str, prerelease: bool = False) -> Version | None:
    """`v1.1-beta` is 1.1.0 beta; `v1.2.0` is 1.2.0 final, unless GitHub marks it a pre-release."""
    m = _TAG.match((tag or "").strip())
    if not m:
        return None
    major, minor, patch, label = m.groups()
    return Version(int(major), int(minor or 0), int(patch or 0), bool(label) or prerelease)


def installed() -> Version:
    parts = [int(x) for x in __version__.split(".")]
    parts += [0] * (3 - len(parts))
    return Version(parts[0], parts[1], parts[2], CHANNEL == "beta")


def _trim(release: dict) -> dict:
    return {
        "tag": release.get("tag_name", ""),
        "prerelease": bool(release.get("prerelease")),
        "published": (release.get("published_at") or "")[:10],
        "url": release.get("html_url", ""),
        "assets": [a.get("name", "") for a in release.get("assets", []) if a.get("name")],
    }


def newest_for(releases: list[dict], part: str, channel: str | None = None) -> dict | None:
    """The newest release carrying [part], skipping betas unless [channel] (this build's, by default) is "beta"."""
    channel = channel or CHANNEL
    best: tuple[tuple, dict, Version] | None = None
    for r in releases:
        v = parse_tag(r.get("tag", ""), r.get("prerelease", False))
        if v is None or (v.beta and channel != "beta"):
            continue
        if not any(carries(a, part) for a in r.get("assets", [])):
            continue
        if best is None or v.sort_key > best[0]:
            best = (v.sort_key, r, v)
    return best[1] if best else None


# ---------------------------------------------------------------------------
# Asking GitHub
# ---------------------------------------------------------------------------

def _now() -> datetime:
    return datetime.now(timezone.utc)


def _stamp(when: datetime) -> str:
    return when.isoformat(timespec="seconds")


def _stored() -> dict[str, Any]:
    return dict(get_config().get("update_check") or {})


def check_now() -> dict:
    """Ask GitHub, remember the answer, and return the new status. A failure keeps the last answer and says
    what went wrong in words for the person; it never raises."""
    store = _stored()
    store["attempted_at"] = _stamp(_now())
    try:
        resp = requests.get(
            RELEASES_URL,
            headers={"Accept": "application/vnd.github+json", "User-Agent": "digib00age-update-check"},
            timeout=TIMEOUT_SECONDS,
        )
        if resp.status_code in (403, 429):
            raise _CheckFailed("GitHub is limiting requests from this address. Try again later.")
        if resp.status_code != 200:
            raise _CheckFailed(f"GitHub answered with an error ({resp.status_code}).")
        data = resp.json()
        if not isinstance(data, list):
            raise _CheckFailed("GitHub's answer wasn't a list of releases.")
        store["releases"] = [_trim(r) for r in data if not r.get("draft")]
        store["checked_at"] = store["attempted_at"]
        store["error"] = None
        logger.info("Update check: %d releases", len(store["releases"]))
    except _CheckFailed as failure:
        store["error"] = str(failure)
        logger.warning("Update check: %s", failure)
    except requests.RequestException as exc:
        store["error"] = "Couldn't reach GitHub. Check this server's internet connection and try again."
        logger.warning("Update check: couldn't reach GitHub: %s", type(exc).__name__)
    except ValueError:
        store["error"] = "GitHub's answer couldn't be read."
        logger.warning("Update check: the answer wasn't JSON")
    save_config({"update_check": store})
    return status()


class _CheckFailed(Exception):
    pass


# ---------------------------------------------------------------------------
# What Admin shows
# ---------------------------------------------------------------------------

def _steps(kind: str, release: dict) -> list[str]:
    asset = next((a for a in release["assets"] if carries(a, "server")), None)
    backup = "Back up the database first (the Backup Database button above)."
    if kind == "Windows installer":
        pick = next((a for a in release["assets"] if a.endswith("-setup.msi")), asset)
        return [backup, f"Download {pick} from the release page.",
                "Close digib00age from the tray, then run the installer over the existing install. "
                "Your library and settings are kept."]
    if kind == "Docker":
        # The compose file we ship is pinned to one version, so a pull alone would fetch the old one again.
        return [backup, "Open your docker-compose.yml and change the version at the end of the image line, so it reads: "
                f"image: ghcr.io/quixline/digib00age:{release['tag']}",
                "In the same folder, run: docker compose pull",
                "Then run: docker compose up -d. Your library and settings live in the folders you "
                "mounted, so they are kept."]
    if kind == "Linux package (.deb)":
        pick = next((a for a in release["assets"] if a.endswith("-linux-install.zip")), asset)
        return [backup, f"Download {pick} from the release page and unzip it.",
                "Run its install.sh the way you did the first time. Your library and settings are kept."]
    return [backup, "Download the new release from the release page and update the way you installed this one."]


def status() -> dict:
    """Everything the Updates window and the notice need, in one answer."""
    store = _stored()
    me = installed()
    out: dict[str, Any] = {
        "installed": {"version": me.number, "channel": CHANNEL},
        "install_type": error_log.install_type(),
        "auto": bool(get_config().get("update_check_auto", False)),
        "checked_at": store.get("checked_at"),
        "error": store.get("error"),
        "newest": None,
        "available": False,
        "show_notice": False,
        "steps": [],
        "android": None,
        "desktop_reader": None,
    }
    releases = store.get("releases") or []
    best = newest_for(releases, "server")
    if best:
        v = parse_tag(best["tag"], best["prerelease"])
        out["newest"] = {"version": v.number, "channel": "beta" if v.beta else "final", "tag": best["tag"],
                         "url": best["url"], "published": best["published"]}
        out["available"] = v.sort_key > me.sort_key
        if out["available"]:
            dismissed = get_config().get("update_dismissed")
            gone = parse_tag(dismissed or "") if dismissed else None
            out["show_notice"] = gone is None or v.sort_key > gone.sort_key
            out["steps"] = _steps(out["install_type"], best)
    out["android"] = _newest_of(releases, "android")
    out["desktop_reader"] = _newest_of(releases, "desktop_reader")
    return out


def _newest_of(releases: list[dict], part: str) -> dict | None:
    best = newest_for(releases, part)
    if not best:
        return None
    v = parse_tag(best["tag"], best["prerelease"])
    return {"version": v.number, "url": best["url"]}


def for_readers() -> dict:
    """What the tablet and the Desktop Reader are told when they ask their own server (v2.14 Item 13): the newest
    version of each part, from the answer already kept. Asking never contacts GitHub; until the server has been
    checked (Check now, or the daily check) every part is null and the readers say nothing."""
    releases = _stored().get("releases") or []
    return {part: _newest_of(releases, part) for part in ("server", "android", "desktop_reader")}


def set_auto(on: bool) -> dict:
    save_config({"update_check_auto": bool(on)})
    return status()


def dismiss() -> dict:
    """"Not now": hide the notice until a newer version than this one is out."""
    newest = status()["newest"]
    if newest:
        save_config({"update_dismissed": newest["version"] + ("-beta" if newest["channel"] == "beta" else "")})
    return status()


def due(now: datetime | None = None) -> bool:
    """True when the daily check is on and a day has passed since the last attempt (success or not)."""
    if not get_config().get("update_check_auto", False):
        return False
    last = _stored().get("attempted_at")
    if not last:
        return True
    try:
        then = datetime.fromisoformat(last)
    except ValueError:
        return True
    return ((now or _now()) - then).total_seconds() >= CHECK_EVERY_SECONDS
