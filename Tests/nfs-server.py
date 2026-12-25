# A small NFSv3 server for the tests (RFC 1813, RFC 5531): read-only, one export,
# TCP. MOUNT and NFS answer on one port, and the portmapper on 111 says so, which
# is why it has to be started with sudo.
#
#   sudo python3 Tests/nfs-server.py <folder> [export] [port]
#
# An export whose name begins with /sleepy is the same folder on a NAS that has
# stopped its disks: the first to ask starts them, and nobody gets in for SPIN
# seconds.
import os, socket, struct, sys, threading, time

ROOT = sys.argv[1]
EXPORT = sys.argv[2] if len(sys.argv) > 2 else "/media"
PORT = int(sys.argv[3]) if len(sys.argv) > 3 else 2049

handles = {}   # fh bytes -> path
ids = {}       # path -> fh bytes
def fh_for(path):
    path = os.path.normpath(path)
    if path not in ids:
        fh = struct.pack(">Q", len(ids) + 1) + b"panura!!"
        ids[path] = fh; handles[fh] = path
    return ids[path]

class R:
    def __init__(s, b): s.b, s.p = b, 0
    def u32(s): v = struct.unpack_from(">I", s.b, s.p)[0]; s.p += 4; return v
    def u64(s): v = struct.unpack_from(">Q", s.b, s.p)[0]; s.p += 8; return v
    def fixed(s, n): v = s.b[s.p:s.p+n]; s.p += n + (-n % 4); return v
    def opaque(s): return s.fixed(s.u32())
    def string(s): return s.opaque().decode()

def u32(v): return struct.pack(">I", v)
def u64(v): return struct.pack(">Q", v)
def opaque(b): return u32(len(b)) + b + b"\0" * (-len(b) % 4)
def fattr(path):
    st = os.stat(path); d = os.path.isdir(path)
    t = int(st.st_mtime)
    return (u32(2 if d else 1) + u32(0o755 if d else 0o644) + u32(1) + u32(0) + u32(0) +
            u64(0 if d else st.st_size) + u64(st.st_size) + u32(0) + u32(0) + u64(1) +
            u64(abs(hash(path)) & 0xffffffff) + (u32(t) + u32(0)) * 3)

def nfs(proc, a):
    if proc == 0: return b""
    if proc == 1:  # GETATTR
        p = handles.get(a.opaque())
        return u32(70) if p is None else u32(0) + fattr(p)
    if proc == 3:  # LOOKUP
        d = handles.get(a.opaque()); name = a.string()
        q = os.path.join(d, name) if d else None
        if not q or not os.path.exists(q): return u32(2) + u32(0)
        return u32(0) + opaque(fh_for(q)) + u32(1) + fattr(q) + u32(0)
    if proc == 4:  # ACCESS
        p = handles.get(a.opaque()); return u32(0) + u32(1) + fattr(p) + u32(a.u32())
    if proc == 19:  # FSINFO
        p = handles.get(a.opaque()); size = 65536
        return (u32(0) + u32(1) + fattr(p) + u32(size) + u32(size) + u32(1) + u32(size) + u32(size) + u32(1) +
                u32(size) + u64(1 << 40) + u32(1) + u32(0) + u32(0x1b))
    if proc == 6:  # READ
        p = handles.get(a.opaque()); off = a.u64(); cnt = a.u32()
        with open(p, "rb") as f: f.seek(off); data = f.read(cnt)
        eof = off + len(data) >= os.path.getsize(p)
        return u32(0) + u32(0) + u32(len(data)) + u32(1 if eof else 0) + opaque(data)
    if proc == 17:  # READDIRPLUS
        d = handles.get(a.opaque()); cookie = a.u64(); a.fixed(8)
        names = sorted(os.listdir(d))
        out = u32(0) + u32(0) + b"cookieve"
        for i, n in enumerate(names):
            if i + 1 <= cookie: continue
            q = os.path.join(d, n)
            out += u32(1) + u64(i + 10) + opaque(n.encode()) + u64(i + 1) + u32(1) + fattr(q) + u32(1) + opaque(fh_for(q))
        return out + u32(0) + u32(1)
    return None

SPIN = 6
awake = {}   # export -> when its disks are up
def mount(proc, a):
    if proc == 0: return b""
    if proc == 1:
        path = a.string().rstrip("/")
        if path.startswith("/sleepy"):
            time.sleep(max(0, awake.setdefault(path, time.time() + SPIN) - time.time()))
        elif path != EXPORT.rstrip("/"): return u32(2)
        return u32(0) + opaque(fh_for(ROOT)) + u32(1) + u32(1)
    if proc == 3: return b""  # UMNT
    if proc == 5:  # EXPORT
        return u32(1) + opaque(EXPORT.encode()) + u32(0) + u32(0)
    return None

def portmap(proc, a):
    if proc == 0: return b""
    if proc == 3:
        prog = a.u32()
        return u32(PORT if prog in (100003, 100005) else 0)
    return None

def serve(conn):
    try:
        while True:
            buf = b""
            while True:
                h = conn.recv(4, socket.MSG_WAITALL)
                if len(h) < 4: return
                n = struct.unpack(">I", h)[0]; size = n & 0x7fffffff
                chunk = b""
                while len(chunk) < size:
                    c = conn.recv(size - len(chunk))
                    if not c: return
                    chunk += c
                buf += chunk
                if n & 0x80000000: break
            a = R(buf); xid = a.u32(); a.u32(); a.u32(); prog = a.u32(); vers = a.u32(); proc = a.u32()
            a.u32(); a.opaque(); a.u32(); a.opaque()
            known = {100000: portmap, 100003: nfs, 100005: mount}
            body = known[prog](proc, a) if prog in known else None
            print(f"prog={prog} proc={proc} -> {'ok' if body is not None else 'unavail'}", flush=True)
            head = u32(xid) + u32(1) + u32(0) + u32(0) + u32(0)
            reply = head + (u32(0) + body if body is not None else u32(3 if prog in known else 1))
            conn.sendall(u32(len(reply) | 0x80000000) + reply)
    except Exception as e:
        print("conn error", e, flush=True)
    finally:
        conn.close()

def listen(port):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", port)); s.listen(8)
    print(f"listening on {port}", flush=True)
    while True:
        c, addr = s.accept()
        threading.Thread(target=serve, args=(c,), daemon=True).start()

print(f"{EXPORT} -> {ROOT}", flush=True)
threading.Thread(target=listen, args=(111,), daemon=True).start()
listen(PORT)
