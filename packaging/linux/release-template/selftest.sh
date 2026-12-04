# Post-install self-test for the packaged Linux release. Sourced by install.sh
# after `pip install`, and also runnable on its own to check an existing install:
#     bash selftest.sh /path/to/install-dir        (the folder holding venv/)
#
# Starts the freshly installed server on a spare local port, with a throwaway
# config/database in a temp folder (never your real library data), asks it for
# its pages, and stops it again. It exists because a dependency problem
# (BUG-073) installs "successfully" and then shows only a bare "Internal Server
# Error" in the browser; this turns that into a clear message at install time.
#
# Defines selftest_install <install-dir>; returns 0 on success, 1 on failure.
selftest_install() {
    local bin="$1/venv/bin"
    local tmp port pid ok=0 waited=0
    tmp="$(mktemp -d)"
    port="$("$bin/python3" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
    mkdir -p "$tmp/library" "$tmp/thumbnails"
    cat > "$tmp/config.json" <<CONFIG
{
  "reader_port": $port,
  "thumbnail_size": 300,
  "thumbnail_dir": "$tmp/thumbnails",
  "db_path": "$tmp/test.db",
  "library_root": "$tmp/library",
  "library_roots": ["$tmp/library"]
}
CONFIG

    echo "=== Self-test: starting the server on a spare port ==="
    DIGIB00AGE_CONFIG_PATH="$tmp/config.json" "$bin/digib00age-server" >"$tmp/server.log" 2>&1 &
    pid=$!

    # Wait up to 60s for the home page, then check two more pages.
    while [ "$waited" -lt 60 ]; do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        if "$bin/python3" - "$port" <<'PROBE' 2>"$tmp/probe.log"
import sys, urllib.request
port = sys.argv[1]
for path in ("/", "/admin", "/static/css/style.css"):
    with urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", timeout=5) as r:
        assert r.status == 200, f"{path} returned {r.status}"
PROBE
        then ok=1; break; fi
        sleep 1; waited=$((waited + 1))
    done

    # install.sh runs with `set -e`: a server that already exited must not abort here.
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true

    if [ "$ok" -eq 1 ]; then
        echo "Self-test passed: the server starts and serves its pages."
        rm -rf "$tmp"
        return 0
    fi

    echo >&2
    echo "Self-test FAILED: digib00age installed, but the server did not serve its pages." >&2
    echo "The last lines of its log:" >&2
    tail -n 20 "$tmp/server.log" | sed 's/^/    /' >&2
    echo >&2
    echo "This usually means a library version doesn't suit this system. Please send" >&2
    echo "the lines above (and the output of '$bin/pip list') when you report it." >&2
    rm -rf "$tmp"
    return 1
}

# Run directly (not sourced): selftest.sh <install-dir>
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    [ -n "${1:-}" ] || { echo "Usage: bash selftest.sh /path/to/install-dir" >&2; exit 2; }
    selftest_install "$1"
fi
