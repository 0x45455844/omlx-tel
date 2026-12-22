#!/bin/sh
# Gate claim: `key --show` never mints — it resolves through
# `engine-key show OMLX` and nothing else, and there is no path in this ctl
# that writes a key file at all.

. "$(dirname "$0")/_fixture.sh"
setup

export FAKE_KEY=sk-fake-app-key
out=$(omlx-ctl key --show 8000) || fail "key --show exited nonzero"
[ "$out" = "sk-fake-app-key" ] || fail "key --show printed '$out'"
grep -qx 'engine-key show OMLX' <<< "$(recorded)" || fail "key --show did not resolve via engine-key: $(recorded)"
ok "key --show resolves through engine-key show OMLX"

# A PORT argument is accepted (interface symmetry) and ignored by the store.
: > "$CALLS"
omlx-ctl key --show 8123 >/dev/null || fail "key --show PORT failed"
grep -qx 'engine-key show OMLX' <<< "$(recorded)" || fail "the PORT moved the resolution: $(recorded)"
ok "key --show takes a PORT without moving the resolution"

# Nothing configured: the resolver's exit code passes through, no file appears.
export FAKE_ENGINE_KEY_RC=1
unset FAKE_KEY
before=$(find "$SANDBOX" -type f ! -name calls | wc -l | tr -d ' ')
omlx-ctl key --show >/dev/null 2>&1 && fail "key --show minted or succeeded with no key"
after=$(find "$SANDBOX" -type f ! -name calls | wc -l | tr -d ' ')
[ "$before" = "$after" ] || fail "key --show wrote a file with nothing to resolve"
ok "key --show with nothing configured exits nonzero and writes nothing"

# Bare `key` is not a verb here: this box does not own the store, so nothing
# mints — the refusal names that, not a usage error.
err=$(omlx-ctl key 2>&1) && fail "bare key was accepted"
grep -q 'mints' <<< "$err" || fail "bare key refusal does not say why: $err"
ok "bare key refuses by naming the no-mint rule"

teardown
echo "key.sh: all passed"