#!/bin/sh
# tests/up.sh — the launcher gate: omlx-up picks the model through the
# precedence (MODEL= the cold-start contract's declaration, then OMLX_MODEL=,
# then --model, then the models.list menu — on a terminal the menu, off it the
# first entry), qualifies every pick LOCAL AND WIRED (a folder under the
# engine's own model_dirs, level 1 or an org folder's child, AND a row in
# pi's models.json) and dies naming the missing leg; starts a dead port over
# the native `omlx start`; brings the weights up over the server's own load
# route through the sibling ctl, polled until the status says loaded; and
# writes the served window into the models.json row — build-then-swap, no
# churn when the row agrees, a loud note when the server reports no window.
#
# The fake server is stateful: a load POST flips residency, so the poll after
# it sees `loaded` — the same contract the real server keeps. No engine, no
# weights, no real ~/.omlx, no real models.json: the sandbox is the box.
# omlx-up reads models.list beside ITSELF, so the scripts under test are
# COPIES in the sandbox — the repo's own menu (a per-box file) never enters.

set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(dirname -- "$here")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/omlx-up-test.XXXXXX")
# TMPDIR carries a trailing slash: mktemp keeps the doubled one, and Python's
# Path collapses it in a printed message while grep does not — normalize once,
# so a path compared against output matches either spelling.
scratch=$(cd "$scratch" && pwd)
FAKE_PID=""

cleanup() {
    [ -n "$FAKE_PID" ] && kill "$FAKE_PID" 2>/dev/null
    [ -s "$scratch/native.pid" ] && kill "$(cat "$scratch/native.pid")" 2>/dev/null
    rm -rf "$scratch"
}
trap cleanup EXIT INT TERM

fails=0
ok() { echo "  ok   — $1"; }
bad() { echo "  FAIL — $1"; fails=$((fails + 1)); }

NEMO=test-nemo
GLIMMER=test-glimmer
APP_KEY=sk-fake-app-key

# ---- the sandbox: a fake box (OMLX_BASE_PATH) and a fake pi (agent dir) -----
mkdir -p "$scratch/bin" "$scratch/base/weights/$NEMO" \
         "$scratch/base/weights/orgs/$GLIMMER" "$scratch/agent"
touch "$scratch/base/weights/$NEMO/config.json"
touch "$scratch/base/weights/orgs/$GLIMMER/config.json"   # level 2: org folder

# The scripts under test are copies: omlx-up resolves its repo (models.list,
# the sibling omlx-ctl) from its own directory.
cp "$repo/omlx-up" "$scratch/bin/omlx-up"
cp "$repo/omlx-ctl" "$scratch/bin/omlx-ctl"

cat > "$scratch/bin/engine-key" <<'EOF'
#!/bin/sh
printf '%s\n' "$FAKE_KEY"
EOF
chmod +x "$scratch/bin/engine-key"

# The native door: records its argv, then (unless told to fail) brings the
# fake server up on the port settings.json declares — the start leg's whole
# contract: up shells `omlx start`, the server answers, the poll sees it.
cat > "$scratch/bin/omlx" <<'EOF'
#!/bin/sh
printf 'omlx %s\n' "$*" >> "$FAKE_CALLS"
[ "${FAKE_OMLX_RC:-0}" = 0 ] || exit "$FAKE_OMLX_RC"
port=$(python3 -c "import json,os; print(json.load(open(os.environ['OMLX_BASE_PATH']+'/settings.json'))['server']['port'])")
python3 "$FAKE_UP_SERVER" "$port" >/dev/null 2>&1 &
echo $! > "$FAKE_NATIVE_PID"
exit 0
EOF
chmod +x "$scratch/bin/omlx"

cat > "$scratch/bin/models.list" <<EOF
$NEMO | Test Nemo — the fast one
$GLIMMER | Test Glimmer — the org-folder one
EOF

write_rows() {  # the wired set in pi's models.json
    cat > "$scratch/agent/models.json" <<EOF
{"providers": {"OMLX": {"baseUrl": "http://127.0.0.1:8999/v1", "models": [
  {"id": "$NEMO", "contextWindow": 262144},
  {"id": "$GLIMMER", "contextWindow": 1048576}]}}}
EOF
}
write_rows

write_settings() {  # $1: the port settings.json declares
    printf '{"model": {"model_dirs": ["%s"]}, "server": {"port": %s}}\n' \
        "$scratch/base/weights" "$1" > "$scratch/base/settings.json"
}
write_settings 8999   # overwritten per case that declares its own

cat > "$scratch/models-file.json" <<EOF
[{"id": "$NEMO", "window": 1048576}, {"id": "$GLIMMER", "window": null}]
EOF

# ---- the stateful fake server -------------------------------------------------
start_fake() {  # $1: the key it accepts; resets the records, sets FAKE_PORT
    : > "$scratch/posts"; : > "$scratch/native-calls"; rm -f "$scratch/native.pid"
    FAKE_KEY="$1" \
    FAKE_MODELS_FILE="$scratch/models-file.json" \
    FAKE_POSTS="$scratch/posts" \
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

kill_fake() { [ -n "$FAKE_PID" ] && kill "$FAKE_PID" 2>/dev/null; FAKE_PID=""; }

# The suite's seams, hermetic whatever the outer shell exports: the standing
# declarations are stripped, then re-supplied. The case's env assignments ride
# as run_up's FIRST argument ("-" for none) — a `VAR=x run_up` prefix would
# leak across calls in bash, and every case must see exactly its own asks.
run_up() {  # run_up <env-assignments|-> [omlx-up arguments...]
    run_env=$1; shift
    [ "$run_env" = "-" ] && run_env=""
    # shellcheck disable=SC2086
    env -u PORT -u MODEL -u OMLX_MODEL -u OMLX_BASE_PATH \
        -u PI_CODING_AGENT_DIR -u ENGINE_KEY_BIN -u OMLX_BIN \
        OMLX_BASE_PATH="$scratch/base" PI_CODING_AGENT_DIR="$scratch/agent" \
        ENGINE_KEY_BIN="$scratch/bin/engine-key" OMLX_BIN="$scratch/bin/omlx" \
        FAKE_CALLS="$scratch/native-calls" \
        FAKE_UP_SERVER="$repo/tests/fake_omlx_up_server.py" \
        FAKE_NATIVE_PID="$scratch/native.pid" \
        FAKE_KEY="$APP_KEY" FAKE_MODELS_FILE="$scratch/models-file.json" \
        FAKE_POSTS="$scratch/posts" \
        PORT="$FAKE_PORT" ${run_env:+$run_env} \
        python3 "$scratch/bin/omlx-up" --wait 15 "$@" </dev/null
}

echo "== qualification: local AND wired, or death naming the missing leg =="
start_fake "$APP_KEY"
out=$(run_up - --model test-ghost 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "not local" <<< "$out" \
    && grep -q "$scratch/base/weights" <<< "$out" \
    || bad "an id with no folder did not die naming the model_dirs: rc=$rc $out"
mkdir -p "$scratch/base/weights/test-unwired"; touch "$scratch/base/weights/test-unwired/config.json"
out=$(run_up - --model test-unwired 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "not wired" <<< "$out" && grep -q "models.json" <<< "$out" \
    || bad "a folder with no row did not die naming the provider: rc=$rc $out"
mv "$scratch/bin/models.list" "$scratch/bin/models.list.off"
out=$(run_up - 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "no model declared" <<< "$out" \
    || bad "no declaration and no menu did not die: rc=$rc $out"
mv "$scratch/bin/models.list.off" "$scratch/bin/models.list"
rm -rf "$scratch/base/weights/test-unwired"
[ $fails -eq 0 ] && ok "not local / not wired / no declaration each die naming the reason"

echo "== the declaration precedence: MODEL > OMLX_MODEL > --model > menu =="
kill_fake; start_fake "$APP_KEY"
out=$(run_up "MODEL=$NEMO OMLX_MODEL=$GLIMMER" --model "$GLIMMER" 2>&1); rc=$?
grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
    || bad "MODEL= did not win over OMLX_MODEL= and --model: $(cat "$scratch/posts")"
[ $rc -eq 0 ] && ok "MODEL= is the strongest ask" || bad "MODEL= case exited $rc"

kill_fake; start_fake "$APP_KEY"
out=$(run_up "OMLX_MODEL=$GLIMMER" --model "$NEMO" 2>&1); rc=$?
grep -q "POST /v1/models/$GLIMMER/load" "$scratch/posts" \
    || bad "OMLX_MODEL= did not win over --model: $(cat "$scratch/posts")"
[ $rc -eq 0 ] && ok "OMLX_MODEL= answers over --model" || bad "OMLX_MODEL= case exited $rc"

kill_fake; start_fake "$APP_KEY"
out=$(run_up - --model "$NEMO" 2>&1); rc=$?
grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
    || bad "--model did not start the asked model: $(cat "$scratch/posts")"
[ $rc -eq 0 ] && ok "--model starts the asked model" || bad "--model case exited $rc"

kill_fake; start_fake "$APP_KEY"
out=$(run_up - 2>&1); rc=$?   # no tty: the first menu entry
grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
    || bad "no declaration off a tty did not take the first entry: $(cat "$scratch/posts")"
[ $rc -eq 0 ] && ok "off a tty, the first menu entry answers" || bad "first-entry case exited $rc"

echo "== the menu on a real terminal =="
kill_fake; start_fake "$APP_KEY"
export FAKE_PORT FAKE_KEY="$APP_KEY" \
       FAKE_UP_SERVER="$repo/tests/fake_omlx_up_server.py" \
       OMLX_TEST_UP="$scratch/bin/omlx-up" OMLX_TEST_SCRATCH="$scratch"
pre=$fails
python3 - <<'PY'
import os, pty, select, subprocess, sys, time
scratch = os.environ["OMLX_TEST_SCRATCH"]
env = dict(os.environ,
           OMLX_BASE_PATH=scratch + "/base",
           PI_CODING_AGENT_DIR=scratch + "/agent",
           ENGINE_KEY_BIN=scratch + "/bin/engine-key",
           OMLX_BIN=scratch + "/bin/omlx",
           PORT=os.environ["FAKE_PORT"],
           FAKE_CALLS=scratch + "/native-calls",
           FAKE_UP_SERVER=os.environ["FAKE_UP_SERVER"],
           FAKE_NATIVE_PID=scratch + "/native.pid",
           FAKE_KEY=os.environ["FAKE_KEY"],
           FAKE_MODELS_FILE=scratch + "/models-file.json",
           FAKE_POSTS=scratch + "/posts")
env.pop("MODEL", None); env.pop("OMLX_MODEL", None); env.pop("RUN_ENV", None)
master, slave = pty.openpty()
p = subprocess.Popen(["python3", os.environ["OMLX_TEST_UP"], "--wait", "8"],
                     stdin=slave, stdout=slave, stderr=slave, env=env,
                     cwd=scratch)
def read_until_quiet(per=0.5, overall=10.0):
    chunks = b""
    deadline = time.time() + overall
    while time.time() < deadline:
        ready, _, _ = select.select([master], [], [], per)
        if not ready:
            break
        try:
            chunk = os.read(master, 4096)
        except OSError:
            break
        if not chunk:
            break
        chunks += chunk
    return chunks
buf = read_until_quiet()
while b"choice" not in buf:
    more = read_until_quiet(0.5, 2.0)
    if not more:
        break
    buf += more
os.write(master, b"2\n")
try:
    p.wait(timeout=25)
except subprocess.TimeoutExpired:
    p.kill(); p.wait()
buf += read_until_quiet(0.5, 2.0)
os.close(slave); os.close(master)
with open(scratch + "/tty.out", "wb") as f:
    f.write(buf)
PY
unset FAKE_PORT FAKE_KEY FAKE_UP_SERVER OMLX_TEST_UP OMLX_TEST_SCRATCH
grep -q "which model?" "$scratch/tty.out" && grep -q "Test Glimmer" "$scratch/tty.out" \
    || bad "the menu did not render on the pty: $(cat "$scratch/tty.out" 2>/dev/null)"
grep -q "POST /v1/models/$GLIMMER/load" "$scratch/posts" \
    || bad "the pty's choice did not start the picked model: $(cat "$scratch/posts")"
[ $fails -eq $pre ] && ok "the tty menu renders and choice 2 starts the second entry"

echo "== the row-write: served window lands, no churn, a note when there is none =="
# The declaration cases above already rode the happy path and wrote the row:
# reset it (and the one-shot .bak) so this section proves its own write.
write_rows
rm -f "$scratch/agent/models.json.bak"
kill_fake; start_fake "$APP_KEY"
write_settings "$FAKE_PORT"
out=$(run_up "PORT=" --model "$NEMO" 2>&1); rc=$?   # settings.json declares the port
[ $rc -eq 0 ] || bad "the settings-port up exited $rc: $out"
grep -q "contextWindow 262144 -> 1048576" <<< "$out" \
    || bad "the row-write did not land: $out"
python3 -c "import json; rows=json.load(open('$scratch/agent/models.json'))['providers']['OMLX']['models']; assert [r for r in rows if r['id']=='$NEMO'][0]['contextWindow']==1048576" \
    || bad "models.json does not carry the served window"
[ -f "$scratch/agent/models.json.bak" ] || bad "no one-shot .bak beside the row-write"
posts_before=$(grep -c "POST.*load" "$scratch/posts")
out=$(run_up - --model "$NEMO" 2>&1)
grep -q "already at 1048576 — untouched" <<< "$out" \
    || bad "the second up did not leave an agreeing row alone: $out"
[ "$(grep -c 'POST.*load' "$scratch/posts")" = "$posts_before" ] \
    || bad "the second up re-loaded an already loaded model"
out=$(run_up - --model "$GLIMMER" 2>&1); rc=$?
[ $rc -eq 0 ] && grep -q "reports no window" <<< "$out" \
    || bad "a native window did not leave a note, rc=$rc: $out"
python3 -c "import json; rows=json.load(open('$scratch/agent/models.json'))['providers']['OMLX']['models']; assert [r for r in rows if r['id']=='$GLIMMER'][0]['contextWindow']==1048576" \
    || bad "the native-window note touched the row"
ok "row-write lands; agreement is untouched; no window is a note"

echo "== a local+wired model the server has not discovered =="
kill_fake; start_fake "$APP_KEY"
mkdir -p "$scratch/base/weights/test-late"; touch "$scratch/base/weights/test-late/config.json"
python3 - "$scratch/agent/models.json" <<'PY'
import json, sys
path = sys.argv[1]
config = json.load(open(path))
config["providers"]["OMLX"]["models"].append({"id": "test-late", "contextWindow": 524288})
json.dump(config, open(path, "w"), indent=2)
PY
out=$(run_up - --model test-late 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "lists no" <<< "$out" && grep -q "restart" <<< "$out" \
    || bad "an undiscovered model did not die naming the restart: rc=$rc $out"
rm -rf "$scratch/base/weights/test-late"
ok "undiscovered: death names the restart"

echo "== a key that is not the server's is refused at the door =="
kill_fake; start_fake sk-wrong-key
out=$(run_up - --model "$NEMO" 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "refuses the key" <<< "$out" \
    || bad "a refused key did not die at the probe: rc=$rc $out"
ok "refused key: death names it"

echo "== a dead port: the native start brings the server up =="
kill_fake
write_settings "$FAKE_PORT"
out=$(run_up "PORT=" --model "$NEMO" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "the native-start up exited $rc: $out"
grep -qx "omlx start" "$scratch/native-calls" \
    || bad "the dead port did not shell the native start: $(cat "$scratch/native-calls" 2>/dev/null)"
grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
    || bad "the started server did not take the load: $(cat "$scratch/posts")"
[ -s "$scratch/native.pid" ] && kill "$(cat "$scratch/native.pid")" 2>/dev/null
rm -f "$scratch/native.pid"
out=$(run_up "PORT= FAKE_OMLX_RC=1" --model "$NEMO" 2>&1); rc=$?
[ $rc -eq 1 ] && grep -q "native omlx start failed" <<< "$out" \
    || bad "a failed native start did not die naming it: rc=$rc $out"
ok "dead port: native start, then load; failed start dies"

echo "== \$PORT beats the declared port =="
kill_fake; start_fake "$APP_KEY"
write_settings 1   # a declared port that is wrong on purpose
out=$(run_up - --model "$NEMO" 2>&1); rc=$?
[ $rc -eq 0 ] && grep -q "POST /v1/models/$NEMO/load" "$scratch/posts" \
    || bad "\$PORT did not beat settings.json: rc=$rc $out"
ok "\$PORT is this run's ask"

echo
[ $fails -eq 0 ] && echo "ALL PASS" || echo "FAILURES"
exit $fails
