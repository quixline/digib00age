#!/bin/bash
# Generates the "tested versions" file (a pip constraints file) for the Python
# this machine runs, so install.sh and the Docker build install the same
# dependency versions we tested instead of whatever PyPI has newest that day
# (BUG-073: an untouched transitive dependency, opentelemetry-api, shipped a
# release that broke fastapi and every request returned 500).
#
# Run it INSIDE the environment you are generating for - the versions pip picks
# depend on the Python version (and the files are named by it):
#   Ubuntu 26.04 / Python 3.14 : run natively (WSL Ubuntu is fine)
#   Ubuntu 24.04 / Python 3.12 : run in an ubuntu:24.04 container, which is also
#                                the Docker image's base. From the repo root:
#     docker run --rm -v "$PWD":/src -w /src ubuntu:24.04 bash -c \
#       'apt-get update -qq && apt-get install -y -qq python3 python3-venv python3-dev build-essential >/dev/null && packaging/linux/make_constraints.sh --test'
#
# What it does:
#   1. Copies the repo (minus dev/, .git, venvs, the Flutter app) to a scratch
#      folder, builds the sdist the same way the release does, and installs it
#      into a clean venv with NO constraints (newest versions allowed by
#      pyproject.toml's caps).
#   2. Freezes that venv into packaging/constraints/constraints-pyX.Y.txt.
#   3. With --test: installs the sdist again WITH that file plus pytest/httpx and
#      runs dev/tests. (dev/ is gitignored, so this only works from the working
#      copy that has it.) The install-time self-test in release-template/
#      selftest.sh is the other half of "tested".
#
# Regenerate before every release, and whenever pyproject.toml's dependencies
# change. Commit the resulting files.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="$REPO_ROOT/packaging/constraints"
RUN_TESTS=0
[ "${1:-}" = "--test" ] && RUN_TESTS=1

PYTAG="$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
OUT_FILE="$OUT_DIR/constraints-py$PYTAG.txt"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "=== Python $PYTAG: copy source ==="
mkdir -p "$WORK/src-copy" "$OUT_DIR"
(cd "$REPO_ROOT" && tar \
    --exclude=./dev --exclude=./.git --exclude=./venv --exclude=./.venv \
    --exclude=./src/flutter_app --exclude=./dist --exclude=./build \
    --exclude='*.egg-info' --exclude=__pycache__ -cf - .) | tar -xf - -C "$WORK/src-copy"

echo "=== Build sdist ==="
python3 -m venv "$WORK/build-venv"
"$WORK/build-venv/bin/pip" install -q --upgrade pip setuptools wheel
mkdir -p "$WORK/sdist"
(cd "$WORK/src-copy" && "$WORK/build-venv/bin/python" -c \
    "import setuptools.build_meta as b; print(b.build_sdist('$WORK/sdist'))")
SDIST="$(ls "$WORK"/sdist/digib00age-*.tar.gz | head -n1)"

echo "=== Install newest allowed versions into a clean venv ==="
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install -q --upgrade pip wheel
"$WORK/venv/bin/pip" install -q "$SDIST"

{
    echo "# Tested dependency versions for digib00age on Python $PYTAG (pip constraints file)."
    echo "# Generated $(date -u +%Y-%m-%d) by packaging/linux/make_constraints.sh from $(basename "$SDIST")."
    echo "# Used as: pip install -c <this file> digib00age-*.tar.gz  (install.sh, Docker build)."
    echo "# Do not edit by hand - regenerate with the script."
    "$WORK/venv/bin/pip" freeze --exclude digib00age
} > "$OUT_FILE"
echo "Wrote $OUT_FILE ($(grep -vc '^#' "$OUT_FILE") pinned packages)"

if [ "$RUN_TESTS" -eq 1 ]; then
    echo "=== Test: install WITH the constraints file, run dev/tests ==="
    if [ ! -d "$REPO_ROOT/dev/tests" ]; then
        echo "dev/tests not found in $REPO_ROOT - skipping." >&2
        exit 0
    fi
    python3 -m venv "$WORK/test-venv"
    "$WORK/test-venv/bin/pip" install -q --upgrade pip wheel
    "$WORK/test-venv/bin/pip" install -q -c "$OUT_FILE" "$SDIST" pytest httpx
    # Tests import the working copy's src/ (conftest.py puts it on sys.path) but
    # resolve third-party packages from this venv - exactly what we want to check.
    (cd "$REPO_ROOT" && PYTHONDONTWRITEBYTECODE=1 "$WORK/test-venv/bin/python" -m pytest dev/tests -q -p no:cacheprovider)
fi
