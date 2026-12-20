"""
digib00age — Reader Server
FastAPI entry point. Runs on localhost:9800 by default (home network accessible).
All paths come from config.json — nothing is hardcoded here.
"""

import hashlib
import logging
import re
import sys
from contextlib import asynccontextmanager
from pathlib import Path

import uvicorn
from fastapi import FastAPI
from fastapi.exception_handlers import http_exception_handler
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from starlette.exceptions import HTTPException as StarletteHTTPException

# ---------------------------------------------------------------------------
# Resolve project root (one level up from backend/, i.e. src/) — everything
# under it (frontend/) is joined against this.
#
# A frozen Windows build (PyInstaller MSI install) has no src/ nesting -
# backend/frontend sit flat next to the exe - and __file__ isn't a real
# on-disk path once bundled, so base everything on sys.executable's
# directory instead. Mirrors the same branch in backend/config.py.
# ---------------------------------------------------------------------------
if getattr(sys, "frozen", False) and sys.platform == "win32":
    BACKEND_DIR = Path(sys.executable).parent.resolve() / "backend"
    PROJECT_ROOT = BACKEND_DIR.parent
else:
    BACKEND_DIR = Path(__file__).parent.resolve()
    PROJECT_ROOT = BACKEND_DIR.parent

# Add project root to path so sibling packages import cleanly
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

# ---------------------------------------------------------------------------
# Load config
# ---------------------------------------------------------------------------
# Reuse backend.config's already frozen-aware resolution (repo-root
# config.json on dev/Windows, XDG path on a frozen .deb install) instead of
# duplicating a plain "repo root / config.json" lookup here, which broke
# under a frozen Linux install — that repo root is the /opt install dir,
# which isn't writable and never has a config.json to begin with.
from backend.config import get_config, resolve_frontend_dir  # noqa: E402
from backend import error_log  # noqa: E402
from backend.version import __version__  # noqa: E402

config = get_config()

# ---------------------------------------------------------------------------
# Database initialisation
# ---------------------------------------------------------------------------
import asyncio  # noqa: E402
from sqlalchemy import text  # noqa: E402
from backend.database import init_db, SessionLocal  # noqa: E402


def _warmup_db() -> None:
    """Pre-warm the SQLite OS page cache so the first user request is instant.
    Runs in a thread pool to avoid blocking the asyncio event loop.
    """
    db = SessionLocal()
    try:
        # Reading these two tables warms every page that the home-strips
        # endpoint will need. Without this, a cold disk causes the first
        # /api/home/strips call to be very slow while subsequent calls
        # (which find the pages in OS cache) are instant.
        db.execute(text("SELECT id, series, format_group, date_added FROM issues WHERE missing = 0"))
        db.execute(text("SELECT issue_id, status FROM reading_progress"))
    except Exception:
        pass  # don't let a warm-up failure abort startup
    finally:
        db.close()


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Startup / shutdown events."""
    # First, so a fault in anything below is already on record (v2.14 Item 8).
    error_log.setup()
    init_db()
    # Run the warm-up in a thread so it doesn't block the event loop,
    # but still completes before the server accepts any connections.
    loop = asyncio.get_event_loop()
    await loop.run_in_executor(None, _warmup_db)

    from backend.scheduler import (
        auto_scan_loop,
        backup_loop,
        comicvine_drift_loop,
        maybe_scan_on_launch,
        processing_folder_loop,
        update_check_loop,
    )

    # Fire-and-forget — must not block startup waiting for a full scan.
    asyncio.create_task(maybe_scan_on_launch())
    scan_task = asyncio.create_task(auto_scan_loop())
    backup_task = asyncio.create_task(backup_loop())
    processing_folder_task = asyncio.create_task(processing_folder_loop())
    comicvine_drift_task = asyncio.create_task(comicvine_drift_loop())
    update_task = asyncio.create_task(update_check_loop())

    yield

    tasks = (scan_task, backup_task, processing_folder_task, comicvine_drift_task, update_task)
    for task in tasks:
        task.cancel()
    for task in tasks:
        try:
            await task
        except asyncio.CancelledError:
            pass

# ---------------------------------------------------------------------------
# App
# ---------------------------------------------------------------------------
app = FastAPI(
    title="digib00age",
    description="Personal comic book library server",
    version=__version__,
    lifespan=lifespan,
)

_request_log = logging.getLogger("backend.main")


@app.exception_handler(StarletteHTTPException)
async def _log_server_errors(request, exc):
    """Fifteen or so routes turn a caught error into `HTTPException(500, detail=str(exc))`, which
    used to lose the traceback. The original error is still attached to the exception being
    raised from it (`__context__`), so every 500 is logged here, once, with its traceback and
    what was asked for (v2.14 Item 8). The reply the browser gets is unchanged."""
    if exc.status_code >= 500:
        cause = exc.__context__ or exc
        _request_log.error(
            "%s %s -> %s: %s", request.method, request.url.path, exc.status_code, exc.detail,
            exc_info=(type(cause), cause, cause.__traceback__),
        )
    return await http_exception_handler(request, exc)


# Allow requests from any origin on the home network. allow_origins=["*"] combined
# with allow_credentials=True looks like the classic broken wildcard-plus-credentials
# combo, but it isn't here: Starlette's CORSMiddleware reflects the actual request
# Origin instead of a literal "*" whenever allow_credentials=True, for both preflight
# and simple responses. Verified against starlette>=0.27 (see requirements pin) —
# don't "fix" this into an explicit origin list/regex without re-checking that.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# ---------------------------------------------------------------------------
# Routers — each file owns a slice of the API
# ---------------------------------------------------------------------------
from fastapi import Depends  # noqa: E402
from backend.auth import require_admin_auth  # noqa: E402
from backend.routers import (  # noqa: E402
    library, reader, progress, admin, home, editor_basic, editor_full, admin_auth,
    rename, convert, convert_images, processing_folder, filename_sort, xml_tagging, sync, match,
    library_move,
)

app.include_router(library.router, prefix="/api")
app.include_router(reader.router,  prefix="/api")
app.include_router(progress.router, prefix="/api")
app.include_router(sync.router,    prefix="/api")  # v2.5 Item 3 — same ungated tier as progress/reader
app.include_router(match.router,   prefix="/api")  # v2.8 Item 4 — read-only, same tier
app.include_router(home.router,    prefix="/api")

# admin_auth is intentionally ungated — it's the login/status surface the gate itself depends on.
app.include_router(admin_auth.router, prefix="/api")

# Gated per ADMIN_SPEC.md §7.1: all /api/admin/* and /api/editor/* routes require auth
# once password protection is enabled (no-op when disabled, V1 behaviour unchanged).
_auth_gate = [Depends(require_admin_auth)]
app.include_router(admin.router,        prefix="/api", dependencies=_auth_gate)
app.include_router(editor_basic.router, prefix="/api", dependencies=_auth_gate)
app.include_router(editor_full.router,  prefix="/api", dependencies=_auth_gate)
app.include_router(rename.router,       prefix="/api/admin", dependencies=_auth_gate)
app.include_router(convert.router,      prefix="/api/admin", dependencies=_auth_gate)
app.include_router(convert_images.router, prefix="/api/admin", dependencies=_auth_gate)
app.include_router(processing_folder.router, prefix="/api/admin", dependencies=_auth_gate)
app.include_router(filename_sort.router,     prefix="/api/admin", dependencies=_auth_gate)
app.include_router(xml_tagging.router,       prefix="/api/admin", dependencies=_auth_gate)
app.include_router(library_move.router,      prefix="/api/admin", dependencies=_auth_gate)

# ---------------------------------------------------------------------------
# Serve frontend static files
# ---------------------------------------------------------------------------
FRONTEND_DIR = resolve_frontend_dir()
if FRONTEND_DIR.exists():
    # BUG-032: browsers apply heuristic freshness caching to responses with no
    # explicit Cache-Control, and can silently reuse a stale cached page/asset
    # on normal navigation even after the underlying file changed. no-cache
    # forces revalidation: static files still answer 304 when unchanged, and
    # pages (rebuilt per request, below) are simply sent again.
    class NoCacheStaticFiles(StaticFiles):
        def file_response(self, *args, **kwargs):
            response = super().file_response(*args, **kwargs)
            response.headers["Cache-Control"] = "no-cache"
            return response

    # Serve /static/* from frontend/
    app.mount("/static", NoCacheStaticFiles(directory=str(FRONTEND_DIR)), name="static")

    # Serve the HTML pages at their short URLs
    from fastapi.responses import HTMLResponse, Response
    from fastapi import Request

    _NO_CACHE_HEADERS = {"Cache-Control": "no-cache"}

    # The address a page asks for a script or stylesheet by also names which
    # copy of the file it means. Back loads a page from the browser's cache
    # without asking this server, so a plain address let a page from before an
    # update run scripts from after it, and draw nothing.
    _ASSET_REFERENCE = re.compile(r"""(["'])(/static/[^"'?]+\.(?:js|css))\1""")

    def _versioned_assets(text: str) -> str:
        def stamp(match):
            quote, url = match.groups()
            try:
                stat = (FRONTEND_DIR / url.removeprefix("/static/")).stat()
            except OSError:
                return match.group(0)
            return f"{quote}{url}?v={stat.st_mtime_ns:x}-{stat.st_size:x}{quote}"

        return _ASSET_REFERENCE.sub(stamp, text)

    def _page(filename: str) -> HTMLResponse:
        text = (FRONTEND_DIR / filename).read_text(encoding="utf-8")
        return HTMLResponse(_versioned_assets(text), headers=_NO_CACHE_HEADERS)

    @app.get("/", include_in_schema=False)
    async def home():
        return _page("index.html")

    @app.get("/series/{issue_id}", include_in_schema=False)
    async def series_page(issue_id: int):
        return _page("series.html")

    @app.get("/issue/{issue_id}", include_in_schema=False)
    async def issue_page(issue_id: int):
        return _page("issue.html")

    @app.get("/reader/{issue_id}", include_in_schema=False)
    async def reader_page(issue_id: int):
        return _page("reader.html")

    @app.get("/admin", include_in_schema=False)
    async def admin_page():
        return _page("admin.html")

    @app.get("/guide", include_in_schema=False)
    async def guide_page():
        return _page("guide.html")

    @app.get("/guide/installing", include_in_schema=False)
    async def guide_installing_page():
        return _page("guide-installing.html")

    @app.get("/guide/library", include_in_schema=False)
    async def guide_library_page():
        return _page("guide-library.html")

    @app.get("/guide/admin", include_in_schema=False)
    async def guide_admin_page():
        return _page("guide-admin.html")

    @app.get("/guide/editor", include_in_schema=False)
    async def guide_editor_page():
        return _page("guide-editor.html")

    @app.get("/guide/editor-basic", include_in_schema=False)
    async def guide_editor_basic_page():
        return _page("guide-editor-basic.html")

    @app.get("/guide/editor-full", include_in_schema=False)
    async def guide_editor_full_page():
        return _page("guide-editor-full.html")

    @app.get("/guide/desktop-reader", include_in_schema=False)
    async def guide_desktop_reader_page():
        return _page("guide-desktop-reader.html")

    @app.get("/guide/editor-mobile", include_in_schema=False)
    async def guide_editor_mobile_page():
        return _page("guide-editor-mobile.html")

    @app.get("/editor", include_in_schema=False)
    async def editor_full_page():
        return _page("editor_full.html")

    def _frontend_asset_version() -> str:
        # Hash of every file under frontend/ (path + size + mtime) — changes
        # whenever any served asset changes, so the substituted CACHE_NAME in
        # sw.js changes too. That's what makes the service worker's own
        # update check (a byte comparison of this route's response) notice a
        # deploy and evict its stale cache, instead of requiring a developer
        # to remember to bump a hardcoded cache version by hand.
        parts = [
            f"{path.relative_to(FRONTEND_DIR)}:{path.stat().st_mtime_ns}:{path.stat().st_size}"
            for path in sorted(FRONTEND_DIR.rglob("*"))
            if path.is_file()
        ]
        return hashlib.sha256("\n".join(parts).encode("utf-8")).hexdigest()[:12]

    # Service worker must be served from the root scope (/sw.js) so it can
    # control all pages. StaticFiles only covers /static/*, so add an explicit
    # route here. Cache-Control: no-cache so browsers always revalidate it.
    #
    # Loopback origins get a tombstone worker instead of the real one — see
    # frontend/js/pwa.js for the full finding. Short version: a service worker
    # on localhost can park the tray's --app= navigation indefinitely while
    # buying nothing (the server is on the same machine), and this route is the
    # only channel that can reach an already-hung client — on the stuck boot
    # that diagnosed this, the browser's SW update check fetched /sw.js
    # successfully while the navigation itself never dispatched at all.
    #
    # Keyed on the request's *origin* (the Host header), not on peer IP — this
    # is unrelated to the admin/editor auth gate in backend/auth.py. Someone on
    # this machine browsing to the LAN IP has a different Host than "localhost"
    # and must keep its PWA, so don't fold this into the auth gate later.
    _LOOPBACK_HOSTNAMES = {"localhost", "127.0.0.1", "::1"}

    # Deliberately constant, with no ASSET_VERSION_TOKEN substitution: the
    # browser byte-compares this script on every update check, so a version
    # that changed with the asset hash would reinstall itself forever. No fetch
    # handler at all, which lets Chromium's no-fetch-handler optimisation skip
    # service-worker startup for navigations entirely.
    _LOOPBACK_SW_SOURCE = """\
// digib00age — service worker tombstone (loopback origins only).
// Unregisters itself and drops the app-shell caches; see backend/main.py.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.map((k) => caches.delete(k))))
      .then(() => self.registration.unregister())
      .then(() => self.clients.claim())
      .catch(() => {})
  );
});
"""

    @app.get("/sw.js", include_in_schema=False)
    async def service_worker(request: Request):
        if request.url.hostname in _LOOPBACK_HOSTNAMES:
            sw_source = _LOOPBACK_SW_SOURCE
        else:
            sw_source = (FRONTEND_DIR / "sw.js").read_text(encoding="utf-8")
            sw_source = sw_source.replace("ASSET_VERSION_TOKEN", _frontend_asset_version())
            # The offline copy is matched by full address, so store the same ones.
            sw_source = _versioned_assets(sw_source)
        return Response(
            content=sw_source,
            media_type="application/javascript",
            headers={"Cache-Control": "no-cache"},
        )

# ---------------------------------------------------------------------------
# Entry point — run directly with: python backend/main.py
# ---------------------------------------------------------------------------
if __name__ == "__main__":
    port = config.get("reader_port", 9800)
    uvicorn.run(
        "backend.main:app",
        host="0.0.0.0",   # Accessible on home network
        port=port,
        reload=False,
    )
