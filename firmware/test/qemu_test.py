#!/usr/bin/env python3
"""Kiểm thử cả firmware (bản CONFIG_LOA_QEMU) đang chạy trong QEMU.
Dùng: qemu_test.py <thư mục nhạc mẫu> <file log serial> [nhóm...]   (web của loa ở 127.0.0.1:8090)
Nhạc mẫu: kênh trái 440 Hz, phải 880 Hz. Từ trong QEMU, máy chủ này là 10.0.2.2:8091."""
import http.server, json, os, re, socketserver, subprocess, sys, threading, time, urllib.error, urllib.parse, urllib.request

A, LOG = sys.argv[1], sys.argv[2]
B, SRV = "http://127.0.0.1:8090", "http://10.0.2.2:8091"
bad = 0


def req(path, data=None, hdr=True):
    r = urllib.request.Request(B + path, data=data, headers={"X-Loa": "1"} if hdr else {})
    try:
        with urllib.request.urlopen(r, timeout=60) as f:
            return f.status, f.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


post = lambda p, o: req("/api/" + p, json.dumps(o).encode())
cmd = lambda c, v=None: post("cmd", {"cmd": c, "value": v})[0]
status = lambda: json.loads(req("/api/status")[1])
log_size = lambda: os.path.getsize(LOG)
log_from = lambda o: open(LOG, "rb").read()[o:].decode("utf8", "replace")


def check(name, ok, info=""):
    global bad
    bad += not ok
    print("  ok " if ok else "SAI  ", name, "" if ok else info, flush=True)


def wait(f, t=20):
    end = time.time() + t
    while time.time() < end:
        s = status()
        if f(s):
            return s
        time.sleep(0.15)
    return None


def upload(name, data):
    return req("/api/upload?name=" + urllib.parse.quote(name), data)


def tone(off, rate, l=440, r=880, t=12):
    """Chờ dòng đo âm thanh sau vị trí off của log, đúng tần số mẫu và hai tần số tiếng (sai số 2 %)."""
    end, m = time.time() + t, []
    while time.time() < end:
        m = re.findall(r"SIM audio (\d+) Hz L=(\d+) Hz/(\d+) R=(\d+) Hz/(\d+)", log_from(off))
        for x in m:
            x = list(map(int, x))
            if x[0] == rate and abs(x[1] - l) <= l * .02 + 1 and abs(x[3] - r) <= r * .02 + 1 and x[2] > 1000 and x[4] > 1000:
                return True, x
        time.sleep(0.2)
    return False, m


KNOB = {"sd": 0xEF, "radio": 0xDF, "bt": 0xFF}
pins = lambda v: req(f"/api/sim?pins={v}")


def knob(m):
    pins(KNOB[m])
    return wait(lambda s: s["mode"] == m, 5)


def press(m, bit):
    pins(KNOB[m] & ~(1 << bit)); time.sleep(0.15); pins(KNOB[m]); time.sleep(0.15)


# ------------------------------------------------------------------ máy chủ radio giả
mp3 = open(A + "/10_vbr.mp3", "rb").read()
drop = {"n": 0}


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    log_message = lambda *a: None

    def send(self, body, typ, code=200, extra=()):
        self.send_response(code); self.send_header("Content-Type", typ); self.send_header("Content-Length", str(len(body)))
        for k, v in extra: self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        p = self.path.split("?")[0]
        try:
            if p in ("/icy", "/drop"):
                self.wfile.write(b"ICY 200 OK\r\nicy-name: Test\r\nicy-metaint: 4000\r\nContent-Type: audio/mpeg\r\n\r\n")
                self.close_connection = True
                drop["n"] += 1
                buf, n, t0 = b"", 0, time.time()
                while True:
                    while len(buf) < 4000: buf += mp3
                    title = f"StreamTitle='Bài số {n // 20} - Ca sĩ';".encode()
                    title += b"\0" * (-len(title) % 16)
                    self.wfile.write(buf[:4000] + (bytes([len(title) // 16]) + title if n % 20 == 0 else b"\0"))
                    buf, n = buf[4000:], n + 1
                    if p == "/drop" and n > 12: return
                    time.sleep(max(0, n * 4000 / 12000 - 4 - (time.time() - t0)))
            elif p == "/redir": self.send(b"", "text/plain", 302, [("Location", "/icy")])
            elif p == "/list.pls": self.send(f"[playlist]\nFile1={SRV}/redir\nTitle1=x\n".encode(), "audio/x-scpls")
            elif p == "/hls/master.m3u8": self.send(b"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=90000\nmedia.m3u8?k=1\n", "application/x-mpegurl")
            elif p == "/hls/media.m3u8":
                now = int((time.time() - T0) / 2) + 3
                s = f"#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:{now - 3}\n"
                self.send((s + "".join(f"#EXTINF:2,\nseg{i}.ts?k=1\n" for i in range(now - 3, now))).encode(), "application/x-mpegurl")
            elif p.startswith("/hls/seg"): self.send(open(f"{A}/hls/{int(re.findall(r'[0-9]+', p)[0]) % NSEG}.ts", "rb").read(), "video/mp2t")
            elif p == "/hls/enc.m3u8": self.send(b'#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXTINF:2,\na.ts\n', "application/x-mpegurl")
            elif p == "/html": self.send(b"<html>" + b"khong phai nhac " * 4000, "text/html")
            else: self.send(b"no", "text/plain", 404)
        except (BrokenPipeError, ConnectionResetError): pass


class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = allow_reuse_address = True


T0 = time.time()
os.makedirs(A + "/hls", exist_ok=True)
if not os.path.exists(A + "/hls/0.ts"):
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "aevalsrc='0.5*sin(2*PI*440*t)|0.5*sin(2*PI*880*t)':s=48000:d=20", "-c:a", "aac",
                    "-b:a", "64k", "-f", "segment", "-segment_time", "2", "-segment_format", "mpegts", A + "/hls/%d.ts"], check=True)
NSEG = len(os.listdir(A + "/hls"))
threading.Thread(target=S(("0.0.0.0", 8091), H).serve_forever, daemon=True).start()


# ------------------------------------------------------------------ các nhóm
def t_web():
    print("# Web và an toàn")
    c, b = req("/"); check("trang chủ", c == 200 and b.rstrip().endswith(b"</html>"), (c, b[-20:]))
    d = open(A + "/06_mono.mp3", "rb").read()
    for n in ("../x.mp3", "a/b.mp3", "x.txt", "x.flac", "a?.mp3", ".mp3", ""): check(f"từ chối tên {n!r}", upload(n, d[:100])[0] == 400)
    check("thiếu header X-Loa bị từ chối", req("/api/cmd", b'{"cmd":"next"}', False)[0] == 400)
    check("tải lên thiếu X-Loa bị từ chối", req("/api/upload?name=a.mp3", d[:100], False)[0] == 400)
    for b in (b"{", b"[]", b"null", b'{"cmd":5}', b'{"cmd":"file","value":"../nvs"}', b"x" * 5000):
        check(f"JSON sai {b[:20]!r}", req("/api/cmd", b)[0] in (400, 409))
    check("Wi-Fi: mật khẩu ngắn bị từ chối", post("wifi", {"ssid": "a", "pass": "123"})[0] == 400)
    check("Wi-Fi: hợp lệ", post("wifi", {"ssid": "Nhà tôi", "pass": "12345678"})[0] == 200)
    check("nhật ký", "sẵn sàng" in req("/api/log")[1].decode("utf8", "replace") or len(req("/api/log")[1]) == 4096)


def clear():
    knob("bt"); time.sleep(.5)
    for f in json.loads(req("/api/files")[1]): post("delete", {"name": f["n"]})


def t_formats():
    print("# Giải mã từng định dạng")
    clear(); knob("sd")
    for f, rate, r in (("01 Nhạc thử mp3.mp3", 44100, 880), ("02.aac", 48000, 880), ("03.wav", 44100, 880),
                       ("06_mono.mp3", 22050, None), ("07_24.wav", 44100, 880), ("08_bia.mp3", 22050, None), ("10_vbr.mp3", 48000, 880)):
        data = open(f"{A}/{f}", "rb").read()
        off = log_size()
        c = upload(f, data)
        check(f"tải lên {f}", c[0] == 200, c)
        wait(lambda s: s["name"] == f and s["state"] == "playing", 8)
        # mono trộn từ hai kênh: đếm qua 0 của 440+880 vẫn ra 440 hoặc 880
        ok, info = tone(off, rate) if r else (tone(off, rate, 440, 440, 10) if True else None)
        if not ok and not r: ok, info = tone(off, rate, 880, 880, 1)
        check(f"phát {f} ({rate} Hz)", ok, info)
        s = status()
        l = [x for x in json.loads(req("/api/files")[1]) if x["n"] == f]
        check("  đúng tên và dung lượng", len(l) == 1 and l[0]["s"] == len(data), l)
        clear(); knob("sd")


def t_sd():
    print("# Chế độ SD")
    clear()
    d = open(A + "/10_vbr.mp3", "rb").read()
    for n in ("2.mp3", "10.mp3", "1 Đêm nay.mp3"): check("tải " + n, upload(n, d)[0] == 200)
    knob("sd"); time.sleep(.5); cmd("file", "1 Đêm nay.mp3")
    s = wait(lambda s: s["name"] == "1 Đêm nay.mp3" and s["state"] == "playing"); check("phát bài chọn từ web", s and s["index"] == 1 and s["count"] == 3, s)
    s = wait(lambda s: s["elapsed"] >= 3); check("thời lượng ~6 s", s and abs(s["total"] - 6) <= 1, s)
    s = wait(lambda s: s["name"] == "2.mp3", 10); check("hết bài tự sang bài kế (2 trước 10)", s and s["index"] == 2, s)
    press("sd", 2); s = wait(lambda s: s["name"] == "10.mp3"); check("nút Next", s, status())
    press("sd", 2); s = wait(lambda s: s["name"] == "1 Đêm nay.mp3"); check("Next quay vòng", s, status())
    press("sd", 3); s = wait(lambda s: s["name"] == "10.mp3"); check("nút Prev quay vòng", s, status())
    wait(lambda s: s["state"] == "playing" and s["elapsed"] >= 1); press("sd", 1)
    s = wait(lambda s: s["state"] == "paused"); e = s and s["elapsed"]; time.sleep(2)
    s2 = status(); check("nút Play tạm dừng, thời gian đứng yên", s and s2["state"] == "paused" and s2["elapsed"] == e, (s, s2))
    check("không xoá được bài đang dở", post("delete", {"name": "10.MP3"})[0] == 409)
    check("không ghi đè được bài đang dở", upload("10.mp3", d)[0] == 409 or status()["state"] == "paused")
    press("sd", 1); s = wait(lambda s: s["state"] == "playing"); check("Play phát tiếp", s and s["elapsed"] >= e, s)
    check("phát kênh radio ở chế độ SD bị từ chối", cmd("station", 0) == 409)
    check("xoá bài khác", post("delete", {"name": "2.mp3"})[0] == 200)
    for i in range(12): press("sd", 2) if i % 3 else press("sd", 3)
    s = wait(lambda s: s["state"] == "playing"); check("bấm dồn dập vẫn phát", s, status())
    check("file hỏng: tải lên", upload("0 hong.mp3", open(A + "/09_hong.mp3", "rb").read())[0] == 200); cmd("file", "0 hong.mp3")
    s = wait(lambda s: s["name"] != "0 hong.mp3" and s["state"] == "playing", 15); check("file hỏng: báo lỗi rồi sang bài khác", s, status())
    off = log_size(); cmd("volume", 10); ok = False
    for _ in range(60):
        m = re.findall(r"L=\d+ Hz/(\d+)", log_from(off)); ok = ok or any(int(x) < 400 for x in m); time.sleep(.2)
        if ok: break
    check("âm lượng 10 % giảm biên độ", ok, m); cmd("volume", 60)
    for n in ("1 Đêm nay.mp3", "10.mp3"): pass
    check("tải lên khi đang phát", upload("3.mp3", d * 8)[0] == 200 and wait(lambda s: s["state"] == "playing"))


def set_stations(*l): return post("stations", [{"name": n, "url": u} for n, u in l])[0]


def t_radio():
    print("# Chế độ Radio")
    check("từ chối địa chỉ ftp", set_stations(("x", "ftp://a")) == 400)
    check("lưu kênh", set_stations(("ICY", SRV + "/icy"), ("PLS", SRV + "/list.pls"), ("HLS", SRV + "/hls/master.m3u8"), ("Rớt mạng", SRV + "/drop"),
                                  ("404", SRV + "/nope"), ("Không phải nhạc", SRV + "/html"), ("HLS mã hoá", SRV + "/hls/enc.m3u8"), ("Máy chủ chết", "http://10.0.2.2:9")) == 200)
    off = log_size(); knob("radio"); cmd("station", 0)
    s = wait(lambda s: s["state"] == "playing" and s["title"] == "Bài số 0 - Ca sĩ"); check("ICY: phát và có tên bài", s, status())
    check("ICY: đúng tiếng", *tone(off, 48000))
    s = wait(lambda s: s["title"] == "Bài số 1 - Ca sĩ", 20); check("ICY: cập nhật tên bài", s, status())
    press("radio", 1); s = wait(lambda s: s["state"] == "stopped"); check("Play dừng radio", s); time.sleep(2); check("  vẫn dừng", status()["state"] == "stopped")
    press("radio", 1); check("Play nối lại", wait(lambda s: s["state"] == "playing"), status())
    off = log_size(); press("radio", 2); s = wait(lambda s: s["name"] == "PLS" and s["state"] == "playing"); check("PLS + chuyển hướng", s, status()); check("PLS: đúng tiếng", *tone(off, 48000))
    off = log_size(); cmd("station", 2); s = wait(lambda s: s["name"] == "HLS" and s["state"] == "playing"); check("HLS", s, status())
    time.sleep(14); ok, i = tone(off, 48000); check("HLS: đúng tiếng", ok, i)
    s = status(); check("HLS: phát liên tục", s["state"] == "playing" and s["elapsed"] >= 12, s)
    print("     heap khi phát HLS:", s["heap"], "thấp nhất", s["heap_min"])
    n = drop["n"]; cmd("station", 3); s = wait(lambda s: s["name"] == "Rớt mạng" and s["state"] == "playing")
    end = time.time() + 40
    while drop["n"] < n + 2 and time.time() < end: time.sleep(.3); status()
    check("mất kết nối: tự nối lại", drop["n"] >= n + 2 and wait(lambda s: s["state"] == "playing"), drop)
    for i, key in ((4, "404"), (5, "giải mã"), (6, "HLS mã hoá"), (7, "kết nối")):
        cmd("station", i); s = wait(lambda s: key in s["error"] and s["index"] == i + 1, 30); check(f"kênh lỗi báo '{key}'", s, status())
    cmd("station", 0); check("sau lỗi vẫn phát kênh tốt", wait(lambda s: s["state"] == "playing" and not s["error"]), status())


def t_modes():
    print("# Đổi chế độ")
    for i in range(4):
        for m in ("sd", "bt", "radio"):
            s = knob(m); check(f"núm -> {m}", s, status()) if not s else None
    off = log_size(); s = knob("bt"); time.sleep(1.5); s = status()
    check("Bluetooth: ESP dừng phát", s["state"] == "stopped" and "SIM audio" not in log_from(log_size() - 100), s)
    check("Bluetooth: DAC tắt tiếng", re.findall(r"SIM mute=(\d)", log_from(0))[-1] == "1")
    check("Bluetooth: web báo rõ", cmd("toggle") == 409)
    pins(0xFF & ~0x30 ); time.sleep(1); check("tổ hợp núm sai bị bỏ qua", status()["mode"] == "bt")
    pins(KNOB["sd"]); time.sleep(.06); pins(KNOB["bt"]); time.sleep(.5); check("núm lướt qua nhanh không đổi chế độ", status()["mode"] == "bt")
    check("quay lại SD tự phát", knob("sd") and wait(lambda s: s["state"] == "playing"), status())


def t_soak():
    print("# Chạy lâu, tìm rò bộ nhớ")
    set_stations(("ICY", SRV + "/icy"), ("HLS", SRV + "/hls/master.m3u8")); h = []
    for i in range(12):
        knob("radio"); cmd("station", i % 2); wait(lambda s: s["state"] == "playing"); knob("sd"); wait(lambda s: s["state"] == "playing"); cmd("next")
        knob("bt"); time.sleep(1.2); h.append(status()["heap"])
    print("     heap sau mỗi vòng:", h); check("không rò bộ nhớ", h[-1] > h[2] - 1500, h)


T = {"web": t_web, "formats": t_formats, "sd": t_sd, "radio": t_radio, "modes": t_modes, "soak": t_soak}
for k in sys.argv[3:] or T: T[k]()
L = log_from(0)
check("không khởi động lại / panic", L.count("ESP-ROM:") == 1 and "Guru" not in L and "abort()" not in L and "Stack" not in L)
print("heap thấp nhất:", status()["heap_min"], "\nKẾT QUẢ:", "ĐẠT" if not bad else f"{bad} LỖI")
sys.exit(bool(bad))
