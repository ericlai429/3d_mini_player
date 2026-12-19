import http.server
import socketserver
import urllib.request
import urllib.error
import urllib.parse
import hashlib
import json
import os
import re
import socket
import time

PORT = 8765
HOST = "0.0.0.0"
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
STAGING_DIR = os.path.join(BASE_DIR, "staging")
TRANSFERS_LOG = os.path.join(STAGING_DIR, "transfers.json")
DEFAULT_CUBIC_URL = "http://192.168.18.1"
MIN_FREE_BUFFER_BYTES = 2 * 1024 * 1024  # 保留至少 2MB 緩衝，防止寫爆 SD 卡
MAX_UPLOAD_BYTES = 200 * 1024 * 1024

ALLOWED_ROM_EXTS = {"col", "gb", "gbc", "gg", "gw", "lnx", "md", "gen", "bin", "nes", "pce", "sms"}
ALLOWED_SAVE_EXTS = {"sav", "srm", "state", "sta", "rtc"}
ALLOWED_VIDEO_EXTS = {"mp4", "m4v", "mov", "avi", "mjpeg", "mjpg"}
ALLOWED_ALL_EXTS = ALLOWED_ROM_EXTS | ALLOWED_SAVE_EXTS | ALLOWED_VIDEO_EXTS

os.makedirs(STAGING_DIR, exist_ok=True)


def validate_safe_target(remote_path: str):
    """嚴格資料安全檢查：防止路徑穿越與非法副檔名"""
    if not remote_path or ".." in remote_path or "\\" in remote_path:
        return False, "非法路徑（偵測到路徑穿越字元）"
    if not (remote_path.startswith("/sd/roms/") or remote_path.startswith("/sd/videos/")):
        return False, "僅允許寫入 /sd/roms/ 或 /sd/videos/"
    filename = os.path.basename(remote_path)
    if not re.match(r"^[A-Za-z0-9._\-\(\) ]+$", filename):
        return False, "檔名包含不安全字元（請使用英文、數字、底線或連字號）"
    ext = filename.rsplit(".", 1)[-1].lower() if "." in filename else ""
    if ext not in ALLOWED_ALL_EXTS:
        return False, f"不支援或被封鎖的檔案類型：.{ext}"
    return True, ext


def validate_magic_bytes(ext: str, header: bytes):
    """檢查檔案開頭特徵碼，防止偽裝檔或惡意腳本"""
    if len(header) == 0:
        return False, "檔案為空"
    # 阻擋常見腳本與可執行檔
    if header.startswith((b"MZ", b"#!", b"<script", b"<html", b"<!DOCTYPE", b"\x7fELF")):
        return False, "安全警報：偵測到可疑可執行檔或網頁腳本特徵"
    if ext == "nes" and not header.startswith(b"NES\x1a"):
        return False, "NES ROM 特徵碼不符（應為 NES\\x1a）"
    if ext in {"mp4", "m4v", "mov"} and len(header) >= 8 and header[4:8] != b"ftyp":
        return False, "MP4/MOV 檔案結構特徵不符"
    return True, "OK"


def load_transfers():
    if not os.path.exists(TRANSFERS_LOG):
        return {}
    try:
        with open(TRANSFERS_LOG, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def save_transfers(data):
    tmp = TRANSFERS_LOG + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
    os.replace(tmp, TRANSFERS_LOG)


def get_lan_ips():
    ips = []
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith("127.") and ip not in ips:
                ips.append(ip)
    except Exception:
        pass
    return ips


class ThreadingCubicServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = False
    daemon_threads = True


class CubicSimulatorHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=BASE_DIR, **kwargs)

    def end_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, X-Upload-Id, X-Chunk-Offset, X-Total-Size, X-Sha256, X-Target-Path, X-Cubic-Target")
        super().end_headers()

    def do_OPTIONS(self):
        self.send_response(204)
        self.end_headers()

    def _send_json(self, code, payload):
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        if self.path == "/api/health":
            self._send_json(200, {
                "status": "ok",
                "port": PORT,
                "lan_ips": get_lan_ips(),
                "staging_dir": STAGING_DIR
            })
            return
        if self.path.startswith("/api/transfers"):
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            uid = qs.get("id", [None])[0]
            transfers = load_transfers()
            if uid:
                part_path = os.path.join(STAGING_DIR, f"{uid}.part")
                offset = os.path.getsize(part_path) if os.path.exists(part_path) else 0
                info = transfers.get(uid, {})
                info["received_bytes"] = offset
                self._send_json(200, info)
            else:
                self._send_json(200, {"transfers": list(transfers.values())})
            return
        if self.path.startswith("/proxy/") or self.path.startswith("/hidpad"):
            if self.path.startswith("/hidpad"):
                self.path = "/proxy" + self.path
            self._proxy("GET")
            return
        if self.path == "/" or self.path == "/index.html":
            self.path = "/index.html"
        super().do_GET()

    def do_POST(self):
        if self.path == "/api/upload-safe":
            self._handle_safe_upload()
            return
        if self.path == "/api/push-staged":
            self._handle_push_staged()
            return
        if self.path.startswith("/proxy/"):
            self._proxy("POST")
            return
        self.send_error(404)

    def do_PUT(self):
        if self.path.startswith("/proxy/"):
            self._proxy("PUT")
            return
        self.send_error(404)

    def _handle_safe_upload(self):
        """支援斷線續傳的 .part 原子寫入 + 安全檢查 + 自動轉發小電視"""
        uid = re.sub(r"[^A-Za-z0-9_\-]", "", self.headers.get("X-Upload-Id", ""))
        target_path = urllib.parse.unquote(self.headers.get("X-Target-Path", ""))
        cubic_base = self.headers.get("X-Cubic-Target", DEFAULT_CUBIC_URL).rstrip("/")
        expected_sha = self.headers.get("X-Sha256", "").lower().strip()
        try:
            offset = int(self.headers.get("X-Chunk-Offset", "0"))
            total_size = int(self.headers.get("X-Total-Size", "0"))
            content_len = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self._send_json(400, {"error": "無效的位移或大小標頭"})
            return

        if not uid or total_size <= 0 or total_size > MAX_UPLOAD_BYTES:
            self._send_json(400, {"error": "無效的 Upload ID 或檔案大小超過 200MB 上限"})
            return

        ok, ext_or_err = validate_safe_target(target_path)
        if not ok:
            self._send_json(403, {"error": f"安全攔截：{ext_or_err}"})
            return

        chunk = self.rfile.read(content_len) if content_len > 0 else b""
        part_path = os.path.join(STAGING_DIR, f"{uid}.part")
        final_path = os.path.join(STAGING_DIR, f"{uid}.ready")

        if offset == 0:
            ok_magic, msg_magic = validate_magic_bytes(ext_or_err, chunk[:64])
            if not ok_magic:
                self._send_json(403, {"error": msg_magic})
                return
            with open(part_path, "wb") as f:
                f.write(chunk)
        else:
            cur_size = os.path.getsize(part_path) if os.path.exists(part_path) else 0
            if offset != cur_size:
                self._send_json(409, {"error": "續傳位移不一致", "expected_offset": cur_size})
                return
            with open(part_path, "ab") as f:
                f.write(chunk)

        new_size = os.path.getsize(part_path)
        transfers = load_transfers()
        transfers[uid] = {
            "id": uid,
            "target_path": target_path,
            "cubic_base": cubic_base,
            "total_size": total_size,
            "received_bytes": new_size,
            "expected_sha256": expected_sha,
            "status": "receiving" if new_size < total_size else "staged",
            "updated_at": int(time.time())
        }
        save_transfers(transfers)

        if new_size < total_size:
            self._send_json(200, {"status": "receiving", "received_bytes": new_size, "total_size": total_size})
            return

        # 全部接收完成：驗證 SHA-256 並原子更名為 .ready
        h = hashlib.sha256()
        with open(part_path, "rb") as f:
            while True:
                buf = f.read(65536)
                if not buf:
                    break
                h.update(buf)
        actual_sha = h.hexdigest()
        if expected_sha and actual_sha != expected_sha:
            self._send_json(422, {"error": "SHA-256 校驗失敗，檔案可能於傳輸過程損毀", "actual": actual_sha})
            return

        os.replace(part_path, final_path)
        transfers[uid]["status"] = "staged_verified"
        transfers[uid]["actual_sha256"] = actual_sha
        save_transfers(transfers)

        # 嘗試立即推送至小電視（含 SD 卡容量安全檢查）
        pushed, push_msg = self._push_file_to_cubic(final_path, target_path, cubic_base, total_size)
        transfers[uid]["status"] = "completed" if pushed else "pending_retry"
        transfers[uid]["last_message"] = push_msg
        save_transfers(transfers)

        self._send_json(200 if pushed else 202, {
            "status": transfers[uid]["status"],
            "sha256": actual_sha,
            "message": push_msg,
            "id": uid
        })

    def _handle_push_staged(self):
        """斷線或斷電恢復後，一鍵續傳尚未送達小電視的暫存檔案"""
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length).decode("utf-8")) if length > 0 else {}
        uid = re.sub(r"[^A-Za-z0-9_\-]", "", body.get("id", ""))
        transfers = load_transfers()
        info = transfers.get(uid)
        final_path = os.path.join(STAGING_DIR, f"{uid}.ready")
        if not info or not os.path.exists(final_path):
            self._send_json(404, {"error": "找不到可續傳的暫存檔案"})
            return
        pushed, msg = self._push_file_to_cubic(
            final_path,
            info["target_path"],
            body.get("cubic_base", info.get("cubic_base", DEFAULT_CUBIC_URL)),
            info["total_size"]
        )
        info["status"] = "completed" if pushed else "pending_retry"
        info["last_message"] = msg
        save_transfers(transfers)
        self._send_json(200 if pushed else 502, {"status": info["status"], "message": msg})

    def _push_file_to_cubic(self, local_path: str, remote_path: str, cubic_base: str, size_bytes: int):
        # 1. 容量安全保護：先檢查小電視 SD 卡剩餘空間
        try:
            with urllib.request.urlopen(f"{cubic_base}/api/system/fs/usage", timeout=5) as r:
                usage = json.loads(r.read().decode("utf-8"))
                avail = int(usage.get("available_bytes", 0))
                if avail - size_bytes < MIN_FREE_BUFFER_BYTES:
                    return False, f"SD 卡空間不足（可用 {avail} bytes，需保留 2MB 安全緩衝）"
        except Exception as e:
            return False, f"無法連線至小電視 ({e})，檔案已安全暫存於 NB，待連線後可一鍵續傳"

        # 2. 確保目標資料夾存在
        remote_dir = os.path.dirname(remote_path).replace("\\", "/")
        try:
            mkdir_url = f"{cubic_base}/api/system/fs/mkdir?path={urllib.parse.quote(remote_dir)}"
            urllib.request.urlopen(urllib.request.Request(mkdir_url, method="POST"), timeout=5).read()
        except Exception:
            pass

        # 3. 推送檔案至小電視（原廠前端使用 PUT /api/system/fs/upload）
        try:
            with open(local_path, "rb") as f:
                data = f.read()
            up_url = f"{cubic_base}/api/system/fs/upload?path={urllib.parse.quote(remote_path)}"
            req = urllib.request.Request(
                up_url,
                data=data,
                headers={"Content-Type": "application/octet-stream"},
                method="PUT"
            )
            with urllib.request.urlopen(req, timeout=120) as resp:
                if 200 <= resp.status < 300:
                    return True, f"已安全驗證並寫入小電視：{remote_path}"
                return False, f"小電視回傳錯誤 HTTP {resp.status}"
        except Exception as e:
            return False, f"寫入小電視時連線中斷 ({e})，已保留暫存檔可供續傳"

    def _proxy(self, method):
        parsed = urllib.parse.urlparse(self.path)
        qs = urllib.parse.parse_qs(parsed.query)
        target_base = qs.pop("target", [DEFAULT_CUBIC_URL])[0].rstrip("/")
        real_path = parsed.path[len("/proxy"):]
        target_url = f"{target_base}{real_path}?{urllib.parse.urlencode(qs, doseq=True)}" if qs else f"{target_base}{real_path}"

        body = None
        headers = {}
        if method in ("POST", "PUT"):
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length) if length > 0 else b""
            if "Content-Type" in self.headers:
                headers["Content-Type"] = self.headers["Content-Type"]

        try:
            req = urllib.request.Request(target_url, data=body, headers=headers, method=method)
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = resp.read()
                self.send_response(resp.status)
                self.send_header("Content-Type", resp.headers.get("Content-Type", "application/octet-stream"))
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        except urllib.error.HTTPError as e:
            self.send_response(e.code)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(e.read())
        except Exception as e:
            self._send_json(502, {"error": str(e), "target": target_url})


if __name__ == "__main__":
    with ThreadingCubicServer((HOST, PORT), CubicSimulatorHandler) as httpd:
        ips = get_lan_ips()
        print(f"HoloCubic WebUI Server listening on http://127.0.0.1:{PORT}")
        for ip in ips:
            print(f"Mobile LAN URL: http://{ip}:{PORT}")
        httpd.serve_forever()
