"""
digib00age — Server error log and diagnostic report (v2.14 Item 8)

One small always-on log, `server.log` in the logs folder, so a fault that can't be
reproduced on request has already left its details behind: warnings and errors from
every module, the server's own lines, and a few lifecycle lines (start-up with the
version and install type, scans starting and finishing with counts). It is rotated at
1 MB with one older copy, so it can never grow without limit.

The same module builds `diagnostics.txt`, the plain-text report that goes into the
Admin "Download logs" zip. Everything written to either goes through scrub(), which
removes secrets and replaces the user's home folder with `~`.

Nothing here sends anything anywhere: the person reads the zip and decides what to share.
"""

from __future__ import annotations

import logging
import logging.handlers
import os
import platform
import re
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

from backend import scan_logs
from backend.config import (
    _IS_DOCKER,
    _IS_FROZEN_LINUX,
    _IS_PIP_INSTALLED,
    get_config,
    tray_log_dir,
)
from backend.version import __version__

LOG_NAME = "server.log"
MAX_BYTES = 1024 * 1024  # 1 MB, and one older copy beside it
BACKUP_COUNT = 1
RECENT_LINES = 200

_FORMAT = "%(asctime)s %(levelname)-7s %(name)s: %(message)s"
_DATE_FORMAT = "%Y-%m-%d %H:%M:%S"

_started_at: float | None = None


# ---------------------------------------------------------------------------
# Scrubbing
# ---------------------------------------------------------------------------

# A config key whose value is a secret, by what its name says.
_SECRET_KEY_HINTS = ("key", "secret", "password", "hash", "salt", "token")
_HIDDEN = "<hidden>"

# `name=value` in an address, a form or a cookie header.
_PARAM = re.compile(
    r"(?i)(?<![A-Za-z0-9])(cv_session|api[_-]?key|apikey|password|passwd|token|secret)=([^&\s\"';]+)"
)
# `"name": "value"` in JSON.
_JSON_FIELD = re.compile(
    r"(?i)(\"(?:cv_session|api[_-]?key|apikey|password|passwd|token|secret|admin_password_hash|"
    r"admin_password_salt|session_secret|comicvine_api_key)\"\s*:\s*)\"[^\"]*\""
)


def _secret_values() -> list[str]:
    try:
        cfg = get_config()
    except Exception:
        return []
    found = []
    for name, value in cfg.items():
        if isinstance(value, str) and len(value) >= 6 and any(h in name.lower() for h in _SECRET_KEY_HINTS):
            found.append(value)
    # Longest first, so a value that contains another is removed whole.
    return sorted(set(found), key=len, reverse=True)


def _home_patterns() -> list[re.Pattern]:
    try:
        home = str(Path.home())
    except Exception:
        return []
    if len(home) < 4:
        return []
    forms = {home, home.replace("\\", "/"), home.replace("\\", "\\\\")}
    return [re.compile(re.escape(form), re.IGNORECASE if os.name == "nt" else 0) for form in forms]


def scrub(text: str) -> str:
    """Remove what must never reach a log or a report: any secret in config.json, a secret-looking
    parameter in an address or header, and the user's home folder (shown as ~)."""
    for value in _secret_values():
        text = text.replace(value, _HIDDEN)
    text = _PARAM.sub(lambda m: f"{m.group(1)}={_HIDDEN}", text)
    text = _JSON_FIELD.sub(lambda m: f'{m.group(1)}"{_HIDDEN}"', text)
    for pattern in _home_patterns():
        text = pattern.sub("~", text)
    return text


class _ScrubbingFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        return scrub(super().format(record))


# ---------------------------------------------------------------------------
# Where things are
# ---------------------------------------------------------------------------

def log_file() -> Path:
    return scan_logs.LOGS_DIR / LOG_NAME


def install_type() -> str:
    if _IS_DOCKER:
        return "Docker"
    if getattr(sys, "frozen", False):
        return "Windows installer" if platform.system() == "Windows" else "Linux package (.deb)"
    if _IS_FROZEN_LINUX:
        return "Linux package (.deb)"
    if _IS_PIP_INSTALLED:
        return "Linux pip install"
    return "run from source"


def rotate_if_large(path: str | os.PathLike, max_bytes: int = MAX_BYTES) -> None:
    """Keep a plain log file under a cap: past it, the file becomes `<name>.1` (replacing any older
    one). Used for the tray's two files, which nothing else trims. Skipped quietly if the file is
    in use, so a log problem never stops the app."""
    try:
        if os.path.getsize(path) > max_bytes:
            os.replace(path, f"{path}.1")
    except OSError:
        pass


# ---------------------------------------------------------------------------
# Set-up
# ---------------------------------------------------------------------------

def startup_line() -> str:
    return (
        f"Server starting: digib00age {__version__}, Python {platform.python_version()}, "
        f"{platform.platform()}, install: {install_type()}"
    )


def setup() -> None:
    """Start the server log. Safe to call twice. Never raises: a log that can't be written is
    not a reason to stop the server."""
    global _started_at
    _started_at = time.time()
    try:
        folder = scan_logs.LOGS_DIR
        folder.mkdir(parents=True, exist_ok=True)
        formatter = _ScrubbingFormatter(_FORMAT, _DATE_FORMAT)

        handler = logging.handlers.RotatingFileHandler(
            folder / LOG_NAME, maxBytes=MAX_BYTES, backupCount=BACKUP_COUNT, encoding="utf-8", delay=True
        )
        handler.setLevel(logging.INFO)
        handler.setFormatter(formatter)
        handler.set_name("digib00age-server-log")

        # Warnings and errors from everything; the server's own modules also say what they are doing.
        root = logging.getLogger()
        if root.level == logging.NOTSET or root.level > logging.WARNING:
            root.setLevel(logging.WARNING)
        logging.getLogger("backend").setLevel(logging.INFO)

        # uvicorn keeps its own handlers and does not pass records up, so its errors are attached here.
        targets = [root, logging.getLogger("uvicorn")]
        for target in targets:
            for existing in list(target.handlers):
                if existing.get_name() in ("digib00age-server-log", "digib00age-console"):
                    target.removeHandler(existing)
                    existing.close()
            target.addHandler(handler)

        # Warnings used to reach the console only (through Python's last-resort handler, which stops
        # once a handler exists), so they still do, now with a time on them.
        if sys.stderr is not None:
            console = logging.StreamHandler(sys.stderr)
            console.setLevel(logging.WARNING)
            console.setFormatter(formatter)
            console.set_name("digib00age-console")
            root.addHandler(console)

        logging.getLogger("backend.error_log").info(startup_line())
    except Exception:  # pragma: no cover - last resort
        pass


# ---------------------------------------------------------------------------
# The diagnostic report
# ---------------------------------------------------------------------------

def recent_log_lines(count: int = RECENT_LINES) -> list[str]:
    path = log_file()
    lines: list[str] = []
    for candidate in (Path(f"{path}.1"), path):
        try:
            lines.extend(candidate.read_text(encoding="utf-8", errors="replace").splitlines())
        except OSError:
            continue
    return lines[-count:]


def _yes_no(value: object) -> str:
    return "yes" if value else "no"


def build_report(db) -> str:
    """The plain-text report, read by the person before they share it: what is running, how it is
    set up (counts and non-secret settings only, never a folder path) and the last log lines."""
    from sqlalchemy import func

    from backend.models import Issue

    cfg = get_config()
    now = datetime.now(timezone.utc)
    lines = [
        "digib00age diagnostic report",
        f"Made: {now.strftime('%Y-%m-%d %H:%M:%S')} UTC",
        "",
        "== Server ==",
        f"Version: {__version__}",
        f"Install type: {install_type()}",
        f"Python: {platform.python_version()}",
        f"System: {platform.platform()}",
        f"Port: {cfg.get('reader_port', 9800)}",
    ]
    if _started_at is not None:
        started = datetime.fromtimestamp(_started_at, timezone.utc)
        hours = (time.time() - _started_at) / 3600
        lines.append(f"Started: {started.strftime('%Y-%m-%d %H:%M:%S')} UTC ({hours:.1f} hours ago)")

    lines += ["", "== Library =="]
    try:
        total = db.query(func.count(Issue.id)).filter(Issue.missing == False).scalar()  # noqa: E712
        missing = db.query(func.count(Issue.id)).filter(Issue.missing == True).scalar()  # noqa: E712
        series = (
            db.query(func.count(func.distinct(Issue.series)))
            .filter(Issue.format_group == "Series", Issue.missing == False)  # noqa: E712
            .scalar()
        )
        lines += [f"Issues: {total}", f"Series: {series}", f"Missing files: {missing}"]
    except Exception as exc:
        lines.append(f"Counts could not be read: {exc}")
    roots = cfg.get("library_roots") or ([cfg["library_root"]] if cfg.get("library_root") else [])
    lines.append(f"Library folders set: {len(roots)}")

    lines += [
        "",
        "== Settings ==",
        f"Auto scan: {cfg.get('auto_scan_frequency', 'off')}",
        f"Scan on launch: {_yes_no(cfg.get('autostart_scan', False))}",
        f"Scheduled backup: {cfg.get('backup_frequency', 'off')}",
        f"Log size limit: {cfg.get('log_size_limit_mb', 5)} MB",
        f"Admin password set: {_yes_no(cfg.get('admin_password_hash'))}",
        f"ComicVine key set: {_yes_no(cfg.get('comicvine_api_key'))}",
        f"Reader choice: {cfg.get('reader_choice', 'web')}",
        "",
        f"== Last {RECENT_LINES} lines of {LOG_NAME} ==",
    ]
    recent = recent_log_lines()
    lines += recent if recent else ["(the log is empty)"]
    lines += [
        "",
        "Not included: the list of library folders, passwords, the ComicVine key, page images.",
        "File names and paths can appear in the log lines above, because they identify a fault.",
    ]
    return scrub("\n".join(lines)) + "\n"


def tray_files() -> list[Path]:
    """The tray's files (and their one older copy each), which sit outside the logs folder."""
    folder = tray_log_dir()
    names = ("tray.log", "tray.log.1", "reader_stdout.log", "reader_stdout.log.1")
    return [p for p in (folder / n for n in names) if p.is_file()]


def scrubbed_text(path: Path) -> str:
    """A file as text with scrub() applied. The tray's files are written by the tray and the server's
    console, not through the log above, so they are cleaned on the way into the zip instead."""
    return scrub(path.read_text(encoding="utf-8", errors="replace"))
