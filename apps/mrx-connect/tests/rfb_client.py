#!/usr/bin/env python3
"""Test client for MRX Connect's remote desktop: speaks WebSocket over TLS, then the RFB (VNC) protocol the way noVNC does.
Usage: rfb_client.py URL PASSWORD   (prints RESULT lines; exit code 0 when everything held)"""
import ssl, socket, base64, hashlib, os, struct, sys
from urllib.parse import urlparse
try:
    from Crypto.Cipher import DES
except ImportError:      # some distributions ship pycryptodome as Cryptodome
    from Cryptodome.Cipher import DES

url, password = sys.argv[1], sys.argv[2]
u = urlparse(url)
host, port = u.hostname, u.port
token = u.path.split('/')[1]
ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
fails = 0
def result(name, ok, extra=""):
    global fails
    print(("PASS  " if ok else "FAIL  ") + name + (f" ({extra})" if extra else ""))
    if not ok: fails += 1

def connect():
    s = ctx.wrap_socket(socket.create_connection((host, port), timeout=10), server_hostname=host)
    return s

def http(path, extra="", headers_only=True):
    s = connect()
    s.sendall(f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\n{extra}Connection: close\r\n\r\n".encode())
    data = b""
    while True:
        chunk = s.recv(65536)
        if not chunk: break
        data += chunk
    s.close()
    head, _, body = data.partition(b"\r\n\r\n")
    status = int(head.split(b" ")[1]) if head else 0
    return status, head.decode(errors="replace"), body, s.version() if False else None

def ws_open(path, origin=None, key=None):
    s = connect()
    key = key or base64.b64encode(os.urandom(16)).decode()
    req = f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: binary\r\n"
    if origin: req += f"Origin: {origin}\r\n"
    s.sendall((req + "\r\n").encode())
    data = b""
    while b"\r\n\r\n" not in data:
        c = s.recv(4096)
        if not c: break
        data += c
    head, _, rest = data.partition(b"\r\n\r\n")
    status = int(head.split(b" ")[1])
    accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
    return s, status, head.decode(), rest, accept

class WS:
    def __init__(self, s, buf=b""): self.s, self.buf = s, buf
    def send(self, payload):
        mask = os.urandom(4)
        n = len(payload)
        hdr = bytes([0x82]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n))
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))
    def _need(self, n):
        while len(self.buf) < n:
            c = self.s.recv(65536)
            if not c: raise EOFError
            self.buf += c
    def recv_msg(self):
        self._need(2)
        n = self.buf[1] & 0x7F; i = 2
        if n == 126: self._need(4); n = struct.unpack(">H", self.buf[2:4])[0]; i = 4
        elif n == 127: self._need(10); n = struct.unpack(">Q", self.buf[2:10])[0]; i = 10
        self._need(i + n)
        payload = self.buf[i:i + n]; self.buf = self.buf[i + n:]
        return payload
    def read_exact(self, n):
        out = b""
        while len(out) < n:
            if not hasattr(self, "pending") or not self.pending: self.pending = self.recv_msg()
            take = self.pending[:n - len(out)]; out += take; self.pending = self.pending[len(take):]
        return out

def vnc_key(pw):
    k = pw.encode()[:8].ljust(8, b"\0")
    return bytes(int(f"{b:08b}"[::-1], 2) for b in k)   # RFB reverses the bits of every key byte

def rfb_login(path, pw):
    s, status, head, rest, accept = ws_open(path, origin=f"https://{host}:{port}")
    assert status == 101, f"upgrade status {status}"
    assert accept in head, "Sec-WebSocket-Accept mismatch"
    ws = WS(s, rest)
    banner = ws.read_exact(12)
    ws.send(banner)                                   # same version back
    ntypes = ws.read_exact(1)[0]
    types = list(ws.read_exact(ntypes))
    if 2 not in types: return banner, types, None, None
    ws.send(bytes([2]))
    challenge = ws.read_exact(16)
    ws.send(DES.new(vnc_key(pw), DES.MODE_ECB).encrypt(challenge))
    res = struct.unpack(">I", ws.read_exact(4))[0]
    if res != 0: return banner, types, res, None
    ws.send(bytes([1]))                               # ClientInit: shared
    w, h = struct.unpack(">HH", ws.read_exact(4))
    ws.read_exact(16)                                 # pixel format
    nlen = struct.unpack(">I", ws.read_exact(4))[0]
    name = ws.read_exact(nlen).decode(errors="replace")
    s.close()
    return banner, types, res, (w, h, name)

# --- plain HTTP side ---------------------------------------------------------------
st, head, body, _ = http(f"/{token}/vnc.html")
result("viewer page served under the token", st == 200 and b"noVNC" in body, f"{st}, {len(body)} bytes")
st, head, body, _ = http("/vnc.html")
result("no token: nothing is served", st == 404)
st, head, body, _ = http("/wrongtoken/vnc.html")
result("wrong token: nothing is served", st == 404)
st, head, body, _ = http(f"/{token}/core/rfb.js")
result("JavaScript has a module-safe MIME type", st == 200 and "text/javascript" in head.lower())
st, head, body, _ = http(f"/{token}/../../etc/passwd")
result("path traversal refused", st == 404)
st, head, body, _ = http(f"/{token}/vnc.html")
result("hardening headers present", "x-frame-options: deny" in head.lower() and "referrer-policy: no-referrer" in head.lower())

# --- every bundled noVNC file is reachable -----------------------------------------------
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "third_party", "novnc")
missing = []
count = 0
for dp, _, files in os.walk(root):
    for f in files:
        rel = os.path.relpath(os.path.join(dp, f), root).replace(os.sep, "/")
        st, _, body, _ = http(f"/{token}/{rel}")
        count += 1
        if st != 200 or len(body) != os.path.getsize(os.path.join(dp, f)): missing.append(rel)
result(f"all {count} bundled noVNC files served intact", not missing, ", ".join(missing[:3]))

# --- WebSocket side ---------------------------------------------------------------------------
s, status, *_ = ws_open(f"/{token}/ws", origin="https://evil.example")
result("cross-site Origin refused", status == 403, str(status)); s.close()
s, status, *_ = ws_open(f"/nope/ws", origin=f"https://{host}:{port}")
result("WebSocket without token refused", status == 404, str(status)); s.close()

banner, types, res, info = rfb_login(f"/{token}/ws", password)
result("RFB banner arrives through the WebSocket", banner.startswith(b"RFB 003."), banner.decode().strip())
result("VNC password login succeeds", res == 0, f"security result {res}")
result("framebuffer size reported", info is not None and info[0] > 0 and info[1] > 0, str(info))
banner, types, res, info = rfb_login(f"/{token}/ws", "WRONGPW1")
result("wrong VNC password refused", res == 1, f"security result {res}")

# --- TLS -----------------------------------------------------------------------------------------------
s = connect()
result("TLS 1.2 or newer", s.version() in ("TLSv1.2", "TLSv1.3"), s.version()); s.close()
try:
    plain = socket.create_connection((host, port), timeout=3)
    plain.sendall(b"GET / HTTP/1.1\r\n\r\n"); plain.settimeout(3)
    data = plain.recv(100)
    result("plain-text HTTP gets no content", b"HTTP/1.1 200" not in data)
except Exception:
    result("plain-text HTTP gets no content", True)
sys.exit(1 if fails else 0)
