# Gate claim: each verb maps to the native one — up -> `omlx start`,
# stop -> `omlx stop`, restart -> `omlx restart` — and MODEL=/PORT are
# honored: PORT reaches the reads, and a MODEL= that the engine does not
# serve fails the up naming both.

. "$(dirname "$0")/_fixture.sh"
setup

out=$(omlx-ctl up 8123) || fail "up exited $? : $out"
grep -qx 'omlx start' <<< "$(recorded)" || fail "up did not shell native start: $(recorded)"
ok "up maps to native start"

: > "$CALLS"
omlx-ctl stop 8123 >/dev/null || fail "stop exited nonzero"
grep -qx 'omlx stop' <<< "$(recorded)" || fail "stop did not shell native stop: $(recorded)"
ok "stop maps to native stop"

: > "$CALLS"
omlx-ctl restart 8123 >/dev/null || fail "restart exited nonzero"
grep -qx 'omlx restart' <<< "$(recorded)" || fail "restart did not shell native restart: $(recorded)"
ok "restart maps to native restart"

# MODEL= honored: the engine serves it -> up succeeds.
: > "$CALLS"
export FAKE_LISTEN_PID=4242
export FAKE_BODY='{"data":[{"id":"qwen3-27b-q4"},{"id":"llama-3b-q4"}]}'
MODEL=qwen3-27b-q4 omlx-ctl up 8123 >/dev/null || fail "up with a served MODEL failed"
ok "up verifies MODEL= among the served ids"

# MODEL= not served -> up fails, naming the asked and the served.
err=$(MODEL=mistral-7b omlx-ctl up 8123 2>&1) && fail "up accepted an unserved MODEL"
grep -q 'mistral-7b' <<< "$err" || fail "the refusal does not name the asked MODEL: $err"
grep -q 'qwen3-27b-q4' <<< "$err" || fail "the refusal does not name what is served: $err"
ok "up with an unserved MODEL fails naming both"

# OMLX_START_TIMEOUT passes through to the native --timeout.
: > "$CALLS"
OMLX_START_TIMEOUT=30 omlx-ctl up 8123 >/dev/null || fail "up with a timeout failed"
grep -qx 'omlx start --timeout 30' <<< "$(recorded)" || fail "timeout not passed: $(recorded)"
ok "OMLX_START_TIMEOUT passes to native --timeout"

teardown
echo "verbs.sh: all passed"