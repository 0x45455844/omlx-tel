#!/bin/sh
# Gate claim (C79): `omlx-ctl up MODEL=` brings the weights up, not just
# the server. The native start preloads only pinned models, so after the
# served-id verify, up POSTs /v1/models/{id}/load when MODEL is not
# loaded and polls /v1/models/status until loaded — the poll is the
# verdict, never the POST's rc. Already loaded skips the POST; past
# OMLX_LOAD_TIMEOUT up dies naming the cause. No engine, no weights:
# the stateful fake flips residency on the load POST (and, with
# FAKE_LOAD_FLIPS=0, never does — the deadline case).

set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(dirname -- "$here")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/omlx-load-leg.XXXXXX")
FAKE_PID=""

cleanup() {
    [ -n "$FAKE_PID" ] && kill "$FAKE_PID" 2>/dev/null
    rm -rf "$scratch"
}
trap cleanup EXIT INT TERM

fails=0
ok() { echo "  ok   — $1"; }
bad() { echo "  FAIL — $1"; fails=$((fails + 1)); }

NEMO=test-nemo
export FAKE_KEY=sk-fake-app-key

mkdir -p "$scratch/bin"

cat > "$scratch/bin/engine-key" <<'EOF'
#!/bin/sh
printf '%s\n' "$FAKE_KEY"
EOF

cat > "$scratch/bin/omlx" <<'EOF'
#!/bin/sh
printf 'omlx %s\n' "$*" >> "$FAKE_CALLS"
exit "${FAKE_OMLX_RC:-0}"
EOF
chmod +x "$scratch/bin/"*

cat > "$scratch/models-file.json" <<EOF
[{"id": "$NEMO", "window": null}, {"id": "test-glimmer", "window": null}]
EOF

export OMLX_BIN="$scratch/bin/omlx"
export ENGINE_KEY_BIN="$scratch/bin/engine-key"
export FAKE_CALLS="$scratch/calls"

start_fake() {   # honors FAKE_PRELOAD / FAKE_LOAD_FLIPS from the caller
    : > "$scratch/posts"; : > "$scratch/calls"
    FAKE_KEY="$FAKE_KEY" \
    FAKE_MODELS_FILE="$scratch/models-file.json" \
    FAKE_POSTS="$scratch/posts" \
    FAKE_PRELOAD="${FAKE_PRELOAD:-}" FAKE_LOAD_FLIPS="${FAKE_LOAD_FLIPS:-1}" \
        python3 "$repo/tests/fake_omlx_up_server.py" 0 \
        > "$scratch/fake.out" 2> "$scratch/fake.err" &
    FAKE_PID=$!
    local i
    for i in $(seq 1 50); do
        [ -s "$scratch/fake.out" ] && break
        sleep 0.1
    done
    FAKE_PORT=$(head -1 "$scratch/fake.out")
    [ -n "$FAKE_PORT" ] || { bad "fake server did not start: $(cat "$scratch/fake.err")"; exit 1; }
}

kill_fake() { [ -n "$FAKE_PID" ] && kill "$FAKE_PID" 2>/dev/null; FAKE_PID=""; FAKE_PRELOAD=""; FAKE_LOAD_FLIPS=""; }

# ---- cold start: served but unloaded -> POST load, poll to loaded ---------
start_fake
if MODEL=$NEMO OMLX_LOAD_TIMEOUT=30 "$repo/omlx-ctl" up "$FAKE_PORT" >/dev/null 2>&1; then
    grep -qx 'omlx start' "$scratch/calls" \
        && grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
        && grep -q 'GET /v1/models/status' "$scratch/posts" \
        && ok "cold up POSTs the load and polls status to loaded" \
        || bad "cold up did not start/load/poll: calls=$(cat "$scratch/calls") posts=$(cat "$scratch/posts")"
else
    bad "cold up with an unloaded MODEL failed"
fi
kill_fake

# ---- already loaded: no POST at all ---------------------------------------
FAKE_PRELOAD=$NEMO start_fake
if MODEL=$NEMO OMLX_LOAD_TIMEOUT=30 "$repo/omlx-ctl" up "$FAKE_PORT" >/dev/null 2>&1; then
    if grep -q "POST /v1/models/$NEMO/load" "$scratch/posts"; then
        bad "already-loaded up still POSTed the load"
    else
        ok "already-loaded up skips the load POST"
    fi
else
    bad "already-loaded up failed"
fi
kill_fake

# ---- deadline: POST answers 200 but residency never flips ------------------
FAKE_LOAD_FLIPS=0 start_fake
err=$(MODEL=$NEMO OMLX_LOAD_TIMEOUT=2 "$repo/omlx-ctl" up "$FAKE_PORT" 2>&1) \
    && bad "up accepted a load that never landed" || {
    grep -q "$NEMO" <<< "$err" \
        && grep -q 'still loading' <<< "$err" \
        && grep -q 'after 2s' <<< "$err" \
        && grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
        && ok "past OMLX_LOAD_TIMEOUT up dies naming the still-loading cause" \
        || bad "deadline refusal wrong: $err (posts: $(cat "$scratch/posts"))"
}
kill_fake

# ---- unserved MODEL still fails before any load ----------------------------
start_fake
err=$(MODEL=ghost OMLX_LOAD_TIMEOUT=30 "$repo/omlx-ctl" up "$FAKE_PORT" 2>&1) \
    && bad "up accepted an unserved MODEL" || {
    grep -q 'ghost' <<< "$err" \
        && ! grep -q 'POST /v1/models/.*/load' "$scratch/posts" \
        && ok "unserved MODEL fails at the verify, no load POST" \
        || bad "unserved refusal wrong: $err (posts: $(cat "$scratch/posts"))"
}
kill_fake

# ---- a non-numeric OMLX_LOAD_TIMEOUT is a call error, not a hang -----------
start_fake
err=$(MODEL=$NEMO OMLX_LOAD_TIMEOUT=abc "$repo/omlx-ctl" up "$FAKE_PORT" 2>&1) \
    && bad "up accepted a non-numeric OMLX_LOAD_TIMEOUT" || {
    grep -q 'OMLX_LOAD_TIMEOUT' <<< "$err" \
        && ok "non-numeric OMLX_LOAD_TIMEOUT fails naming the dial" \
        || bad "timeout refusal wrong: $err"
}
kill_fake

if [ "$fails" -eq 0 ]; then
    echo "load-leg.sh: all passed"
else
    echo "load-leg.sh: $fails case(s) failed"
    exit 1
fi
