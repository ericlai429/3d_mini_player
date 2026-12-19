import hashlib
import json
import os
import threading
import time
import urllib.error
import urllib.request
import http.server
import socketserver

BASE_URL = "http://127.0.0.1:8765"

# 1. Mock ESP32 server on 127.0.0.1:18765 to test end-to-end atomic push & low-space guard
MOCK_USAGE = {"total_bytes": 16_000_000, "used_bytes": 6_000_000, "available_bytes": 10_000_000}
MOCK_UPLOADED = {}

class MockCubicHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        if self.path == "/api/system/fs/usage":
            raw = json.dumps(MOCK_USAGE).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
        else:
            self.send_response(404); self.end_headers()
    def do_PUT(self):
        if self.path.startswith("/api/system/fs/upload"):
            ln = int(self.headers.get("Content-Length", "0"))
            MOCK_UPLOADED[self.path] = self.rfile.read(ln)
            self.send_response(200); self.end_headers()
        else:
            self.send_response(404); self.end_headers()

    def do_POST(self):
        if self.path.startswith("/api/system/fs/mkdir"):
            self.send_response(200); self.end_headers()
        elif self.path.startswith("/api/system/fs/upload"):
            ln = int(self.headers.get("Content-Length", "0"))
            MOCK_UPLOADED[self.path] = self.rfile.read(ln)
            self.send_response(200); self.end_headers()
        else:
            self.send_response(404); self.end_headers()

mock_srv = socketserver.TCPServer(("127.0.0.1", 18765), MockCubicHandler)
threading.Thread(target=mock_srv.serve_forever, daemon=True).start()

def post_upload(uid, offset, total, sha, target, chunk, cubic="http://127.0.0.1:18765"):
    req = urllib.request.Request(
        f"{BASE_URL}/api/upload-safe",
        data=chunk,
        method="POST",
        headers={
            "Content-Type": "application/octet-stream",
            "X-Upload-Id": uid,
            "X-Chunk-Offset": str(offset),
            "X-Total-Size": str(total),
            "X-Sha256": sha,
            "X-Target-Path": target,
            "X-Cubic-Target": cubic,
        }
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode())

print("=== Test 1: /api/health ===")
h = json.loads(urllib.request.urlopen(f"{BASE_URL}/api/health").read().decode())
assert h["status"] == "ok", h
print("  PASS:", h)

print("=== Test 2: Security - Path Traversal & Malicious Script Block ===")
c1, d1 = post_upload("bad1", 0, 10, "", "/sd/roms/../../etc/passwd", b"1234567890")
assert c1 == 403, (c1, d1)
c2, d2 = post_upload("bad2", 0, 14, "", "/sd/roms/nes/evil.nes", b"<script>alert(1)</script>")
assert c2 == 403, (c2, d2)
c3, d3 = post_upload("bad3", 0, 10, "", "/sd/roms/nes/fake.nes", b"NOTANESHEADER")
assert c3 == 403, (c3, d3)
print("  PASS: Path traversal, script injection, and invalid NES header all blocked (403).")

print("=== Test 3: Chunked Resume (.part) + SHA-256 Verification + End-to-End Push ===")
rom_data = b"NES\x1a" + (b"\x55" * 1020)
sha = hashlib.sha256(rom_data).hexdigest()
uid = "test_resume_nes_01"
c4, d4 = post_upload(uid, 0, len(rom_data), sha, "/sd/roms/nes/TestGame.nes", rom_data[:400])
assert c4 == 200 and d4["status"] == "receiving" and d4["received_bytes"] == 400, (c4, d4)
# Simulate querying resume offset after disconnect
info = json.loads(urllib.request.urlopen(f"{BASE_URL}/api/transfers?id={uid}").read().decode())
assert info["received_bytes"] == 400, info
# Resume remaining bytes
c5, d5 = post_upload(uid, 400, len(rom_data), sha, "/sd/roms/nes/TestGame.nes", rom_data[400:])
assert c5 == 200 and d5["status"] == "completed" and d5["sha256"] == sha, (c5, d5)
assert any(k.endswith("TestGame.nes") and v == rom_data for k, v in MOCK_UPLOADED.items())
print("  PASS: Chunked resume, SHA-256 check, and atomic relay to ESP32 succeeded.")

print("=== Test 4: Low SD Space Guard (2MB Safety Buffer) & Staged Retry ===")
MOCK_USAGE["available_bytes"] = 1_500_000  # below 2MB buffer!
rom2 = b"NES\x1a" + (b"\x77" * 500)
sha2 = hashlib.sha256(rom2).hexdigest()
c6, d6 = post_upload("test_low_space", 0, len(rom2), sha2, "/sd/roms/nes/LowSpace.nes", rom2)
assert c6 == 202 and d6["status"] == "pending_retry", (c6, d6)
# Free up space and retry staged push
MOCK_USAGE["available_bytes"] = 10_000_000
req_retry = urllib.request.Request(
    f"{BASE_URL}/api/push-staged",
    data=json.dumps({"id": "test_low_space", "cubic_base": "http://127.0.0.1:18765"}).encode(),
    headers={"Content-Type": "application/json"},
    method="POST"
)
with urllib.request.urlopen(req_retry, timeout=5) as r:
    d7 = json.loads(r.read().decode())
    assert r.status == 200 and d7["status"] == "completed", d7
print("  PASS: Low-space buffer blocked unsafe write and staged retry succeeded once space freed.")

mock_srv.shutdown()
print("\nALL TESTS PASSED!")
