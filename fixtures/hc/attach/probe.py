#!/usr/bin/env python3
"""Watch-only framed attach to a scratch terminal: record every frame for a while.

usage: probe.py <terminal> <seconds> <out.bin> [--resumed false] [--size COLSxROWS] [--type HEX]
Writes nothing to the terminal unless --type is given (used only to act as "the desk").
"""
import json, os, select, socket, struct, sys, time

SOCK = f"/run/user/{os.getuid()}/herdr-core/default.sock"


def frame(ch, kind, payload):
    return struct.pack("<IBI", ch, kind, len(payload)) + payload


class Conn:
    def __init__(self):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(SOCK)
        self.buf = b""

    def fill(self, timeout=None):
        r, _, _ = select.select([self.s], [], [], timeout)
        if not r:
            return True
        chunk = self.s.recv(1 << 16)
        if not chunk:
            return False
        self.buf += chunk
        return True

    def line(self):
        while b"\n" not in self.buf:
            assert self.fill()
        l, self.buf = self.buf.split(b"\n", 1)
        return l

    def frame(self):
        if len(self.buf) < 9:
            return None
        c, k, n = struct.unpack("<IBI", self.buf[:9])
        if len(self.buf) < 9 + n:
            return None
        p = self.buf[9:9 + n]
        self.buf = self.buf[9 + n:]
        return c, k, p


def main():
    t, secs, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
    a = sys.argv
    resumed = not ("--resumed" in a and a[a.index("--resumed") + 1] == "false")
    size = tuple(map(int, a[a.index("--size") + 1].split("x"))) if "--size" in a else None
    typed = bytes.fromhex(a[a.index("--type") + 1]) if "--type" in a else None
    c = Conn()
    c.s.sendall((json.dumps({"jsonrpc": "2.0", "id": 1, "method": "hello", "params": {"generation": 1, "framed": True, "resize_notifications": "--notify" in sys.argv}}) + "\n").encode())
    print("hello:", c.line().decode()[:120])
    t0 = time.monotonic()
    log = open(out, "wb")
    kinds = {}

    def record(fr):
        ch, k, p = fr
        kinds[(ch, k)] = kinds.get((ch, k), 0) + 1
        log.write(struct.pack("<dIBI", time.monotonic() - t0, ch, k, len(p)) + p)
        if ch != 0 and k != 0:
            print(f"{time.monotonic()-t0:6.2f}s ch{ch} kind{k}:", p[:200])

    def call(i, method, params):
        c.s.sendall(frame(0, 0, json.dumps({"jsonrpc": "2.0", "id": i, "method": method, "params": params}).encode()))
        while True:
            fr = c.frame()
            if fr is None:
                assert c.fill()
                continue
            if fr[0] == 0 and fr[1] == 0:
                v = json.loads(fr[2])
                if v.get("id") == i:
                    return v
                print("ch0:", fr[2][:200])
            else:
                record(fr)

    facts = call(2, "terminal.get", {"terminal": t})["result"]
    cols, rows = size or (facts["cols"], facts["rows"])
    print("get:", cols, rows)
    att = call(3, "terminal.attach", {"terminal": t, "cols": cols, "rows": rows, "resumed": resumed})
    r = att.get("result")
    if not r:
        print("attach error:", att); return
    print("attach:", {k: r.get(k) for k in ("channel", "automatic_input", "resize_notifications")})
    ch = r["channel"]
    if typed:
        c.s.sendall(frame(ch, 0, typed))
    end = time.monotonic() + secs
    while time.monotonic() < end:
        fr = c.frame()
        if fr is None:
            if not c.fill(0.2):
                print("closed by core"); break
            continue
        if fr[0] == 0:
            print(f"{time.monotonic()-t0:6.2f}s ch0:", fr[2].decode(errors="replace")[:300])
        record(fr)
    print("frame counts (channel, kind):", kinds)
    c.s.sendall(frame(ch, 2, b""))
    c.s.close()


main()
