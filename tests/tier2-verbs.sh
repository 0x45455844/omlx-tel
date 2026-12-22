#!/bin/sh
# Gate claim: the tier-2 verbs drive the server's own model routes —
# `unload` POSTs /v1/models/{id}/unload, `load` POSTs /v1/models/{id}/load,
# `state` reads GET /v1/models/status — over the app key, never the native
# CLI, and each names its refusal cause (400/404/409/507/401) instead of
# collapsing them. `state` reads the pool's `loaded`/`is_loading` back.

. "$(dirname "$0")/_fixture.sh"
setup
export FAKE_KEY=sk-fake-app-key

# ---- unload: the route, the key, and the causes -----------------------------

export FAKE_CODE=200 FAKE_BODY='{"status":"ok","model_id":"qwen3-27b-q4"}'
out=$(omlx-ctl unload 8123 qwen3-27b-q4) || fail "unload exited $? : $out"
grep -q '/v1/models/qwen3-27b-q4/unload' <<< "$(recorded)" \
    || fail "unload did not POST the unload route: $(recorded)"
grep -q 'X POST' <<< "$(recorded)" || fail "unload did not use POST: $(recorded)"
grep -q 'unloaded qwen3-27b-q4' <<< "$out" || fail "unload did not confirm: $out"
# the app key rides, and no native verb is shelled
grep -q 'Authorization: Bearer sk-fake-app-key' <<< "$(recorded)" \
    || fail "unload did not send the app key: $(recorded)"
if grep -q '^omlx ' "$CALLS"; then fail "unload shelled a native verb: $(recorded)"; fi
ok "unload POSTs the route with the key, confirms, shells no native verb"

# 202 queued behind active requests is a success, named as queued.
: > "$CALLS"
export FAKE_CODE=202 FAKE_BODY='{"status":"unloading","model_id":"qwen3-27b-q4"}'
out=$(omlx-ctl unload 8123 qwen3-27b-q4) || fail "unload exited $? on a queued unload"
grep -q 'unloading qwen3-27b-q4' <<< "$out" || fail "queued unload not named as queued: $out"
ok "a 202 unload is a success, named as queued behind active requests"

# 400 not loaded / 404 no such model / 409 still loading: each exits 1 naming
# the server's own detail, never a bare failure.
export FAKE_CODE=400 FAKE_BODY='{"detail":"Model not loaded: qwen3-27b-q4"}'
err=$(omlx-ctl unload 8123 qwen3-27b-q4 2>&1 >/dev/null); rc=$?
[ $rc -eq 1 ] || fail "400 did not exit 1"
grep -q 'not loaded' <<< "$err" || fail "400 did not name the cause: $err"
# the server's own detail rides the refusal, not just the cause word
grep -q 'Model not loaded: qwen3-27b-q4' <<< "$err" || fail "400 dropped the server's detail: $err"
export FAKE_CODE=404 FAKE_BODY='{"detail":"Model not found: ghost"}'
err=$(omlx-ctl unload 8123 ghost 2>&1 >/dev/null); rc=$?
[ $rc -eq 1 ] || fail "404 did not exit 1"
grep -q 'no such model ghost' <<< "$err" || fail "404 did not name the model: $err"
export FAKE_CODE=409 FAKE_BODY='{"detail":"Model still loading: qwen3-27b-q4"}'
err=$(omlx-ctl unload 8123 qwen3-27b-q4 2>&1 >/dev/null); rc=$?
[ $rc -eq 1 ] || fail "409 did not exit 1"
grep -q 'still loading' <<< "$err" || fail "409 did not name the cause: $err"
ok "400/404/409 each exit 1 naming the server's own detail"

# 401 is REFUSED — something IS there with the wrong key, never a silent pass.
export FAKE_CODE=401
omlx-ctl unload 8123 qwen3-27b-q4 >/dev/null 2>&1
[ $? -eq 1 ] || fail "401 did not read as REFUSED"
ok "a 401 unload reads as REFUSED"

# a missing MODEL is a call error, not a route hit.
: > "$CALLS"
omlx-ctl unload 8123 >/dev/null 2>&1
[ $? -ne 0 ] || fail "unload with no MODEL did not fail"
if grep -q 'curl' "$CALLS"; then fail "unload with no MODEL still hit the route: $(recorded)"; fi
ok "unload with no MODEL fails before any route hit"

# ---- load: the return leg ---------------------------------------------------

: > "$CALLS"
export FAKE_CODE=200 FAKE_BODY='{"status":"ok","model_id":"qwen3-27b-q4","message":"Loaded qwen3-27b-q4"}'
out=$(omlx-ctl load 8123 qwen3-27b-q4) || fail "load exited $? : $out"
grep -q '/v1/models/qwen3-27b-q4/load' <<< "$(recorded)" \
    || fail "load did not POST the load route: $(recorded)"
grep -q 'Loaded qwen3-27b-q4' <<< "$out" || fail "load did not print the server's note: $out"
ok "load POSTs the route and prints the server's own note"

# already loaded: the server's note distinguishes it from a fresh load.
: > "$CALLS"
export FAKE_CODE=200 FAKE_BODY='{"status":"ok","model_id":"qwen3-27b-q4","message":"Already loaded: qwen3-27b-q4"}'
out=$(omlx-ctl load 8123 qwen3-27b-q4) || fail "load exited $? on an already-loaded model"
grep -q 'Already loaded: qwen3-27b-q4' <<< "$out" || fail "load did not carry the server's already-loaded note: $out"
ok "an already-loaded load carries the server's distinct note"

# 507 out of memory names it; 409 busy names it.
export FAKE_CODE=507 FAKE_BODY='{"detail":"Insufficient memory"}'
err=$(omlx-ctl load 8123 qwen3-27b-q4 2>&1 >/dev/null); rc=$?
[ $rc -eq 1 ] || fail "507 did not exit 1"
grep -q 'out of memory' <<< "$err" || fail "507 did not name the cause: $err"
grep -q 'Insufficient memory' <<< "$err" || fail "507 dropped the server's detail: $err"
export FAKE_CODE=409 FAKE_BODY='{"detail":"Model busy"}'
err=$(omlx-ctl load 8123 qwen3-27b-q4 2>&1 >/dev/null); rc=$?
[ $rc -eq 1 ] || fail "409 did not exit 1"
grep -q 'refused' <<< "$err" || fail "409 did not name the cause: $err"
ok "507 and 409 each exit 1 naming the cause"

# ---- state: the tier-2 observation ------------------------------------------

: > "$CALLS"
export FAKE_CODE=200
export FAKE_BODY='{"models":[{"id":"qwen3-27b-q4","loaded":true,"is_loading":false},{"id":"llama-3b-q4","loaded":false,"is_loading":false}]}'
# whole server on the default port: `state` with no arg (a lone arg is always
# the MODEL, so a port-only whole-server read is not an invocation — the
# default port serves it).
out=$(omlx-ctl state) || fail "state exited $? : $out"
grep -q '/v1/models/status' <<< "$(recorded)" || fail "state did not GET the status route: $(recorded)"
# curl defaults to GET with no -X; the route is the claim, not the flag.
if grep -q 'X POST' <<< "$(recorded)"; then fail "state used POST, not GET: $(recorded)"; fi
grep -q 'qwen3-27b-q4  loaded' <<< "$out" || fail "state did not read loaded: $out"
grep -q 'llama-3b-q4  unloaded' <<< "$out" || fail "state did not read unloaded: $out"
ok "state reads loaded/unloaded per model off the status route"

# is_loading is named when a model is mid-load.
export FAKE_BODY='{"models":[{"id":"qwen3-27b-q4","loaded":false,"is_loading":true}]}'
out=$(omlx-ctl state) || fail "state exited $? on a loading model"
grep -q 'qwen3-27b-q4  unloaded  (is_loading)' <<< "$out" || fail "state did not name is_loading: $out"
ok "state names a model that is mid-load"

# one model: its line alone, and a model the status does not name exits 1.
export FAKE_BODY='{"models":[{"id":"qwen3-27b-q4","loaded":true,"is_loading":false}]}'
out=$(omlx-ctl state 8123 qwen3-27b-q4) || fail "state MODEL exited $? : $out"
[ "$out" = "qwen3-27b-q4  loaded" ] || fail "state MODEL printed '$out'"
omlx-ctl state 8123 ghost >/dev/null 2>&1
[ $? -eq 1 ] || fail "state on an unnamed model did not exit 1"
ok "state MODEL prints its line alone and exits 1 on a model not named"

# an all-digits model id is a MODEL, never a PORT: a lone numeric arg reads as
# the model, so `state 8123` (8123 being a model id) prints that model's line,
# not every model's. The heuristic that read a lone number as a port is gone.
export FAKE_BODY='{"models":[{"id":"8123","loaded":true,"is_loading":false},{"id":"qwen3-27b-q4","loaded":false,"is_loading":false}]}'
out=$(omlx-ctl state 8123) || fail "state on an all-digits model id exited $? : $out"
[ "$out" = "8123  loaded" ] || fail "state read an all-digits id as a port, printing '$out'"
ok "an all-digits model id is read as the model, not as a port"

teardown
echo "tier-2 verbs: all ok"