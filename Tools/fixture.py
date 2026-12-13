"""Loopback-only Frigate simulator. No user data, camera URLs or saved passwords."""
import base64
import hashlib
import json
import math
import secrets
import ssl
import tempfile
import struct
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse, parse_qs

ROOT = Path(__file__).resolve().parents[1] / ".build" / "fixture"
ROOT.mkdir(exist_ok=True, parents=True)
SESSIONS = set()
OFFLINE = threading.Event()
TRACK_GAP = threading.Event()
BADSOURCE = "yard_preview"
NAMES = ["nursery", "yard", "patio"]
SILENT = {BADSOURCE, "patio", "patio_sub"}
COUNTS = {}
LOCK = threading.Lock()


def ff(*args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], cwd=ROOT, check=True)


def segments(name):
    data = (ROOT / name).read_bytes()
    pos = start = 0
    chunks = []
    while pos + 8 <= len(data):
        size, tag = struct.unpack_from(">I4s", data, pos)
        assert size >= 8
        if tag == b"moof":
            chunks.append(data[start:pos])
            start = pos
        elif tag == b"mfra":
            break
        pos += size
    chunks.append(data[start:pos])
    return chunks


MEDIA = {}
for camera, hz, image in [("nursery", 440, "testsrc2"), ("yard", 660, "smptebars")]:
    video = ["-f", "lavfi", "-i", f"{image}=size=640x360:rate=15"]
    audio = ["-f", "lavfi", "-i", f"sine=frequency={hz}:sample_rate=48000"]
    x264 = ["-c:v", "libx264", "-preset", "ultrafast", "-tune", "zerolatency", "-g", "15",
            "-vf", "drawbox=x=0:y=0:w=90:h=16:color=white:t=fill:enable='lt(mod(t,1),0.5)'"]
    aac = ["-af", "volume=0.12", "-c:a", "aac", "-b:a", "64k"]
    flags = ["-movflags", "frag_every_frame+empty_moov+default_base_moof"]
    ff(*video, "-t", "4", *x264, *flags, camera + ".mp4")
    ff(*audio, "-t", "4", *aac, *flags, camera + ".m4a")
    ff(*video, "-frames:v", "1", camera + ".jpg")
    ff(*video, *audio, "-t", "16", *x264, *aac, "-f", "hls", "-hls_time", "2", "-hls_segment_type", "fmp4",
       "-hls_fmp4_init_filename", camera + "init.mp4", "-hls_playlist_type", "vod", camera + ".m3u8")
    MEDIA[camera] = [segments(camera + ".mp4"), segments(camera + ".m4a")]


# Photo fixtures. These high-resolution mappings have no audio, so
# automatic live playback still prefers the 640x360 sound-capable feed.
for source, color, size in [("red+hd", "red", "1920x1080"), ("blue_hd", "blue", "1280x720")]:
    ff("-f", "lavfi", "-i", f"color=c={color}:s={size}:r=5", "-t", "2",
       "-c:v", "libx264", "-preset", "ultrafast", "-tune", "zerolatency", "-g", "5",
       *flags, source+".mp4")
    MEDIA[source] = [segments(source+".mp4"), None]
if "libx265" in subprocess.check_output(["ffmpeg", "-hide_banner", "-encoders"], text=True):
    ff("-f", "lavfi", "-i", "color=c=green:s=1024x576:r=5", "-t", "1", "-c:v", "libx265",
       "-x265-params", "log-level=error:pools=1:bframes=0:keyint=5", "-tag:v", "hvc1", *flags, "green.mp4")
    MEDIA["green"] = [segments("green.mp4"), None]

# Valid silent AAC packets are healthy audio, distinct from video-only sources.
ff("-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono", "-t", "4", *aac, *flags, "quiet.m4a")
MEDIA["quiet"] = [None, segments("quiet.m4a")]
MEDIA["stall_photo"] = [MEDIA["nursery"][0], None]

# Independent third listener for the full-screen handoff tests.
ff("-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000", "-t", "4",
   "-af", "volume=0.12", "-c:a", "aac", "-b:a", "64k",
   "-movflags", "frag_every_frame+empty_moov+default_base_moof", "den.m4a")
MEDIA["den"] = [MEDIA["yard"][0], segments("den.m4a")]

for label, codec in [("voice", "flac"), ("voice_opus", "libopus")]:
    ff("-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", "-t", "4", "-af", "volume=0.1",
       "-c:a", codec, "-sample_fmt", "s16", "-strict", "-2", "-movflags", "frag_every_frame+empty_moov+default_base_moof", label+".mp4")
    MEDIA[label] = [None, segments(label + ".mp4")]


def crc(data, width, poly):
    value = 0
    for byte in data:
        value ^= byte << (width - 8)
        for _ in range(8):
            value = (value << 1) ^ (poly if value & (1 << (width-1)) else 0)
    return value & ((1 << width) - 1)


def box(kind, data):
    return struct.pack(">I4s", len(data) + 8, kind) + data


def verbatim(index):
    # Same one-packet-per-fragment profile as go2rtc G.711 to mono PCM.
    start = index*960
    stamp = chr(start).encode("utf8")
    header = bytes([0xff, 0xf9, 0x7a, 8]) + stamp + struct.pack(">H",959)
    samples = [round(550*math.sin(2*math.pi*440*n/48000)) for n in range(start,start+960)]
    frame = header + bytes([crc(header,8,7),2]) + struct.pack(">960h", *samples)
    frame += struct.pack(">H", crc(frame,16,0x8005))
    mfhd = box(b"mfhd", struct.pack(">II", 0, index+1))
    tfhd = box(b"tfhd", struct.pack(">IIIII", 0x20038, 1, 960, len(frame), 0x02000000))
    tfdt = box(b"tfdt", struct.pack(">IQ", 1 << 24, start))
    trun = box(b"trun", struct.pack(">III", 1, 1, 108))
    return box(b"moof", mfhd + box(b"traf", tfhd + tfdt + trun)) + box(b"mdat", frame)


MEDIA["voice"][1] = [MEDIA["voice"][1][0]] + [verbatim(index) for index in range(50)]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def response(self, data=b"", mime="application/json", code=200, **headers):
        if not isinstance(data, bytes):
            data = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        for key, value in headers.items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(data)

    def count_route(self):
        # Only count known synthetic routes. Never record arbitrary paths,
        # headers, secrets or request bodies. Check the original target,
        # as BaseHTTPRequestHandler can remove repeated leading slashes.
        target = self.requestline.split(" ")[1]
        raw_path, sep, query = target.partition("?")
        for prefix in ("", "/photos", "/frigate", "/front%20door/frigate", "/front%2Fdoor"):
            for route in ("/api/auth/first_time_login", "/api/login", "/api/profile", "/api/config",
                          "/live/mse/api/ws", "/api/nursery/recordings", "/api/review", "/vod/nursery/start/"):
                if raw_path == prefix + route or (route.startswith("/vod/") and raw_path.startswith(prefix + route)):
                    key = self.command + " " + prefix + route
                    with LOCK:
                        COUNTS[key] = COUNTS.get(key, 0) + 1
                    self.path = raw_path[len(prefix):] + sep + query
                    return

    def do_POST(self):
        self.count_route()
        body = self.rfile.read(min(int(self.headers.get("Content-Length", 0)), 16384))
        if self.server is redirect_target or self.path in ("/missing/api/login", "/html/api/login"):
            with LOCK:
                COUNTS["unexpected-post"] = COUNTS.get("unexpected-post", 0) + 1
            return self.response(code=400)
        if self.path == "/redirect/api/login":
            return self.response(code=307, Location=f"http://127.0.0.1:{redirect_target.server_port}/sink")
        if self.path == "/unavailable/api/login":
            return self.response(code=503)
        if self.path == "/rejected/api/login":
            return self.response(code=401)
        if self.path not in ("/api/login", "/older/api/login"):
            return self.response(code=404)
        info = json.loads(body)
        if not (info.get("user") and info.get("password")):
            return self.response(code=401)
        token = secrets.token_urlsafe(30)
        SESSIONS.add(token)
        self.response(**{"Set-Cookie": f"frigate_token={token}; Path=/; HttpOnly; SameSite=Lax"})

    def do_GET(self):
        self.count_route()
        url = urlparse(self.path)
        path = url.path
        args = parse_qs(url.query)
        if path in ("/api/auth/first_time_login", "/redirect/api/auth/first_time_login",
                    "/unavailable/api/auth/first_time_login", "/rejected/api/auth/first_time_login"):
            return self.response({"admin_first_time_login": False})
        if path == "/html/api/auth/first_time_login":
            return self.response(b"<html>Other server</html>", mime="text/html")
        if path.startswith("/missing/"):
            return self.response(code=404)
        if path == "/older/api/login":
            return self.response(code=405, Allow="POST")
        if path == "/fixture":
            if "drop" in args:
                OFFLINE.set()
                threading.Timer(3, OFFLINE.clear).start()
            if "missing_track" in args:
                if args["missing_track"] == ["1"]:
                    TRACK_GAP.set()
                    threading.Timer(12, TRACK_GAP.clear).start()
                else:
                    TRACK_GAP.clear()
            if "expire" in args:
                SESSIONS.clear()
            with LOCK:
                return self.response(dict(COUNTS, hevc=int("green" in MEDIA)))
        if self.headers.get("Cookie", "").removeprefix("frigate_token=") not in SESSIONS:
            return self.response(code=401)
        if path == "/api/profile":
            return self.response({"role": "viewer", "allowed_cameras": NAMES})
        if path == "/api/config" and urlparse(self.requestline.split()[1]).path == "/photos/api/config":
            return self.response({"cameras": {
                "nursery": {"live": {"streams": {"A": "nursery", "B": "red+hd"}}},
                "yard": {"ui": {"order": 1}, "live": {"streams": {"A": "yard", "B": "blue_hd"}}},
                "patio": {"ui": {"order": 2}, "live": {"streams": {"A": "patio", "B": "missing_hd"}}},
                "private": {"live": {"streams": {"Private": "other_camera"}}}}})
        if path == "/api/config":
            return self.response({"version": "0.18.0", "cameras": {
                "nursery": {"enabled": True, "live": {"streams": {"Main": "nursery"}}},
                "yard": {"enabled": True, "friendly_name": "Back yard", "ui": {"order": 1},
                         "live": {"streams": {"Economy": BADSOURCE, "Main": "yard"}}},
                "patio": {"enabled": True, "ui": {"order": 2}, "record": {"enabled": False},
                          "live": {"streams": {"Economy": "patio_sub", "Main": "patio"}}},
                "private": {"enabled": True}, "disabled": {"enabled": False}}})
        if path == "/api/review":
            camera = args["cameras"][0]
            if camera == "yard":
                return self.response([])
            if camera != "nursery":
                return self.response(code=403)
            start = float(args["after"][0])
            return self.response([
                {"camera": camera, "start_time": start+3000, "end_time": start+3045,
                 "data": {"audio": ["bark"], "objects": []}},
                {"camera": camera, "start_time": start+2700, "end_time": start+2745,
                 "data": {"audio": [], "objects": ["person"]}},
                {"camera": "other", "start_time": start+2700, "end_time": start+2745,
                 "data": {"audio": ["other"], "objects": []}}])
        if path == "/live/mse/api/ws":
            return self.websocket(args["src"][0])
        for camera in NAMES:
            if path == f"/api/{camera}/latest.jpg":
                image = "yard" if camera == "patio" else camera
                return self.response((ROOT / f"{image}.jpg").read_bytes(), "image/jpeg")
            if path == f"/api/{camera}/recordings":
                start = float(args["after"][0])
                if float(args["before"][0]) - start > 300:
                    if camera == "patio":
                        return self.response(code=403)
                    if camera == "yard":
                        return self.response([])
                    return self.response([
                        {"start_time": start+i*30, "end_time": start+i*30+30,
                         "motion": 8 if i in (51, 52, 90) else 0,
                         "objects": 1 if i == 90 else 0}
                        for i in range(120) if i not in range(54, 72)])
                return self.response([{"start_time": start, "end_time": start+16}])
            if path.startswith(f"/vod/{camera}/start/"):
                name = path.split("/")[-1]
                if name == "master.m3u8":
                    name = camera + ".m3u8"
                if not name.startswith(camera) or not (ROOT/name).is_file():
                    return self.response(code=404)
                mime = "application/vnd.apple.mpegurl" if name.endswith(".m3u8") else "video/mp4"
                return self.response((ROOT/name).read_bytes(), mime)
        return self.response(code=404)

    def frame(self, data, op=2):
        size = len(data)
        length = bytes([size]) if size < 126 else struct.pack(">BH", 126, size) if size < 65536 else struct.pack(">BQ", 127, size)
        self.wfile.write(bytes([128 | op]) + length + data)

    def websocket(self, source):
        self.close_connection = True
        key = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        self.end_headers()
        _, length = self.rfile.read(2)
        mask = self.rfile.read(4)
        packet = self.rfile.read(length & 127)
        offer = json.loads(bytes(c ^ mask[i % 4] for i, c in enumerate(packet)))
        assert offer["type"] == "mse"
        sound = "avc1" not in offer["value"]
        label = source + ("_audio" if sound else "_video")
        with LOCK:
            COUNTS["requests_" + label] = COUNTS.get("requests_" + label, 0) + 1
        if source == "missing_hd" or source == "other_camera" or (source == "green" and source not in MEDIA):
            self.frame(json.dumps({"type": "error", "value": "stream not found"}).encode(), 1)
            return
        if source in ("red+hd", "blue_hd", "green") and sound:
            self.frame(json.dumps({"type": "error", "value": "no audio"}).encode(), 1)
            return
        if source == "nursery" and sound and TRACK_GAP.is_set():
            with LOCK:
                COUNTS["temporary_no_audio"] = COUNTS.get("temporary_no_audio", 0) + 1
            self.frame(json.dumps({"type": "error", "value": "streams: codecs not matched"}).encode(), 1)
            return
        if source in SILENT and sound:
            with LOCK:
                COUNTS["video_only_rejected"] = COUNTS.get("video_only_rejected", 0) + 1
            if source == "patio":
                self.frame(json.dumps({"type":"error", "value":"streams: codecs not matched"}).encode(), 1)
                return
            # A camera that offers only video must never show as listening.
            self.frame(json.dumps({"type": "mse", "value": 'video/mp4; codecs="avc1.640029"'}).encode(), 1)
            self.frame(MEDIA["yard"][0][0])
            return
        camera = "yard" if source in SILENT else source
        codec = {"voice": "flac", "voice_opus": "opus"}.get(camera, "mp4a.40.2" if sound else "avc1.42c01e")
        step = {"flac": 960/48000, "opus": 960/48000}.get(codec, 1024/48000 if sound else 1/15)
        if source in ("red+hd", "blue_hd", "green"):
            step = 1/5
            if source == "green":
                codec = "hvc1.1.6.L153.B0"
        chunks = MEDIA[camera][int(sound)]
        with LOCK:
            COUNTS[label] = COUNTS.get(label, 0) + 1
            COUNTS["max_" + label] = max(COUNTS.get("max_" + label, 0), COUNTS[label])
        try:
            self.frame(json.dumps({"type": "mse", "value": f'video/mp4; codecs="{codec}"'}).encode(), 1)
            self.frame(chunks[0])
            if source == "stall_photo":
                # A valid offer and dimensions, but no new video sample.
                time.sleep(6)
                return
            clock = time.monotonic()
            while not ((OFFLINE.is_set() or TRACK_GAP.is_set()) and camera == "nursery" and sound):
                for chunk in chunks[1:]:
                    if (OFFLINE.is_set() or TRACK_GAP.is_set()) and camera == "nursery" and sound:
                        return
                    self.frame(chunk)
                    clock += step
                    time.sleep(max(0, clock-time.monotonic()))
        except (ConnectionError, OSError):
            pass
        finally:
            with LOCK:
                COUNTS[label] -= 1


# A second listener exercises Frigate-style self-signed TLS. Its throwaway
# private key is removed before serving. This never modifies device trust.
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
with tempfile.TemporaryDirectory() as temporary:
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=127.0.0.1",
                    "-days", "1", "-keyout", "key.pem", "-out", "cert.pem"],
                   cwd=temporary, check=True, stderr=subprocess.DEVNULL)
    context.load_cert_chain(Path(temporary) / "cert.pem", Path(temporary) / "key.pem")
tls = ThreadingHTTPServer(("127.0.0.1", 18972), Handler)
tls.socket = context.wrap_socket(tls.socket, server_side=True)
plain = ThreadingHTTPServer(("127.0.0.1", 18971), Handler)
# A different loopback port makes a distinct origin. Count unexpected
# requests without storing or logging any request content.
redirect_target = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=redirect_target.serve_forever, daemon=True).start()
threading.Thread(target=tls.serve_forever, daemon=True).start()
print("Synthetic fixture ready on loopback ports 18971 and 18972. Use disposable, nonempty text only.", flush=True)
try:
    plain.serve_forever()
except KeyboardInterrupt:
    pass
finally:
    redirect_target.shutdown()
    redirect_target.server_close()
    tls.shutdown()
    tls.server_close()
    plain.server_close()
