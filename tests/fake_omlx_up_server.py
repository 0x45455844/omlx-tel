#!/usr/bin/env python3
"""tests/fake_omlx_up_server.py — the suite's stateful fake omlx server.

The launcher suite needs the server to REACT: a load POST must flip the
model's residency so the poll after it sees `loaded`, and the status route
must tell the truth about what is resident. This fake does exactly that and
nothing more:

  FAKE_KEY           the Bearer key it accepts (401 for anything else,
                     exactly the way the engine checks its app key)
  FAKE_MODELS_FILE   the discovered set: [{"id": ..., "window": ...}] —
                     window null is the model's native (the server reports
                     no override)
  FAKE_POSTS         every request line lands here (the suite's record)
  FAKE_API_STATUS    optional canned /api/status body; a minimal one is
                     served when unset

GET /api/status          liveness (up's start leg polls it)
GET /v1/models           the discovered set as served ids
GET /v1/models/status    residency: loaded = the id is in the loaded set
POST /v1/models/{id}/load   adds the id to the loaded set (404 for an
                     unknown id — the engine's own refusal)

  FAKE_PRELOAD         comma-separated ids resident before any POST
  FAKE_LOAD_FLIPS      0 = a load POST answers 200 but never flips the
                     model (is_loading stays true) — the deadline case

Starts no engine, loads no weights. Usage: fake_omlx_up_server.py PORT
(PORT 0 binds any free port and prints the bound one on the first stdout
line — the suite reads it). Killed by the suite.
"""

import json
import os
import re
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

LOAD_RE = re.compile(r"^/v1/models/(.+)/load$")


class Handler(BaseHTTPRequestHandler):
    loaded = set()          # the residency the POSTs have earned
    loading = set()         # ids a non-flipping load left mid-load
    spec = []               # the discovered set, from FAKE_MODELS_FILE

    def _record(self, line):
        path = os.environ.get("FAKE_POSTS")
        if path:
            with open(path, "a") as record:
                record.write(line + "\n")

    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _authorized(self) -> bool:
        if self.headers.get("Authorization") != f"Bearer {os.environ.get('FAKE_KEY', '')}":
            self._send(401, {"detail": "invalid api key"})
            return False
        return True

    def do_GET(self):
        if not self._authorized():
            return
        path = self.path.split("?", 1)[0]
        self._record(f"GET {path}")
        if path == "/api/status":
            canned = os.environ.get("FAKE_API_STATUS")
            if canned:
                with open(canned) as body:
                    self._send(200, json.load(body))
            else:
                self._send(200, {
                    "status": "ok", "version": "0.8.7", "uptime_seconds": 1.0,
                    "models_discovered": len(self.spec),
                    "models_loaded": len(self.loaded), "models_loading": 0,
                    "loaded_models": sorted(self.loaded),
                    "total_requests": 0, "active_requests": 0,
                    "waiting_requests": 0,
                })
        elif path == "/v1/models":
            self._send(200, {"data": [{"id": entry["id"]} for entry in self.spec]})
        elif path == "/v1/models/status":
            models = [{
                "id": entry["id"],
                "loaded": entry["id"] in self.loaded,
                "is_loading": entry["id"] in self.loading,
                "max_context_window": entry.get("window"),
            } for entry in self.spec]
            self._send(200, {"models": models})
        else:
            self._send(404, {"detail": "not found"})

    def do_POST(self):
        if not self._authorized():
            return
        path = self.path.split("?", 1)[0]
        self._record(f"POST {path}")
        match = LOAD_RE.match(path)
        if match:
            model_id = match.group(1)
            if any(entry["id"] == model_id for entry in self.spec):
                if os.environ.get("FAKE_LOAD_FLIPS", "1") == "0":
                    # Answers 200 but the weights never arrive: residency
                    # is the poll's business, not this POST's.
                    self.loading.add(model_id)
                    self._send(200, {"message": "Loading", "model_id": model_id})
                else:
                    self.loading.discard(model_id)
                    self.loaded.add(model_id)
                    self._send(200, {"message": "Loaded", "model_id": model_id})
            else:
                self._send(404, {"detail": f"Model not found: {model_id}"})
        else:
            self._send(404, {"detail": "not found"})

    def log_message(self, *args):
        pass  # the suite reads stdout for the port line; nothing else


def main() -> int:
    port = int(sys.argv[1])
    with open(os.environ["FAKE_MODELS_FILE"]) as models:
        Handler.spec = json.load(models)
    Handler.loaded = {m for m in os.environ.get("FAKE_PRELOAD", "").split(",") if m}
    server = HTTPServer(("127.0.0.1", port), Handler)
    if port == 0:
        print(server.server_address[1], flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
