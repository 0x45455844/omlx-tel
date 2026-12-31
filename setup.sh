#!/bin/sh
# setup.sh — link the omlx-tel scripts into $PIBAR_CTL (default
# ~/.local/bin) on an Apple silicon Mac, then print the next step.
#
# Link-only: the engine is never installed or downloaded by this repo. It
# owns its own store ($OMLX_BASE_PATH, then the app's bootstrap file, then
# ~/.omlx), and the trio reads it — install the engine first (the app, or a
# pip install), however this box got it.
#
# Idempotent: re-run after a `git pull` to refresh the links.

set -eu

die() { echo "setup.sh: $*" >&2; exit 1; }

# --- 0. Sanity ----------------------------------------------------------------
[ "$(uname -s)" = "Darwin" ] || die "this is for macOS"
[ "$(uname -m)" = "arm64" ] || die "expected arm64 (got $(uname -m))"
command -v python3 >/dev/null 2>&1 || die "python3 not found in PATH"

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# The one key-command home: $PIBAR_CTL when the box sets it, ~/.local/bin
# otherwise — the same directory pibar resolves ctls from.
bin_dir="${PIBAR_CTL:-$HOME/.local/bin}"

# --- 1. Scripts ----------------------------------------------------------------
# A SYMLINK, not a copy: the scripts resolve their own directory for
# models.list and the sibling omlx-ctl — a copy would orphan both beside
# $bin_dir, where neither lives. `ln -sfn` replaces a stale link (or a stray
# copy) instead of failing on it, so a re-run is a plain update.
mkdir -p "$bin_dir"
for script in omlx-up omlx-ctl omlx-tel; do
    [ -f "$here/$script" ] || die "missing $here/$script"
    chmod +x "$here/$script"
    ln -sfn "$here/$script" "$bin_dir/$script"
    echo "setup.sh: linked $bin_dir/$script -> $here/$script"
done

# --- 2. PATH and next steps ------------------------------------------------------
case ":$PATH:" in
    *":$bin_dir:"*) ;;
    *) echo "setup.sh: NOTE — $bin_dir is not on PATH; add:"
       echo "    export PATH=\"$bin_dir:\$PATH\"" ;;
esac

cat <<EOF

setup.sh: done. Next:
  omlx-up                    # on a terminal: the menu from models.list
  omlx-ctl status            # the server's READY / loading / not running
  omlx-tel                   # live dashboard

The engine itself is box-owned (the app, or a pip install) — this script
links the trio only. The per-box menu: copy models.list.example to
models.list (gitignored) and edit — hardware differs per box.
EOF
