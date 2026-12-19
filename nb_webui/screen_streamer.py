"""
HoloCubic Crystal 30 FPS Screen/Emulator Streamer
擷取本機螢幕或遊戲視窗區域 -> 裁切縮放 320x240 JPEG ->
1) 提供 HTTP MJPEG 即時串流 (http://0.0.0.0:8766/stream.mjpeg)
2) 支援 UDP 320x240 JPEG 推流 (給小電視接收端)
3) 支援錄製標準 30 FPS .mjpeg 影片檔，直接透過安全上傳送進小電視 /sd/videos/
"""
import argparse
import http.server
import io
import os
import socket
import socketserver
import threading
import time
import mss
from PIL import Image

TARGET_W = 320
TARGET_H = 240
TARGET_FPS = 30
FRAME_INTERVAL = 1.0 / TARGET_FPS


def resize_frame(img: Image.Image, mode: str = "fill") -> Image.Image:
    src_w, src_h = img.size
    if mode == "fit":
        scale = min(TARGET_W / src_w, TARGET_H / src_h)
        nw, nh = max(1, int(src_w * scale)), max(1, int(src_h * scale))
        resized = img.resize((nw, nh), Image.Resampling.NEAREST)
        canvas = Image.new("RGB", (TARGET_W, TARGET_H), (0, 0, 0))
        canvas.paste(resized, ((TARGET_W - nw) // 2, (TARGET_H - nh) // 2))
        return canvas
    else:
        scale = max(TARGET_W / src_w, TARGET_H / src_h)
        nw, nh = max(1, int(src_w * scale)), max(1, int(src_h * scale))
        resized = img.resize((nw, nh), Image.Resampling.NEAREST)
        left = (nw - TARGET_W) // 2
        top = (nh - TARGET_H) // 2
        return resized.crop((left, top, left + TARGET_W, top + TARGET_H))


def capture_one_jpeg(sct: mss.mss, region: dict, mode: str = "fill", quality: int = 75) -> bytes:
    raw = sct.grab(region)
    img = Image.frombytes("RGB", raw.size, raw.bgra, "raw", "BGRX")
    out = resize_frame(img, mode=mode)
    buf = io.BytesIO()
    out.save(buf, format="JPEG", quality=quality, optimize=False)
    return buf.getvalue()


class MJPEGServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True


def make_handler(state: dict):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.path == "/stream.mjpeg":
                self.send_response(200)
                self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                try:
                    while state["running"]:
                        frame = state.get("latest_jpeg")
                        if frame:
                            self.wfile.write(b"--frame\r\nContent-Type: image/jpeg\r\nContent-Length: "
                                             + str(len(frame)).encode() + b"\r\n\r\n" + frame + b"\r\n")
                        time.sleep(FRAME_INTERVAL)
                except Exception:
                    pass
            elif self.path == "/snapshot.jpg":
                frame = state.get("latest_jpeg") or b""
                self.send_response(200)
                self.send_header("Content-Type", "image/jpeg")
                self.send_header("Content-Length", str(len(frame)))
                self.end_headers()
                self.wfile.write(frame)
            else:
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(b"<h3>HoloCubic 30FPS Streamer</h3><img src='/stream.mjpeg' width='320' height='240'/>")
    return Handler


def run_capture_loop(state: dict, mode: str, quality: int, udp_target=None, record_path=None, record_seconds=0):
    udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM) if udp_target else None
    rec_file = open(record_path, "wb") if record_path else None
    start_ts = time.time()
    frames = 0

    with mss.MSS() as sct:
        mon = sct.monitors[1]
        # 若為高解析螢幕，預設擷取中央 1280x960 遊戲區以確保穩定 30 FPS
        w, h = mon["width"], mon["height"]
        if w > 1280 and h > 960:
            region = {
                "left": mon["left"] + (w - 1280) // 2,
                "top": mon["top"] + (h - 960) // 2,
                "width": 1280,
                "height": 960,
            }
        else:
            region = mon
        while state["running"]:
            t0 = time.perf_counter()
            jpeg = capture_one_jpeg(sct, region, mode=mode, quality=quality)
            state["latest_jpeg"] = jpeg
            frames += 1

            if udp_sock and udp_target and len(jpeg) <= 65000:
                udp_sock.sendto(jpeg, udp_target)

            if rec_file:
                rec_file.write(jpeg)
                if record_seconds > 0 and (time.time() - start_ts) >= record_seconds:
                    break

            elapsed = time.perf_counter() - t0
            sleep_for = FRAME_INTERVAL - elapsed
            if sleep_for > 0:
                time.sleep(sleep_for)

    if rec_file:
        rec_file.close()
    if udp_sock:
        udp_sock.close()
    state["fps_measured"] = frames / max(0.001, time.time() - start_ts)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="HoloCubic 30 FPS 320x240 Streamer")
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--mode", choices=["fill", "fit"], default="fill")
    parser.add_argument("--quality", type=int, default=75)
    parser.add_argument("--udp-host", type=str, default="")
    parser.add_argument("--udp-port", type=int, default=9000)
    parser.add_argument("--record", type=str, default="", help="錄製為 30FPS .mjpeg 檔案路徑")
    parser.add_argument("--seconds", type=float, default=0, help="錄製秒數 (0=持續串流)")
    args = parser.parse_args()

    state = {"running": True, "latest_jpeg": None}
    udp_target = (args.udp_host, args.udp_port) if args.udp_host else None

    if args.record and args.seconds > 0:
        run_capture_loop(state, args.mode, args.quality, udp_target, args.record, args.seconds)
        print(f"Recorded {args.seconds}s 30FPS MJPEG to {args.record} (avg {state.get('fps_measured', 0):.1f} FPS)")
    else:
        t = threading.Thread(target=run_capture_loop, args=(state, args.mode, args.quality, udp_target), daemon=True)
        t.start()
        with MJPEGServer(("0.0.0.0", args.port), make_handler(state)) as srv:
            print(f"30 FPS 320x240 MJPEG stream running at http://127.0.0.1:{args.port}/stream.mjpeg")
            srv.serve_forever()
