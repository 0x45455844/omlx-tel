# Shared fixture: a tmp sandbox with fake omlx / lsof / curl / engine-key on
# PATH, each recording its argv under $SANDBOX/calls. Sourced by every test.
# The real omlx.app is NEVER started by anything in this suite.

set -u

HERE=$(cd "$(dirname "$0")/.." && pwd)
CTL="$HERE/omlx-ctl"

fail() { echo "FAIL: $*" >&2; exit 1; }
ok()   { echo "ok: $*"; }

setup() {
    SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/omlx-ctl-test.XXXXXX") || fail mktemp
    export SANDBOX
    CALLS="$SANDBOX/calls"
    : > "$CALLS"

    mkdir -p "$SANDBOX/bin"

    cat > "$SANDBOX/bin/omlx" <<'EOF'
#!/bin/sh
printf 'omlx %s\n' "$*" >> "${FAKE_CALLS:?}"
exit "${FAKE_OMLX_RC:-0}"
EOF

    # lsof: prints the pid named by FAKE_LISTEN_PID ("" = nothing listens).
    cat > "$SANDBOX/bin/lsof" <<'EOF'
#!/bin/sh
printf 'lsof %s\n' "$*" >> "${FAKE_CALLS:?}"
[ -n "${FAKE_LISTEN_PID:-}" ] && echo "$FAKE_LISTEN_PID"
exit 0
EOF

    # curl: writes a body to the -o target, prints FAKE_CODE (default 200).
    # FAKE_CURL_RC=7 simulates a refused connection (curl's own exit code).
    # The body dispatches on the URL: FAKE_STATUS_BODY for /v1/models/status,
    # FAKE_LOAD_BODY for a /load POST, FAKE_BODY for everything else — a
    # single static body cannot serve the load leg's two different reads.
    cat > "$SANDBOX/bin/curl" <<'EOF'
#!/bin/sh
printf 'curl %s\n' "$*" >> "${FAKE_CALLS:?}"
out=""
prev=""
url=""
for a in "$@"; do
    [ "$prev" = "-o" ] && out=$a
    case "$a" in http://*) url=$a ;; esac
    prev=$a
done
body="${FAKE_BODY:-}"
case "$url" in
    *"/v1/models/status"*) [ -n "${FAKE_STATUS_BODY:-}" ] && body="$FAKE_STATUS_BODY" ;;
    *"/load"*) [ -n "${FAKE_LOAD_BODY:-}" ] && body="$FAKE_LOAD_BODY" ;;
esac
[ -n "$out" ] && [ -n "$body" ] && printf '%s' "$body" > "$out"
printf '%s' "${FAKE_CODE:-200}"
[ "${FAKE_CURL_RC:-0}" = 0 ] || exit "$FAKE_CURL_RC"
exit 0
EOF

    # engine-key: records, prints FAKE_KEY, exits FAKE_ENGINE_KEY_RC.
    cat > "$SANDBOX/bin/engine-key" <<'EOF'
#!/bin/sh
printf 'engine-key %s\n' "$*" >> "${FAKE_CALLS:?}"
[ -n "${FAKE_KEY:-}" ] && printf '%s\n' "$FAKE_KEY"
exit "${FAKE_ENGINE_KEY_RC:-0}"
EOF

    chmod +x "$SANDBOX/bin/"*
    ln -s "$CTL" "$SANDBOX/bin/omlx-ctl"
    export PATH="$SANDBOX/bin:$PATH"
    export FAKE_CALLS="$CALLS"
}

teardown() { [ -n "${SANDBOX:-}" ] && rm -rf "$SANDBOX"; }

recorded() { cat "$CALLS"; }