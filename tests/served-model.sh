#!/bin/sh
# The three verdicts lib/port.py's table reads — id / refused / unanswered —
# in splash-ctl's reference shape: exit 0 with the id on stdout, exit 1
# REFUSED, exit 2 UNANSWERED. The mislabel hazard is pinned too: a body that
# parses but shapes wrong is UNANSWERED, never REFUSED.

. "$(dirname "$0")/_fixture.sh"
setup
export FAKE_KEY=sk-fake-app-key

# id: the engine spoke and named a model.
export FAKE_BODY='{"data":[{"id":"qwen3-27b-q4"},{"id":"llama-3b-q4"}]}'
out=$(omlx-ctl served_model 8123 2>/dev/null) || fail "served_model rejected a serving engine"
[ "$out" = "qwen3-27b-q4" ] || fail "served_model printed '$out'"
ok "a serving engine answers its first id, exit 0"

# refused: 401 says something IS there with the wrong key; a failed key command
# is REFUSED by splash-ctl's mapping though the port was never asked.
export FAKE_CODE=401
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 1 ] || fail "401 did not read as REFUSED"
export FAKE_CODE=200
export FAKE_ENGINE_KEY_RC=1
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 1 ] || fail "a failed key command did not read as REFUSED"
unset FAKE_ENGINE_KEY_RC
ok "401 and a failed key command both read REFUSED, exit 1"

# unanswered: no connection, no model row, unparseable body — and a body that
# parses but shapes wrong, which must NOT be misread as a refusal.
export FAKE_KEY=sk-fake-app-key
export FAKE_CURL_RC=7
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "a dead port did not read UNANSWERED"
unset FAKE_CURL_RC
export FAKE_BODY='{"data":[]}'
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "an empty model row did not read UNANSWERED"
export FAKE_BODY='{"data":["a string"]}'
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "a wrongly-shaped body did not read UNANSWERED"
export FAKE_BODY='not json at all'
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "an unparseable body did not read UNANSWERED"
ok "dead port, empty row, wrong shape and garbage all read UNANSWERED, exit 2"

# The verdict reads rows[0] alone, as splash-ctl does: a malformed first row is
# UNANSWERED even when a later row parses.
export FAKE_BODY='{"data":["a string",{"id":"qwen3-27b-q4"}]}'
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "a malformed first row read as an id despite a valid later row"
ok "a malformed first row is UNANSWERED despite a valid later row"

# A `data` that parses but is not a list of rows is UNANSWERED, never a false
# success: dict- and int-shaped bodies both.
export FAKE_BODY='{"data":{"id":"qwen3-27b-q4"}}'
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "dict-shaped data read as a false success"
export FAKE_BODY='{"data":123}'
omlx-ctl served_model 8123 >/dev/null 2>&1
[ $? -eq 2 ] || fail "int-shaped data read as a false success"
ok "dict- and int-shaped data read UNANSWERED, exit 2"

teardown
echo "served-model.sh: all passed"