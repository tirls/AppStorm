"""Run the pinned Digger adapter against a private loopback fixture, without an Xcode build."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread

root = Path(__file__).resolve().parents[2]
checkout = Path(sys.argv[1]).resolve()
pins = json.loads((root / "AppStorm.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())["pins"]
pin = next(pin for pin in pins if pin["identity"] == "digger")
revision = subprocess.check_output(["git", "-C", checkout, "rev-parse", "HEAD"], text=True).strip()
assert revision == pin["state"]["revision"], "Use Digger from the workspace's resolved Swift packages"


class Store(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path in ("/resume/large.ipa", "/cancel/large.ipa", "/broken/fail.ipa"):
            action = self.path.split("/")[1]
            self.send_response(200)
            self.send_header("Content-Length", "524288")
            self.end_headers()
            self.wfile.write(b"start" * 32768)
            for _ in range(500):
                if (out / action).exists():
                    break
                time.sleep(.01)
            if action == "resume":
                self.wfile.write(b"end" * 120149 + b"!")
            return
        payload = b"original"
        if self.path == "/a/copy.ipa":
            self.server.copies += 1
            payload = f"copy{self.server.copies}".encode()
        elif self.path == "/b/copy.ipa":
            payload = b"copy3"
        elif self.path == "/late/cache.ipa":
            cache = out / "Library/Caches/io.github.tirls.AppStorm.Transfers/cache.ipa"
            cache.write_bytes(b"unowned")
        elif self.path != "/one/app.ipa?token=a%2Fb" or "Range" in self.headers:
            self.send_error(400)
            return
        self.send_response(200)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


with tempfile.TemporaryDirectory() as directory:
    out = Path(directory)
    sources = root / "AppStorm/Backend/Downloader"
    subprocess.run(["swiftc", "-emit-library", "-static", "-module-name", "Digger",
                    "-emit-module-path", out / "Digger.swiftmodule",
                    *sorted((checkout / "Sources/Digger").glob("*.swift")),
                    "-o", out / "libDigger.a"], check=True)
    subprocess.run(["swiftc", "-I", out, "-L", out, "-lDigger",
                    sources / "TransferQueue.swift", sources / "DiggerTransport.swift",
                    root / "Resources/Tests/DiggerChecks.swift", "-o", out / "check"], check=True)
    with ThreadingHTTPServer(("127.0.0.1", 0), Store) as server:
        server.copies = 0
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run([out / "check", str(server.server_port), out], timeout=30, check=True,
                           env={**os.environ, "CFFIXED_USER_HOME": directory, "HOME": directory}, cwd=directory)
        finally:
            server.shutdown()
