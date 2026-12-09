#!/bin/bash
# Run Quod Libet from source with a proper macOS bundle identity, so that
# MPRemoteCommandCenter and media key routing work during development.
#
# Usage: ./dev-utils/macos/run.sh [quodlibet args...]
#
# How it works: NSBundle.mainBundle() uses the executable's path on disk to
# find Info.plist. By hard-linking the venv Python binary into the stub .app
# and exec'ing that link, the Python process appears to live inside the bundle,
# so macOS assigns it the bundle ID from Info.plist and rcd routes media keys
# to it.

set -e

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$(dirname "$0")/QuodLibetDev.app"
PYTHON_SRC="$REPO/.venv/bin/python"
LAUNCHER="$APP/Contents/MacOS/quodlibet-dev"

if [ ! -f "$PYTHON_SRC" ]; then
    echo "error: no venv found at $PYTHON_SRC — run 'poetry install' first" >&2
    exit 1
fi

# Framework builds (e.g. Homebrew's Python) ship bin/python as a stub that
# re-execs Resources/Python.app, which would replace our bundle identity with
# org.python.python. Copy the real interpreter binary in that case.
PYTHON_REAL=$("$PYTHON_SRC" -c "import os, sys; p = os.path.join(sys.base_prefix, 'Resources/Python.app/Contents/MacOS/Python'); print(p if os.path.exists(p) else '')")
PYTHON_REAL="${PYTHON_REAL:-$PYTHON_SRC}"

# Copy the venv Python into the .app so _NSGetExecutablePath returns a path
# inside the bundle. Symlinks don't work (macOS resolves them). Hard links
# don't work across filesystems, so copy and skip if already up to date.
if [ ! -f "$LAUNCHER" ] || ! cmp -s "$PYTHON_REAL" "$LAUNCHER"; then
    cp -f "$PYTHON_REAL" "$LAUNCHER"
fi

# Some terminals (e.g. Ghostty) set XDG_DATA_DIRS without Homebrew's share
# dir, hiding its hicolor icon theme and GSettings schemas from GTK. Append
# rather than prepend so other environments (e.g. a Nix shell) keep priority;
# if it's unset, Homebrew's GLib already includes its own share dir.
if [ -n "${XDG_DATA_DIRS:-}" ] && command -v brew >/dev/null 2>&1; then
    BREW_SHARE="$(brew --prefix)/share"
    case ":$XDG_DATA_DIRS:" in
    *":$BREW_SHARE:"*) ;;
    *) export XDG_DATA_DIRS="$XDG_DATA_DIRS:$BREW_SHARE" ;;
    esac
fi

# Typelibs may reference libraries by bare name (e.g. Homebrew's do), which
# only resolve if the interpreter's rpaths cover them. Otherwise GI fails with
# an opaque AssertionError, so check up front and explain.
if ! GI_ERROR=$("$PYTHON_SRC" -c "import gi; gi.require_version('GLib', '2.0'); from gi.repository import GLib" 2>&1); then
    echo "$GI_ERROR" | tail -n 3 >&2
    echo "error: PyGObject can't load GLib with $("$PYTHON_SRC" -c 'import sys; print(sys.base_prefix)')" >&2
    if command -v brew >/dev/null 2>&1; then
        echo "hint: with Homebrew, create the venv using Homebrew's Python, e.g." >&2
        echo "      poetry env use \"\$(brew --prefix)/bin/python3.X\"  (or: uv sync --python ...)" >&2
    fi
    exit 1
fi

PYTHON_VERSION=$("$PYTHON_SRC" -c "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')")
export PYTHONPATH="$REPO/.venv/lib/python${PYTHON_VERSION}/site-packages${PYTHONPATH:+:$PYTHONPATH}"

exec "$LAUNCHER" "$REPO/quodlibet.py" "$@"
