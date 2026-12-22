#!/bin/sh
# Gate claim: `status` on a down port answers not-running and resolves no
# START — no native verb is shelled, ever, from a read. Plus the pibar
# contract: the READY / loading / "not running" sentences and the `pid` line
# that bin/pibar's engine_state and serve_pid read.

. "$(dirname "$0")/_fixture.sh"
setup

# Down port: nothing listens.
unset FAKE_LISTEN_PID
out=$(omlx-ctl status 8123) || fail "status exited nonzero on a down port"
grep -q 'not running' <<< "$out" || fail "status does not say not-running: $out"
# "resolves no START": the probe may read the port, but no native verb runs —
# a down port must not cost a launch.
if grep -q '^omlx ' "$CALLS"; then fail "status shelled a native verb on a down port: $(recorded)"; fi
ok "status on a down port says not running and resolves no START"

# Up and READY: a listener, and /v1/models answers with an id.
export FAKE_LISTEN_PID=4242
export FAKE_BODY='{"data":[{"id":"qwen3-27b-q4"},{"id":"llama-3b-q4"}]}'
out=$(omlx-ctl status 8123) || fail "status exited nonzero on a ready port"
grep -q 'READY' <<< "$out" || fail "status does not say READY: $out"
grep -q 'qwen3-27b-q4' <<< "$out" || fail "status does not name the served model: $out"
grep -qE '^pid[[:space:]]+4242$' <<< "$out" || fail "status has no pid line for serve_pid: $out"
ok "status says READY, names the model, and carries the pid line"

# Listener but no answer yet: loading / not ready yet.
export FAKE_CURL_RC=7
out=$(omlx-ctl status 8123) || fail "status exited nonzero on a loading port"
grep -q 'loading / not ready yet' <<< "$out" || fail "status does not say loading: $out"
unset FAKE_CURL_RC
ok "a listener that does not answer reads as loading"

# Listener that refuses our key: named as refused (pibar reads this as unknown,
# which is the honest word — the port holds, the key is not its key).
export FAKE_CODE=401
out=$(omlx-ctl status 8123) || fail "status exited nonzero on a refusing port"
grep -q 'refusing our key' <<< "$out" || fail "status does not name the refusal: $out"
ok "a refusing port is named as refused, not as down"

# The port was never asked: a failed key command must not be told the port
# answered and refused our key.
unset FAKE_CODE
export FAKE_ENGINE_KEY_RC=1
out=$(omlx-ctl status 8123) || fail "status exited nonzero on a failed key command"
grep -q 'not queried' <<< "$out" || fail "status blames the port for a failed key command: $out"
grep -q '(refused)' <<< "$out" || fail "the failed-key sentence lost the refused verdict: $out"
unset FAKE_ENGINE_KEY_RC
ok "a failed key command reads refused without claiming the port answered"

teardown
echo "status.sh: all passed"