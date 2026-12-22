#!/bin/sh
# tests/tel-schema.sh — the schema gate: the common telemetry schema's validator
# is green against the three recorded omlx surfaces (the loaded /api/status
# dump, the idle one, and the engine's own stats ledger), and it FAILS when it
# should — a broken path, a dropped mapping, and a stale ABSENT (the engine
# grew the metric without the schema moving) each turn the validator red. No
# engine, no server, no key: the fixtures are the surfaces.

set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(dirname -- "$here")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tel-schema.XXXXXX")
trap 'rm -rf "$scratch"' EXIT INT TERM

fails=0
ok() { echo "  ok   — $1"; }
bad() { echo "  FAIL — $1"; fails=$((fails + 1)); }

cat >"$scratch/run.py" <<'PY'
"""Run the validator against a root; exit 0 green, 1 red. Usage: run.py ROOT [ENGINE...]"""
import importlib.machinery, importlib.util, sys
sys.dont_write_bytecode = True  # the gate must not leave __pycache__/ in the repo
spec = importlib.util.spec_from_file_location("tel_schema", sys.argv[1] + "/tel_schema.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
from pathlib import Path
root = Path(sys.argv[2])
engines = sys.argv[3:] or list(mod.ENGINES)
findings = [f for e in engines for f in mod.check(e, root)]
for f in findings:
    print("FINDING:", f)
sys.exit(0 if not findings else 1)
PY

V() { root=$repo; if [ $# -ge 1 ]; then root=$1; shift; fi; python3 "$scratch/run.py" "$repo" "$root" "$@"; }

echo "== the validator is green against the recorded fixtures =="
out=$(V 2>&1) && ok "omlx: coverage-or-ABSENT on every field" \
               || bad "validator red on the recorded fixtures: $out"

echo "== the schema declares exactly one engine =="
if python3 - "$repo" <<'PY' >/dev/null 2>&1
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("tel_schema", sys.argv[1] + "/tel_schema.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
assert list(mod.ENGINES) == ["omlx"], mod.ENGINES
PY
then ok "ENGINES names exactly omlx"
else bad "the schema does not name exactly one engine"
fi

echo "== a broken mapped path turns the validator red =="
# check() resolves <root>/fixtures/... — a mutation root must carry the
# fixtures/ SUBDIRECTORY, or the validator trips on "fixture missing" first
# and the case turns red for the wrong reason (R2-F1: a mute gate).
rm -rf "$scratch/mut"; mkdir -p "$scratch/mut"
cp -R "$repo/fixtures" "$scratch/mut/fixtures"
python3 - "$scratch/mut/fixtures/omlx_api_status.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
del d["total_cached_tokens"]
json.dump(d, open(p, "w"))
PY
V "$scratch/mut" omlx >/dev/null 2>&1 \
    && bad "a missing total_cached_tokens passed" \
    || ok "cache_reused_tokens with its source deleted: red"

echo "== a non-numeric mapped value turns the validator red =="
rm -rf "$scratch/mut3"; mkdir -p "$scratch/mut3"
cp -R "$repo/fixtures" "$scratch/mut3/fixtures"
python3 - "$scratch/mut3/fixtures/omlx_api_status.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["total_cached_tokens"] = None   # the fixture parses, but the value is not a number
json.dump(d, open(p, "w"))
PY
V "$scratch/mut3" omlx >/dev/null 2>&1 \
    && bad "a null mapped value passed the numeric claim" \
    || ok "cache_reused_tokens resolving to null: red"

echo "== a dropped mapping turns the validator red =="
cat >"$scratch/drop.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("tel_schema", sys.argv[1] + "/tel_schema.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
del mod.ENGINES["omlx"]["map"]["cache_hits"]
sys.exit(0 if not mod.check("omlx") else 1)
PY
python3 "$scratch/drop.py" "$repo" >/dev/null 2>&1 \
    && bad "a field with no mapping at all passed" \
    || ok "cache_hits unmapped: red"

echo "== a stale ABSENT turns the validator red =="
rm -rf "$scratch/mut2"; mkdir -p "$scratch/mut2"
cp -R "$repo/fixtures" "$scratch/mut2/fixtures"
python3 - "$scratch/mut2/fixtures/omlx_api_status.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["ttft_ms"] = {"p50": 12.0}   # the engine grew TTFT; the schema must notice
json.dump(d, open(p, "w"))
PY
V "$scratch/mut2" omlx >/dev/null 2>&1 \
    && bad "omlx growing a ttft key passed under the ABSENT declaration" \
    || ok "engine grew ttft_ms while the field says ABSENT: red"

echo "== the down surface answers the mirrored fields =="
if python3 - "$repo" <<'PY' >/dev/null 2>&1
import importlib.util, json, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("tel_schema", sys.argv[1] + "/tel_schema.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
from pathlib import Path
stats = json.loads((Path(sys.argv[1]) / "fixtures" / "omlx_stats.json").read_text())
common = mod.to_common(stats)
assert common["cache_reused_tokens"] == stats["total_cached_tokens"], common
assert common["decode_tokens_total"] == stats["total_completion_tokens"], common
assert common["requests_submitted"] == stats["total_requests"], common
# the fields the ledger cannot answer read None, never a crash
assert common["queue_waiting"] is None and common["memory_current_bytes"] is None
PY
then ok "stats.json-shaped surface: mirrored fields resolve, the rest read None"
else bad "to_common on a stats-shaped surface does not resolve the mirrored fields"
fi

echo
[ $fails -eq 0 ] && echo "ALL PASS" || echo "FAILURES"
exit $fails
