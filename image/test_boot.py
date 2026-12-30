"""Test end-to-end obrazu z tymi samymi urządzeniami i kanałami, których używa aplikacja."""
import json, os, re, select, shutil, socket, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out")
PORT, TOKEN = 18434, "testtoken"


PROC = None


class API(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        ok = self.headers["Authorization"] == f"Bearer {TOKEN}"
        self.send_response(200 if ok else 401)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for part in ("echo<", body["messages"][0]["content"], ">"):
            self.wfile.write(b"data: " + json.dumps({"choices": [{"delta": {"content": part}}]}).encode() + b"\n\n")
        self.wfile.write(b"data: [DONE]\n\n")

    def log_message(self, *a):
        pass


class Chan:
    def __init__(self):
        self.sock, self.child = socket.socketpair()
        self.buf = b""
        threading.Thread(target=self.reader, daemon=True).start()

    def reader(self):
        while True:
            try:
                d = self.sock.recv(65536)
            except OSError:
                return
            if not d:
                return
            self.buf += d

    def send(self, s):
        self.sock.sendall(s.encode())

    def wait(self, pat, timeout=120, since=0):
        end = time.time() + timeout
        while time.time() < end:
            m = re.search(pat.encode(), self.buf[since:])
            if m:
                return m
            if PROC and PROC.poll() is not None:
                raise SystemExit(f"QEMU zakończyło pracę: {PROC.returncode}")
            time.sleep(0.1)
        raise SystemExit(f"TIMEOUT czekając na {pat!r}; koniec bufora:\n{self.buf[-3000:].decode(errors='replace')}")

    def run(self, cmd, pat, timeout=120):
        n = len(self.buf)
        self.send(cmd + "\r")
        return self.wait(pat, timeout, n)


def start(extra=()):
    global PROC
    con = [Chan() for _ in range(4)]
    ctl, mon = Chan(), Chan()
    chans = con + [ctl, mon]
    a = ["qemu-system-aarch64", "-nodefaults", "-display", "none", "-no-user-config",
         "-machine", "virt,gic-version=3", "-cpu", "cortex-a76", "-accel", "tcg,thread=multi,tb-size=256",
         "-smp", "4", "-m", "768", "-bios", f"{OUT}/efi.fd",
         "-drive", "if=none,id=hd0,file=/tmp/test.qcow2,format=qcow2,discard=unmap,detect-zeroes=unmap",
         "-device", "virtio-blk-pci,drive=hd0", "-netdev", "user,id=n0", "-device", "virtio-net-pci,netdev=n0,romfile=",
         "-device", "virtio-rng-pci", "-serial", "file:/tmp/boot.log", "-device", "virtio-serial-pci", "-no-shutdown"]
    for i, c in enumerate(con):
        a += ["-chardev", f"socket,id=con{i},fd={c.child.fileno()}", "-device", f"virtconsole,chardev=con{i}"]
    a += ["-chardev", f"socket,id=ctl,fd={ctl.child.fileno()}", "-device", "virtserialport,chardev=ctl,name=halny.ctl",
          "-chardev", f"socket,id=mon,fd={mon.child.fileno()}", "-mon", "chardev=mon,mode=control", *extra]
    PROC = p = subprocess.Popen(a, pass_fds=[c.child.fileno() for c in chans])
    mon.send('{"execute":"qmp_capabilities"}\n')
    return p, con, ctl, mon


def qmp(mon, cmd, timeout=90, **args):
    n = len(mon.buf)
    mon.send(json.dumps({"execute": cmd, "arguments": args, "id": n}) + "\n")
    line = mon.wait(rf'(?m)^\{{.*"id": {n}[,}}].*\n', timeout, n).group(0).decode()
    r = json.loads(line)
    if "error" in r:
        raise SystemExit(f"QMP {cmd}: {r}")
    return r["return"]


def hmp(mon, line):
    r = qmp(mon, "human-monitor-command", **{"command-line": line})
    if r.strip():
        raise SystemExit(f"HMP {line}: {r}")


threading.Thread(target=HTTPServer(("127.0.0.1", PORT), API).serve_forever, daemon=True).start()
shutil.copy(f"{OUT}/disk.qcow2", "/tmp/test.qcow2")
t = time.time()
p, con, ctl, mon = start()
try:
    print("agent:", ctl.wait(r"hello .*\n").group(0).decode().strip(), f"po {time.time()-t:.1f} s")
    con[0].wait(r"❯")
    print("shell po", f"{time.time()-t:.1f} s")
    if sys.argv[1] == "basic":
        print(ctl.wait(r"stat \d+ \d+ \d+ [1-9]\d* \d+ \d+ [\d.]+\r?\n").group(0).decode().strip())
        ctl.send("size 0 91 33\n"); time.sleep(1)
        con[0].run("stty size", r"33 91")
        con[2].run("echo tab$((2+1))", r"tab3")
        ctl.send(f"ai {PORT} {TOKEN}\n"); time.sleep(1)
        con[0].run("ai 'zażółć'", r"echo<zażółć>")
        con[0].run("curl -sS -o /dev/null -w 'net%{http_code}\\n' https://dl-cdn.alpinelinux.org/alpine/", r"net200")
        con[0].run("apk update >/dev/null && apk add tree && tree --version", r"tree v\d", 180)
        con[0].run("rc-status --crashed; echo crashed=$?", r"crashed=1")
        print("konsole, rozmiar, ai, sieć i apk: OK")

        con[0].run("btrfs subvolume list / | grep -c @", r"[\r\n]4\r")
        con[0].run("grep -E ' (/|/boot) ' /proc/mounts", r"btrfs[\s\S]*vfat")
        con[0].run("apk fix linux-virt >/dev/null 2>&1; echo kernel=$?", r"kernel=0", 180)
        print("btrfs, ESP i przeinstalowanie jądra: OK")
    else:
        # Zapis stanu, zimny proces QEMU, wznowienie i dalsze działanie.
        con[0].run("X=pamiec42; echo ustawione$((1+1))", r"ustawione2")
        state = "/tmp/stan maszyny.bin"

        def save():
            qmp(mon, "stop"); t = time.time()
            qmp(mon, "migrate-set-parameters", **{"max-bandwidth": 1 << 40})
            qmp(mon, "migrate", uri="file:" + state)
            while (s := qmp(mon, "query-migrate")["status"]) != "completed":
                if s in ("failed", "cancelled") or time.time() - t > 60:
                    raise SystemExit(f"zapis: {s}")
                time.sleep(0.05)
            print(f"zapis {time.time()-t:.1f} s, {os.path.getsize(state) >> 20} MB")

        # Powrót do apki po zapisie kontynuuje ten sam proces, a kolejny zapis musi działać.
        save(); qmp(mon, "cont")
        con[0].run("echo dalej:$X; date > /root/po-zapisie; sync; echo ok$((1+1))", r"dalej:pamiec42[\s\S]*ok2")
        os.remove(state); save()
        p.kill(); p.wait()
        t = time.time(); p, con, ctl, mon = start(["-incoming", "file:" + state, "-S"])
        while qmp(mon, "query-status")["status"] == "inmigrate":
            time.sleep(0.05)
        qmp(mon, "cont")
        con[0].run("cat /root/po-zapisie; echo plik$?", r"plik0")
        con[0].run("echo wynik:$X", r"wynik:pamiec42"); print(f"wznowienie {time.time()-t:.1f} s")
        ctl.send(f"time {int(time.time())}\n")

        # Wyłączenie z zewnątrz i ponowny start w tym samym procesie.
        ctl.send("poweroff\n"); mon.wait(r'"SHUTDOWN"')
        time.sleep(1); print("status:", qmp(mon, "query-status")["status"])
        n = len(ctl.buf); m = len(con[0].buf); qmp(mon, "system_reset"); qmp(mon, "cont")
        ctl.wait(r"hello ", 120, n); con[0].wait(r"❯", 60, m); con[0].run("echo znow$((1+1))", r"znow2"); print("restart w procesie: OK")
finally:
    p.kill()
    sys.stdout.flush()
    subprocess.run("tail -n 40 /tmp/boot.log", shell=True)
