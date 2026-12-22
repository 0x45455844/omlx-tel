#!/usr/bin/env python3
"""tests/fake_omlx_server.py — the suite's fake omlx server.

Serves the two status routes the dashboard reads, from JSON files named by
the environment, and checks the Bearer key against $FAKE_KEY exactly the way
the real server checks its app key — a request without the key gets a 401,
so a caller that stopped sending it fails here instead of passing silently:

  FAKE_STATUS_FILE        the /api/status body
  FAKE_MODEL_STATUS_FILE  the /v1/models/status body

Usage: fake_omlx_server.py PORT   (PORT 0 binds any free port and prints
the bound one on the first stdout line — the suites read it)

Starts no engine, loads no weights, touches no real file: the bodies are
the fixtures and the scratch JSON the suite writes. Killed by the suite.
"""

import json
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Authorization") != f"Bearer {os.environ.get('FAKE_KEY', '')}":
            self.send_response(401)
            self.end_headers()
            self.wfile.write(b'{"detail":"invalid api key"}')
            return
        path = self.path.split("?", 1)[0]
        if path == "/api/status":
            source = os.environ["FAKE_STATUS_FILE"]
        elif path == "/v1/models/status":
            source = os.environ["FAKE_MODEL_STATUS_FILE"]
        else:
            self.send_response(404)
            self.end_headers()
            return
        with open(source, "rb") as body:
            data = body.read()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass  # the suite reads stdout for the port line; nothing else


def main() -> int:
    port = int(sys.argv[1])
    server = HTTPServer(("127.0.0.1", port), Handler)
    if port == 0:
        print(server.server_address[1], flush=True)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
