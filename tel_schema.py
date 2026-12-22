#!/usr/bin/env python3
"""tel_schema.py — the common telemetry schema and its validator.

The shared spine is MINIMAL by ruling: decode tok/s, prefill tok/s, TTFT, cache
hits/reuse, memory, queue, lifetime counts, drafts — nothing else. The mapping
names, per field, the source path on the engine's surface, a derivation, or
ABSENT with the reason. OMLX's gap is an ABSENT entry here, never an
engine-side ask: /api/status carries no TTFT, no draft counters, and no
completed/failed split (one lifetime total_requests counter, measured on the
recorded fixtures).

Each engine repo carries its own independent copy of this schema and validates
its own surface; nothing here names or opens another engine's files.

Surface measured (fixtures/ records it):
  omlx GET /api/status — the lightweight status route (keyed): the loaded set,
      request/queue counts, lifetime token totals, average rates, and the
      memory pair. Two shapes recorded: a loaded dump (primary) and an idle
      one (nothing resident; the memory ceiling reads null). Beside them,
      ~/.omlx/stats.json — the engine's own lifetime ledger, which keeps
      counting while the server is down and whose total_* keys largely mirror
      the route's, so the down path renders a subset of the same map.

Validator: every field of every engine resolves on the engine's primary fixture
to a number, or is declared ABSENT — and an ABSENT stays honest: the near-keys
named with it must appear NOWHERE in that engine's recorded fixtures, so an
engine that grows the metric fails here instead of quietly widening the gap.
Run: python3 tel_schema.py            (report + exit 0/1; gate: tests/tel-schema.sh)

to_common() is the adapter — it applies an engine's map to a LIVE surface
dict with the same specs the validator resolves, so the read path cannot drift
from the schema. omlx-tel renders native AND common through it.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

# The spine: (name, unit, meaning). A field joins only if at least one engine
# serves it, or its absence is itself a measured fact worth pinning.
FIELDS = [
    ("decode_tok_s", "tok/s", "decode throughput now — the in-flight request's rate (no aggregate on the socket)"),
    ("prefill_tok_s", "tok/s", "prefill throughput now"),
    ("ttft_ms", "ms", "time to first token, p50 of the window the engine keeps"),
    ("cache_hits", "count", "prefix-cache hits, lifetime"),
    ("cache_reused_tokens", "tokens", "prompt tokens served from cache instead of compute, lifetime"),
    ("memory_current_bytes", "bytes", "engine memory in use now"),
    ("memory_limit_bytes", "bytes", "the engine's memory ceiling (governor limit / Metal working set / budget)"),
    ("queue_waiting", "count", "requests waiting for a slot, now"),
    ("requests_submitted", "count", "requests accepted, lifetime"),
    ("requests_completed", "count", "requests finished, lifetime"),
    ("requests_failed", "count", "requests that died, lifetime"),
    ("decode_tokens_total", "tokens", "decode output tokens, lifetime"),
    ("drafted_tokens", "count", "draft tokens offered, lifetime"),
    ("accepted_draft_tokens", "count", "draft tokens accepted, lifetime"),
]

FIELD_NAMES = [f[0] for f in FIELDS]


# --- specs -------------------------------------------------------------------
# {"path": "a.b.c"}                direct path into the fixture JSON
# {"derive": fn, "src": "what"}    fn(fixture) -> value; src names it for the report
# {"absent": reason, "near": [k]}  not on the surface; k is scanned for (lowercased
#                                  substring of any key) so a grown engine fails here

ENGINES = {
    "omlx": {
        "surface": "GET /api/status (keyed) — the lightweight status route",
        "primary": "fixtures/omlx_api_status.json",
        "also": ["fixtures/omlx_api_status_idle.json", "fixtures/omlx_stats.json"],
        "recorded": "source-shape record: the route's return dict as the engine "
                    "shapes it; token totals are this box's own stats.json led "
                    "through the engine's snapshot math; memory, uptime, kernel "
                    "and ANE fields are placeholders — live cross-check pending",
        "map": {
            # The route reports a lifetime average, not an in-flight rate: the
            # honest number the surface answers with, named as such.
            "decode_tok_s": {"path": "avg_generation_tps",
                             "src": "avg_generation_tps (lifetime average; "
                                    "the surface carries no in-flight rate)"},
            "prefill_tok_s": {"path": "avg_prefill_tps",
                              "src": "avg_prefill_tps (effective: prompt minus "
                                     "cached, lifetime average)"},
            "ttft_ms": {"absent": "no TTFT on /api/status nor the metrics snapshot",
                        "near": ["ttft", "first_token", "time_to_first"]},
            "cache_hits": {"absent": "the cache counts tokens (total_cached_tokens), not hits",
                           "near": ["hits"]},
            "cache_reused_tokens": {"path": "total_cached_tokens"},
            "memory_current_bytes": {"path": "model_memory_used"},
            "memory_limit_bytes": {"path": "model_memory_max"},
            "queue_waiting": {"path": "waiting_requests"},
            "requests_submitted": {"path": "total_requests"},
            "requests_completed": {"absent": "one lifetime counter (total_requests); "
                                             "no completed/failed split",
                                   "near": ["completed", "finished"]},
            "requests_failed": {"absent": "no failure counter on the metrics surface",
                                "near": ["failed"]},
            "decode_tokens_total": {"path": "total_completion_tokens"},
            "drafted_tokens": {"absent": "MTP drafts are not counted on the "
                                         "metrics surface",
                               "near": ["draft"]},
            "accepted_draft_tokens": {"absent": "MTP drafts are not counted on "
                                                "the metrics surface",
                                      "near": ["accepted", "draft"]},
        },
    },
}


# --- validation --------------------------------------------------------------

def _walk_keys(node, out):
    if isinstance(node, dict):
        for key, value in node.items():
            out.add(key.lower())
            _walk_keys(value, out)
    elif isinstance(node, list):
        for item in node:
            _walk_keys(item, out)
    return out


def _resolve(fixture, spec):
    """Returns (value, description) or raises LookupError."""
    if "path" in spec:
        node = fixture
        for part in spec["path"].split("."):
            if not isinstance(node, dict) or part not in node:
                raise LookupError(spec["path"])
            node = node[part]
        return node, spec["path"]
    if "derive" in spec:
        value = spec["derive"](fixture)
        if value is None:
            raise LookupError(spec["src"])
        return value, spec["src"]
    raise LookupError("malformed spec")


def check(engine: str, root: Path = HERE) -> list[str]:
    findings = []
    config = ENGINES[engine]
    fixtures = {}
    for rel in [config["primary"], *config["also"]]:
        path = root / rel
        if not path.exists():
            findings.append(f"{engine}: fixture missing: {rel}")
            return findings
        if rel.endswith(".txt"):
            continue  # companion surface, not parsed as JSON
        fixtures[rel] = json.loads(path.read_text())

    keys = set()
    for fixture in fixtures.values():
        _walk_keys(fixture, keys)

    for name in FIELD_NAMES:
        spec = config["map"].get(name)
        if spec is None:
            findings.append(f"{engine}.{name}: no mapping at all")
            continue
        if "absent" in spec:
            for near in spec["near"]:
                hit = next((k for k in keys if near in k), None)
                if hit:
                    findings.append(
                        f"{engine}.{name}: stale ABSENT — {engine} now shows key {hit!r}; "
                        f"move the field off ABSENT")
            continue
        try:
            value, _description = _resolve(fixtures[config["primary"]], spec)
        except LookupError as error:
            findings.append(f"{engine}.{name}: does not resolve on {config['primary']} ({error})")
            continue
        # The claim above is enforced here: a mapped field resolves to a
        # NUMBER, or the field is ABSENT — a fixture that parses but carries
        # null or a string in a mapped path fails, it does not pass as green.
        if not isinstance(value, (int, float)) or isinstance(value, bool):
            findings.append(
                f"{engine}.{name}: resolves to {value!r} on {config['primary']} — "
                "not a number; the spine counts numbers, or declares ABSENT")
    return findings


def to_common(surface: dict, engine: str = "omlx") -> dict:
    """The adapter: an engine's live surface dict -> the common spine.

    Every field of the spine is a key; the value is the map's resolution on
    the surface, or None — "no value now": a key absent at this instant, a
    derivation without input, or a field declared ABSENT. The down path feeds
    the same adapter a stats.json-shaped dict: the mirrored total_* keys
    resolve, the rest read None, and the render says ? where the engine is
    not there to answer. The reason an ABSENT is absent rides the map, not
    the output.
    """
    config = ENGINES[engine]
    common = {}
    for name in FIELD_NAMES:
        spec = config["map"].get(name)
        if spec is None or "absent" in spec:
            common[name] = None
            continue
        try:
            value, _description = _resolve(surface, spec)
        except LookupError:
            value = None
        common[name] = value
    return common


def main(argv: list[str]) -> int:
    engines = argv[1:] or list(ENGINES)
    bad = 0
    for engine in engines:
        config = ENGINES[engine]
        print(f"== {engine} — {config['surface']}")
        print(f"   recorded: {config['recorded']}")
        for name, unit, meaning in FIELDS:
            spec = config["map"].get(name, {})
            if "absent" in spec:
                source = f"ABSENT — {spec['absent']}"
            elif "path" in spec:
                source = spec["path"]
            else:
                source = spec.get("src", "?")
            print(f"   {name:<22} [{unit:<7}] {source}")
        findings = check(engine)
        for finding in findings:
            print(f"   FINDING: {finding}", file=sys.stderr)
        bad += len(findings)
        print(f"   -> {'OK' if not findings else f'{len(findings)} finding(s)'}")
    print("validator green" if not bad else f"validator RED ({bad} finding(s))")
    return 0 if not bad else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
