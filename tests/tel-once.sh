#!/bin/sh
# tests/tel-once.sh — the dashboard gate: omlx-tel --once renders the up path
# from the server's own routes (residency, the window served, the sampling the
# settings store carries, the ledger's per-model numbers) and the common schema
# block; renders the down path from the engine's ledger when nothing listens;
# refuses a key that is not the server's; dumps raw JSON on --json; and reads
# its port from settings.json when none is given. The fake server checks the
# Bearer key exactly the way the engine does — a caller that stopped sending it
# fails here. No engine, no weights, no real ~/.omlx: the sandbox is the box.

set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(dirname -- "$here")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/omlx-tel-test.XXXXXX")
FAKE_PID=""

cleanup() {
    [ -n "$FAKE_PID" ] && kill "$FAKE_PID" 2>/dev/null
    rm -rf "$scratch"
}
trap cleanup EXIT INT TERM

fails=0
ok() { echo "  ok   — $1"; }
bad() { echo "  FAIL — $1"; fails=$((fails + 1)); }

NEMO=Concise-NemoChonk-Nano-95B-A7B-Derisked-MLX-oQ4e-mtp
GLIMMER=Muse-Glimmer-1.5-30B-Uncensored-oQ8e

# ---- the sandbox: a fake box (OMLX_BASE_PATH) and a fake pi (agent dir) -----
mkdir -p "$scratch/bin" "$scratch/base" "$scratch/agent"

cat > "$scratch/bin/engine-key" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$KEY_CALLS"
printf '%s\n' "$FAKE_KEY"
EOF
chmod +x "$scratch/bin/engine-key"

cp "$repo/fixtures/omlx_stats.json" "$scratch/base/stats.json"
cat > "$scratch/base/model_settings.json" <<EOF
{"models": {
  "$NEMO": {"temperature": 1.0, "top_p": 1.0, "mtp_enabled": true, "thinking_budget_enabled": false},
  "$GLIMMER": {"temperature": 1.0, "top_p": 0.95, "top_k": 64, "mtp_enabled": false}
}}
EOF

write_model_status() {  # $1: glimmer loaded true|false
    cat > "$scratch/model-status.json" <<EOF
{"models": [
  {"id": "$NEMO", "loaded": true, "is_loading": false, "max_context_window": 1048576},
  {"id": "$GLIMMER", "loaded": $1, "is_loading": false, "max_context_window": null}
]}
EOF
}
write_model_status false

write_rows() {  # $1: "both" | "nemo-only" — the wired set in pi's models.json
    if [ "$1" = both ]; then
        cat > "$scratch/agent/models.json" <<EOF
{"providers": {"OMLX": {"baseUrl": "http://127.0.0.1:PLACEHOLDER/v1", "models": [
  {"id": "$NEMO", "contextWindow": 1048576},
  {"id": "$GLIMMER", "contextWindow": 262144}]}}}
EOF
    else
        cat > "$scratch/agent/models.json" <<EOF
{"providers": {"OMLX": {"baseUrl": "http://127.0.0.1:PLACEHOLDER/v1", "models": [
  {"id": "$NEMO", "contextWindow": 1048576}]}}}
EOF
    fi
}
write_rows both

# ---- the fake server ---------------------------------------------------------
start_fake() {  # $1: expected key; sets FAKE_PID FAKE_PORT
    local key=$1 portfile="$scratch/fake.out" errfile="$scratch/fake.err"
    : > "$portfile"; : > "$errfile"
    FAKE_KEY="$key" \
    FAKE_STATUS_FILE="$repo/fixtures/omlx_api_status.json" \
    FAKE_MODEL_STATUS_FILE="$scratch/model-status.json" \
        python3 "$repo/tests/fake_omlx_server.py" 0 > "$portfile" 2>"$errfile" &
    FAKE_PID=$!
    local i
    for i in $(seq 1 50); do
        [ -s "$portfile" ] && break
        sleep 0.1
    done
    FAKE_PORT=$(head -1 "$portfile")
    [ -n "$FAKE_PORT" ] || { bad "fake server did not start: $(cat "$errfile")"; exit 1; }
}

APP_KEY=sk-fake-app-key
start_fake "$APP_KEY"
python3 - "$scratch/agent/models.json" "$FAKE_PORT" <<'PY'
import sys
path, port = sys.argv[1], sys.argv[2]
text = open(path).read().replace("PLACEHOLDER", port)
open(path, "w").write(text)
PY
printf '{"server": {"port": %s}}\n' "$FAKE_PORT" > "$scratch/base/settings.json"

run_tel() {  # the suite's seams, hermetic whatever the outer shell exports
    env -u PORT -u OMLX_BASE_PATH -u PI_CODING_AGENT_DIR \
        KEY_CALLS="$scratch/key-calls" \
        OMLX_BASE_PATH="$scratch/base" PI_CODING_AGENT_DIR="$scratch/agent" \
        ENGINE_KEY_BIN="$scratch/bin/engine-key" FAKE_KEY="$APP_KEY" \
        python3 "$repo/omlx-tel" "$@"
}

echo "== the up path renders the server's own routes =="
pre=$fails
: > "$scratch/key-calls"
out=$(run_tel "$FAKE_PORT" --once 2>&1); rc=$?
[ $rc -eq 0 ] || bad "up --once exited $rc: $out"
grep -q "1/8 loaded" <<< "$out" || bad "the loaded set is not rendered: $out"
grep -q "49.00 G / 90.00 G" <<< "$out" || bad "the memory pair is not rendered: $out"
grep -q "1003.6 tok/s" <<< "$out" && grep -q "49.4 tok/s" <<< "$out" \
    || bad "the lifetime rates are not rendered: $out"
grep -q "$NEMO" <<< "$out" && grep -q "loaded · window 1048576" <<< "$out" \
    || bad "the wired model's residency and served window are not rendered: $out"
grep -q "43 req · 11722 tok · 81.9 tok/s" <<< "$out" \
    || bad "the ledger's per-model numbers are not rendered: $out"
grep -q "temp 1.0 · top_p 1.0 · mtp on · think-budget off" <<< "$out" \
    || bad "the settings store's sampling is not rendered: $out"
grep -q "window native (row 262144)" <<< "$out" \
    || bad "row drift is not named: $out"
grep -q "decode_tok_s 49.40 tok/s" <<< "$out" && grep -q "ttft_ms ?" <<< "$out" \
    && grep -q "cache_reused_tokens 1927063 tok" <<< "$out" \
    || bad "the common schema block is wrong: $out"
grep -qx "show OMLX" "$scratch/key-calls" \
    || bad "the key was not resolved through engine-key show OMLX: $(cat "$scratch/key-calls")"
[ $fails -eq $pre ] && ok "up: residency, window, sampling, ledger, common block, key route"

echo "== the port comes from settings.json when none is given =="
out=$(run_tel --once 2>&1); rc=$?
[ $rc -eq 0 ] && grep -q "1/8 loaded" <<< "$out" \
    || bad "settings.json's port did not answer: rc=$rc $out"
[ $rc -eq 0 ] && ok "settings.json declares the port"

echo "== a loaded model no row names is marked not wired =="
write_model_status true
write_rows nemo-only
out=$(run_tel "$FAKE_PORT" --once 2>&1)
grep -q "$GLIMMER" <<< "$out" && grep -q "not wired in models.json" <<< "$out" \
    || bad "an unwired loaded model is not marked: $out"
write_model_status false
write_rows both
ok "unwired loaded model marked"

echo "== --json dumps the raw route =="
out=$(run_tel "$FAKE_PORT" --json 2>&1); rc=$?
if [ $rc -eq 0 ] && python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d['loaded_models']==['$NEMO']" "$out" 2>/dev/null; then
    ok "--json: the raw /api/status, parseable"
else
    bad "--json did not dump the route: rc=$rc"
fi

echo "== a key that is not the server's is refused =="
# The up-path fake is done by here: kill it BEFORE the reassignment below —
# a start_fake that overwrites FAKE_PID orphans the process it replaced.
kill "$FAKE_PID" 2>/dev/null; FAKE_PID=""
start_fake sk-wrong-key
out=$(run_tel "$FAKE_PORT" --once 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "app key is not the server's key" <<< "$out" \
    || bad "a refused key did not exit 1 naming the cause: rc=$rc $out"
kill "$FAKE_PID" 2>/dev/null; FAKE_PID=""
[ $rc -eq 1 ] && ok "refused key: exit 1, named"

echo "== the down path renders from the ledger, and --json says so =="
out=$(run_tel "$FAKE_PORT" --once 2>&1); rc=$?   # nothing listens on the refused key's port — the clean down
[ $rc -eq 0 ] || bad "down --once exited $rc: $out"
grep -q "not running (no listener)" <<< "$out" \
    || bad "the residency verdict is missing: $out"
grep -q "107 requests · 2158265 prompt · 23635 completion · 1927063 cached" <<< "$out" \
    || bad "the ledger totals are missing: $out"
grep -q "cache_reused_tokens 1927063 tok" <<< "$out" && grep -q "decode_tok_s ?" <<< "$out" \
    || bad "the down common block is wrong: $out"
out=$(run_tel "$FAKE_PORT" --json 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "nothing on :$FAKE_PORT to dump" <<< "$out" \
    || bad "down --json did not exit 1: rc=$rc"
[ $rc -eq 1 ] && ok "down: ledger render exits 0; --json exits 1 naming the dead port"

echo
[ $fails -eq 0 ] && echo "ALL PASS" || echo "FAILURES"
exit $fails
