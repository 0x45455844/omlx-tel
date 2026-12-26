<!-- budget: ≤ 120 lines / 8 KB — read whole by whoever adopts or debugs a
     box: the outward interface of the trio beside it. CAP-RAISE dykzei-
     agreed; FOLLOWUP: manual review of this README (dykzei's).
     At 109 / 5.3 KB → ok. Check: ~/.pi/scripts/doc-budget -->

# omlx-tel

The OMLX toolchain for Apple silicon Macs: the local
[OMLX](https://github.com/jundot/omlx) server — which serves dynamically and
multi-model, unlike every other engine on the box — managed by three small
scripts: launcher, control, telemetry.

Runs on: **Apple silicon, macOS**, with the oMLX engine installed
(`~/.omlx/bin/omlx`, or the macOS app's server). The engine is never
installed or downloaded by this repo: it owns its own store
(`$OMLX_BASE_PATH`, then the app's bootstrap file, then `~/.omlx`), and the
trio reads it.

## Install

The engine first (however this box got it — the app, or a pip install), then
the scripts linked into `~/.local/bin`:

```sh
ln -s "$PWD/omlx-up"  ~/.local/bin/omlx-up
ln -s "$PWD/omlx-ctl" ~/.local/bin/omlx-ctl
ln -s "$PWD/omlx-tel" ~/.local/bin/omlx-tel
```

SYMLINKS, not copies: the scripts resolve their own directory for
`models.list` and the sibling `omlx-ctl` — a copy would orphan both beside
`~/.local/bin`. The per-box menu: copy `models.list.example` to
`models.list` (gitignored) and edit — hardware differs per box.

## Daily use

```sh
omlx-up                    # on a terminal: the menu from models.list
                           # (choice, [1] default, or paste a served id);
                           # no tty: the first entry. MODEL= (the cold-start
                           # contract's env) answers over OMLX_MODEL=, which
                           # answers over --model
omlx-up --model Concise-NemoChonk-Nano-95B-A7B-Derisked-MLX-oQ4e-mtp
omlx-up --wait 900         # a 95B load from SSD takes minutes
omlx-ctl status [PORT]     # READY / loading / not running + the pid
omlx-ctl served_model [PORT]   # the served id (three verdicts: id / REFUSED / UNANSWERED)
omlx-ctl state [PORT] [MODEL]  # residency: loaded|unloaded per model
omlx-ctl load [PORT] MODEL     # the tier-2 return leg (the server's own route)
omlx-ctl unload [PORT] MODEL   # the tier-2 first leg
omlx-ctl stop [PORT]       # the native stop
omlx-ctl key --show        # the app key, resolved through engine-key, never minted
omlx-tel                   # live dashboard: residency, windows, sampling,
                           # the ledger, and the common schema block
omlx-tel --once            # single snapshot (works with the engine DOWN:
                           # the ledger keeps counting while it sleeps)
omlx-tel --json            # the raw /api/status
```

## What `omlx-up` does, in order

1. **Picks the model** — `MODEL=` (pibar's cold-start contract), then
   `OMLX_MODEL=`, then `--model`, then the menu (a terminal) or its first
   entry (no tty — never a silent guess).
2. **Qualifies it** — LOCAL AND WIRED: a folder named by the id under one of
   the engine's declared `model_dirs` (level 1, or an org folder's child —
   the two shapes discovery registers), AND a row in pi's `models.json`. A
   pick that is not both dies naming the missing leg.
3. **Starts a dead port** over the native `omlx start`
   (`$OMLX_BIN`, then PATH, then `~/.omlx/bin/omlx`; `OMLX_START_TIMEOUT`
   rides the native `--timeout`). A live port is kept: up adds to the pool,
   it never refuses a second model. The launch takes an exclusive flock, so
   two callers cannot interleave.
4. **Brings the weights up** over the server's own load route, through the
   sibling `omlx-ctl` — the family's verbs live there — polled until the
   status says loaded, not trusted to the POST's exit.
5. **Writes the served window** — `GET /v1/models/status`'s
   `max_context_window` for the served id lands in the `models.json` row's
   `contextWindow`: the row-write of the engines.md Context window ruling,
   the flow unidirectional (up writes the served truth; the engine never
   reads a pi file to aim itself; this repo writes no engine file). A window
   the server does not report leaves the row alone, and says so. An agreeing
   row is never churned.

The port is the engine's declaration too: `$PORT`, then `settings.json`'s
server block, then 8000. There is no `--port` and no `--foreground`:
`omlx serve` is the tinkerer's door.

## The telemetry spine

`tel_schema.py` declares the family's common fields and this engine's map
onto them: `/api/status` answers eight (decode/prefill rates — lifetime
averages, the surface carrying no in-flight rate — cache-reuse tokens, the
memory pair, the queue, lifetime requests, decode tokens); six are declared
ABSENT with their reasons (no TTFT, no hit counter, no completed/failed
split, no draft counters), and the recorded fixtures keep those absences
honest: an engine that grows a metric fails the validator until the schema
moves. `omlx-tel` renders the native dashboard AND the common block through
the same adapter, so the two cannot drift.

## The gates

```sh
bash tests/run-all.sh      # every suite, in parallel — one verdict
```

Each `tests/*.sh` also runs alone. No suite starts, stops, or touches a
resident engine: fakes stand in for it — a PATH-shimmed native binary and
key resolver, a stateful fake HTTP server that flips residency the way the
real one does. The whole gate is seconds, offline, on any box.
