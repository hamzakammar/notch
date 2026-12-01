#!/usr/bin/env python3
"""Root helper for Notch focus mode.

Listens on 127.0.0.1:17342. The Notch app sends one JSON line per connection:

    {"v": 1, "token": "...", "cmd": "apply", "domains": ["instagram.com"], "pid": 123}
    {"v": 1, "token": "...", "cmd": "clear"}
    {"v": 1, "token": "...", "cmd": "status"}

apply writes a marked block in /etc/hosts and loads a pf anchor named
com.apple/notch.focus. It does not rewrite the rest of pf.conf. clear
removes both. If the app's pid dies, the helper clears on its own.

Install once, from the Notch app, which runs:

    python3 notch-focus-helper.py install --user <name>

with administrator privileges. The token is written to the user's
Application Support folder and to a root-only copy. It is not printed.

Check it from Terminal, without sudo:

    python3 notch-focus-helper.py status
"""

import argparse
import hmac
import json
import os
import pwd
import random
import secrets
import socket
import struct
import subprocess
import sys
import threading
import time

PORT = 17342
SUPPORT = "/Library/Application Support/Notch"
HELPER_NAME = "notch-focus-helper.py"
PLIST_PATH = "/Library/LaunchDaemons/local.notch.focus.plist"
LABEL = "local.notch.focus"
HOSTS_PATH = "/etc/hosts"
PF_ANCHOR_PATH = "/etc/pf.anchors/notch-focus"
PF_ANCHOR = "com.apple/notch.focus"
PF_CONF = "/etc/pf.conf"
BEGIN = "# BEGIN notch-focus"
END = "# END notch-focus"


def valid_domain(value):
    if not isinstance(value, str):
        return False
    value = value.strip().lower()
    if len(value) < 3 or len(value) > 253 or ".." in value:
        return False
    labels = value.split(".")
    if len(labels) < 2:
        return False
    for label in labels:
        if not label or len(label) > 63 or label[0] == "-" or label[-1] == "-":
            return False
        for character in label:
            if not (("a" <= character <= "z") or ("0" <= character <= "9") or character == "-"):
                return False
    return True


def normalize_domains(raw):
    kept = []
    seen = set()
    for item in raw or []:
        if not isinstance(item, str):
            continue
        domain = item.strip().lower()
        if valid_domain(domain) and domain not in seen:
            seen.add(domain)
            kept.append(domain)
        if len(kept) == 200:
            break
    return kept


def valid_ipv4(value):
    try:
        packed = socket.inet_pton(socket.AF_INET, value)
    except OSError:
        return False
    octets = list(packed)
    if octets[0] in (0, 10, 127) or octets[0] >= 224:
        return False
    if octets[0] == 169 and octets[1] == 254:
        return False
    if octets[0] == 172 and 16 <= octets[1] <= 31:
        return False
    if octets[0] == 192 and octets[1] == 168:
        return False
    return True


def valid_ipv6(value):
    try:
        packed = socket.inet_pton(socket.AF_INET6, value)
    except OSError:
        return False
    if packed == b"\x00" * 16 or packed == b"\x00" * 15 + b"\x01":
        return False
    if packed[0] == 0xFF or packed[0] & 0xFE == 0xFC:
        return False
    if packed[0] == 0xFE and (packed[1] & 0xC0) == 0x80:
        return False
    return True


def strip_hosts_block(text):
    while True:
        start = text.find(BEGIN)
        if start < 0:
            return text
        end = text.find(END, start)
        if end < 0:
            return text[:start]
        newline = text.find("\n", end)
        end = len(text) if newline < 0 else newline + 1
        text = text[:start] + text[end:]


def render_hosts_block(domains):
    if not domains:
        return ""
    lines = [BEGIN]
    for domain in domains:
        lines.append("0.0.0.0 " + domain)
        lines.append(":: " + domain)
    lines.append(END)
    return "\n".join(lines) + "\n"


def splice_hosts(text, domains):
    base = strip_hosts_block(text)
    if base and not base.endswith("\n"):
        base += "\n"
    return base + render_hosts_block(domains)


def render_pf(v4, v6):
    lines = []
    if v4:
        lines.append("block drop quick inet from any to { %s }" % " ".join(v4))
    if v6:
        lines.append("block drop quick inet6 from any to { %s }" % " ".join(v6))
    if not lines:
        return ""
    return "\n".join(lines) + "\n"


def read_name(data, offset):
    labels = []
    hopped = False
    cursor = offset
    hops = 0
    while True:
        if cursor >= len(data):
            raise ValueError("truncated name")
        length = data[cursor]
        if length == 0:
            cursor += 1
            break
        if length & 0xC0 == 0xC0:
            if cursor + 1 >= len(data):
                raise ValueError("bad pointer")
            pointer = ((length & 0x3F) << 8) | data[cursor + 1]
            if not hopped:
                offset = cursor + 2
            hopped = True
            cursor = pointer
            hops += 1
            if hops > 12:
                raise ValueError("pointer loop")
            continue
        cursor += 1
        if cursor + length > len(data):
            raise ValueError("truncated label")
        labels.append(data[cursor:cursor + length])
        cursor += length
    if not hopped:
        offset = cursor
    return b".".join(labels).decode("ascii", "ignore"), offset


def parse_dns(data):
    if len(data) < 12:
        return []
    _, _, qd, an, ns, ar = struct.unpack(">HHHHHH", data[:12])
    offset = 12
    for _ in range(qd):
        _, offset = read_name(data, offset)
        offset += 4
    found = []
    for _ in range(an + ns + ar):
        if offset >= len(data):
            break
        _, offset = read_name(data, offset)
        if offset + 10 > len(data):
            break
        rtype, _, _, rdlen = struct.unpack(">HHIH", data[offset:offset + 10])
        offset += 10
        rdata = data[offset:offset + rdlen]
        offset += rdlen
        if rtype == 1 and len(rdata) == 4:
            found.append(socket.inet_ntoa(rdata))
        elif rtype == 28 and len(rdata) == 16:
            found.append(socket.inet_ntop(socket.AF_INET6, rdata))
    return found


def query_dns(name, qtype, server):
    tid = random.randint(0, 65535)
    header = struct.pack(">HHHHHH", tid, 0x0100, 1, 0, 0, 0)
    question = b"".join(bytes([len(part)]) + part.encode("ascii") for part in name.split(".")) + b"\x00"
    question += struct.pack(">HH", qtype, 1)
    packet = header + question
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.settimeout(2)
        sock.sendto(packet, (server, 53))
        data, _ = sock.recvfrom(2048)
    except OSError:
        return None
    finally:
        sock.close()
    if len(data) < 2 or data[0] != (tid >> 8) or data[1] != (tid & 0xFF):
        return None
    try:
        return parse_dns(data)
    except ValueError:
        return None


def resolve(name):
    found = []
    for qtype in (1, 28):
        for server in ("1.1.1.1", "8.8.8.8"):
            answer = query_dns(name, qtype, server)
            if answer is not None:
                found.extend(answer)
                break
    kept = []
    seen = set()
    for ip in found:
        if ip in seen:
            continue
        if (":" in ip and valid_ipv6(ip)) or (":" not in ip and valid_ipv4(ip)):
            seen.add(ip)
            kept.append(ip)
    return kept


def pid_alive(pid):
    if not isinstance(pid, int) or isinstance(pid, bool) or pid <= 1:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except OSError:
        return False
    return True


def log(message):
    try:
        os.makedirs(SUPPORT, exist_ok=True)
        path = os.path.join(SUPPORT, "focus-helper.log")
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(time.strftime("%Y-%m-%dT%H:%M:%S ") + message + "\n")
    except OSError:
        pass


class Blocker:
    def __init__(self):
        self.lock = threading.Lock()
        self.active_pid = None
        self.pf_token = None

    def apply(self, domains, pid):
        domains = normalize_domains(domains)
        if not pid_alive(pid):
            return False, "The Notch app pid is not running."
        addresses = []
        for domain in domains:
            try:
                addresses.extend(resolve(domain))
            except Exception:
                log("dns failed for " + domain)
        v4 = [ip for ip in addresses if ":" not in ip]
        v6 = [ip for ip in addresses if ":" in ip]
        with self.lock:
            try:
                self._write_hosts(domains)
                pf_error = self._write_pf(v4, v6)
            except Exception as error:
                self._write_hosts([])
                self._flush_pf()
                return False, "Couldn't install the block: " + str(error)
            self._write_state(pid, domains)
            self.active_pid = pid
        self._flush_dns()
        if pf_error:
            return True, pf_error
        return True, ""

    def clear(self):
        with self.lock:
            self.active_pid = None
            self._write_state(None, [])
            try:
                self._write_hosts([])
            except Exception as error:
                log("hosts clear failed: " + str(error))
            self._flush_pf()
        self._flush_dns()
        return True, ""

    def status(self):
        with self.lock:
            return {"ok": True, "active": self.active_pid is not None, "pid": self.active_pid}

    def watch(self):
        while True:
            time.sleep(2)
            with self.lock:
                pid = self.active_pid
            if pid and not pid_alive(pid):
                log("notch pid %s exited; clearing focus block" % pid)
                self.clear()

    def recover(self):
        state = self._read_state()
        pid = state.get("pid") if state else None
        domains = state.get("domains") if state else []
        if pid_alive(pid):
            log("notch pid %s still running; restoring focus block" % pid)
            self.apply(domains, pid)
            return
        if state or BEGIN in self._read_hosts():
            log("clearing a leftover focus block")
            self.clear()

    def _read_hosts(self):
        try:
            with open(HOSTS_PATH, encoding="utf-8") as handle:
                return handle.read()
        except OSError:
            return ""

    def _write_hosts(self, domains):
        text = splice_hosts(self._read_hosts(), domains)
        temporary = HOSTS_PATH + ".notch-tmp"
        with open(temporary, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(temporary, 0o644)
        os.replace(temporary, HOSTS_PATH)

    def _write_pf(self, v4, v6):
        rules = render_pf(v4, v6)
        try:
            with open(PF_CONF, encoding="utf-8") as handle:
                config = handle.read()
        except OSError:
            return "pf.conf could not be read; names were still added to /etc/hosts."
        if 'anchor "com.apple/*"' not in config:
            return "pf.conf has no com.apple/* anchor; names were still added to /etc/hosts."
        os.makedirs(os.path.dirname(PF_ANCHOR_PATH), exist_ok=True)
        with open(PF_ANCHOR_PATH, "w", encoding="utf-8") as handle:
            handle.write(rules)
        if rules.strip():
            result = subprocess.run(
                ["/sbin/pfctl", "-a", PF_ANCHOR, "-f", PF_ANCHOR_PATH],
                capture_output=True, text=True
            )
            if result.returncode != 0:
                raise RuntimeError((result.stderr or result.stdout or "pfctl failed").strip())
            if not self.pf_token:
                enabled = subprocess.run(["/sbin/pfctl", "-E"], capture_output=True, text=True)
                token = ""
                for line in (enabled.stdout + enabled.stderr).splitlines():
                    if "Token" in line and ":" in line:
                        token = line.split(":", 1)[1].strip()
                if token:
                    self.pf_token = token
                    self._write_token_file(token)
        else:
            self._flush_pf()
        return ""

    def _flush_pf(self):
        subprocess.run(["/sbin/pfctl", "-a", PF_ANCHOR, "-F", "all"], capture_output=True, text=True)
        token = self.pf_token or self._read_token_file()
        if token:
            subprocess.run(["/sbin/pfctl", "-X", token], capture_output=True, text=True)
        self.pf_token = None
        try:
            os.remove(os.path.join(SUPPORT, "pf-token"))
        except OSError:
            pass

    def _flush_dns(self):
        subprocess.run(["/usr/bin/dscacheutil", "-flushcache"], capture_output=True)
        subprocess.run(["/usr/bin/killall", "-HUP", "mDNSResponder"], capture_output=True)

    def _write_token_file(self, token):
        os.makedirs(SUPPORT, exist_ok=True)
        path = os.path.join(SUPPORT, "pf-token")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(token)
        os.chmod(path, 0o600)

    def _read_token_file(self):
        try:
            with open(os.path.join(SUPPORT, "pf-token"), encoding="utf-8") as handle:
                return handle.read().strip()
        except OSError:
            return ""

    def _write_state(self, pid, domains):
        os.makedirs(SUPPORT, exist_ok=True)
        path = os.path.join(SUPPORT, "focus-state.json")
        if not pid:
            try:
                os.remove(path)
            except OSError:
                pass
            return
        with open(path, "w", encoding="utf-8") as handle:
            json.dump({"pid": pid, "domains": domains}, handle)
        os.chmod(path, 0o600)

    def _read_state(self):
        try:
            with open(os.path.join(SUPPORT, "focus-state.json"), encoding="utf-8") as handle:
                return json.load(handle)
        except (OSError, ValueError):
            return None


def read_root_token():
    try:
        with open(os.path.join(SUPPORT, "focus-token"), encoding="utf-8") as handle:
            return handle.read().strip()
    except OSError:
        return ""


def serve():
    if sys.platform != "darwin":
        sys.exit("The focus helper only runs on macOS.")
    blocker = Blocker()
    blocker.recover()
    threading.Thread(target=blocker.watch, daemon=True).start()
    expected = read_root_token()
    if not expected:
        log("no token; refusing connections until install is run again")
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("127.0.0.1", PORT))
    sock.listen(5)
    log("listening on 127.0.0.1:%s" % PORT)
    while True:
        connection, address = sock.accept()
        if address[0] != "127.0.0.1":
            connection.close()
            continue
        try:
            connection.settimeout(5)
            data = b""
            while b"\n" not in data and len(data) < 65536:
                chunk = connection.recv(4096)
                if not chunk:
                    break
                data += chunk
            line = data.split(b"\n", 1)[0]
            reply = handle_line(blocker, expected, line)
            connection.sendall(json.dumps(reply).encode("utf-8") + b"\n")
        except Exception as error:
            log("request failed: " + str(error))
        finally:
            connection.close()


def handle_line(blocker, expected, line):
    try:
        payload = json.loads(line.decode("utf-8"))
    except (UnicodeError, ValueError):
        return {"ok": False, "error": "Bad request."}
    token = payload.get("token") if isinstance(payload, dict) else ""
    if not expected or not isinstance(token, str) or len(token) != len(expected) or not hmac.compare_digest(token, expected):
        return {"ok": False, "error": "Bad token."}
    command = payload.get("cmd")
    if command == "status":
        return blocker.status()
    if command == "clear":
        ok, error = blocker.clear()
        return {"ok": ok, "error": error} if error else {"ok": ok}
    if command == "apply":
        pid = payload.get("pid")
        if isinstance(pid, bool) or not isinstance(pid, int):
            return {"ok": False, "error": "Missing pid."}
        ok, error = blocker.apply(payload.get("domains"), pid)
        if error and ok:
            log(error)
            return {"ok": True, "warning": error}
        return {"ok": ok, "error": error} if error else {"ok": ok}
    return {"ok": False, "error": "Unknown command."}


def install(user):
    if os.geteuid() != 0:
        sys.exit("install must run as root")
    try:
        account = pwd.getpwnam(user)
    except KeyError:
        sys.exit("unknown user")
    os.makedirs(SUPPORT, exist_ok=True)
    destination = os.path.join(SUPPORT, HELPER_NAME)
    source = os.path.abspath(__file__)
    if os.path.realpath(source) != os.path.realpath(destination):
        with open(source, "rb") as incoming, open(destination, "wb") as outgoing:
            outgoing.write(incoming.read())
    os.chmod(destination, 0o755)
    token = secrets.token_hex(32)
    root_token = os.path.join(SUPPORT, "focus-token")
    with open(root_token, "w", encoding="utf-8") as handle:
        handle.write(token)
    os.chmod(root_token, 0o600)
    user_dir = os.path.join(account.pw_dir, "Library", "Application Support", "Notch")
    os.makedirs(user_dir, exist_ok=True)
    user_token = os.path.join(user_dir, "focus-token")
    with open(user_token, "w", encoding="utf-8") as handle:
        handle.write(token)
    os.chown(user_dir, account.pw_uid, account.pw_gid)
    os.chmod(user_dir, 0o755)
    os.chown(user_token, account.pw_uid, account.pw_gid)
    os.chmod(user_token, 0o600)
    plist = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>%s</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/python3</string>
        <string>%s</string>
        <string>daemon</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
""" % (LABEL, destination)
    with open(PLIST_PATH, "w", encoding="utf-8") as handle:
        handle.write(plist)
    os.chmod(PLIST_PATH, 0o644)
    subprocess.run(["/bin/launchctl", "bootout", "system", PLIST_PATH], capture_output=True)
    boot = subprocess.run(["/bin/launchctl", "bootstrap", "system", PLIST_PATH], capture_output=True, text=True)
    if boot.returncode != 0:
        sys.exit((boot.stderr or boot.stdout or "launchctl bootstrap failed").strip())
    subprocess.run(["/bin/launchctl", "enable", "system/" + LABEL], capture_output=True)
    subprocess.run(["/bin/launchctl", "kickstart", "-k", "system/" + LABEL], capture_output=True)
    print("Focus helper installed.")


def uninstall():
    if os.geteuid() != 0:
        sys.exit("uninstall must run as root")
    Blocker().clear()
    subprocess.run(["/bin/launchctl", "bootout", "system", PLIST_PATH], capture_output=True)
    for path in (
        PLIST_PATH,
        os.path.join(SUPPORT, HELPER_NAME),
        os.path.join(SUPPORT, "focus-token"),
        os.path.join(SUPPORT, "pf-token"),
        os.path.join(SUPPORT, "focus-state.json"),
        PF_ANCHOR_PATH,
    ):
        try:
            os.remove(path)
        except OSError:
            pass
    print("Focus helper removed.")


def self_test():
    failures = []

    def check(condition, message):
        if not condition:
            failures.append(message)

    check(valid_domain("instagram.com"), "instagram.com")
    check(valid_domain("t.co"), "t.co")
    check(not valid_domain("instagram.com\nevil.com"), "newline")
    check(not valid_domain("localhost"), "single label")
    check(not valid_domain("-bad.com"), "leading hyphen")
    check(not valid_domain("*.instagram.com"), "wildcard")
    check(not valid_domain("bad .com"), "space")
    check(normalize_domains(["Instagram.com", "instagram.com", "nope"]) == ["instagram.com"], "normalize")

    original = "127.0.0.1 localhost\n"
    blocked = splice_hosts(original, ["instagram.com"])
    check(blocked.startswith(original), "keeps existing hosts")
    check("0.0.0.0 instagram.com" in blocked and ":: instagram.com" in blocked, "adds names")
    check(splice_hosts(blocked, []) == original, "clear is exact")
    replaced = splice_hosts(blocked, ["x.com"])
    check("instagram.com" not in replaced and "0.0.0.0 x.com" in replaced, "replaces the old block")
    check(replaced.count(BEGIN) == 1, "one block")

    check(not valid_ipv4("0.0.0.0"), "reject zero")
    check(not valid_ipv4("127.0.0.1"), "reject loopback")
    check(not valid_ipv4("10.1.1.1"), "reject private")
    check(not valid_ipv4("192.168.1.1"), "reject lan")
    check(valid_ipv4("1.1.1.1"), "public v4")
    check(not valid_ipv6("::1"), "reject v6 loopback")
    rules = render_pf(["1.1.1.1"], ["2606:4700:4700::1111"])
    check("1.1.1.1" in rules and "2606:4700:4700::1111" in rules, "pf rules")
    check("{" in rules and "block drop quick" in rules, "pf shape")
    check(render_pf([], []) == "", "empty pf")

    header = struct.pack(">HHHHHH", 1, 0x8180, 1, 1, 0, 0)
    question = b"\x07example\x03com\x00" + struct.pack(">HH", 1, 1)
    answer_name = b"\xc0\x0c"
    answer = answer_name + struct.pack(">HHIH", 1, 1, 60, 4) + socket.inet_aton("93.184.216.34")
    parsed = parse_dns(header + question + answer)
    check(parsed == ["93.184.216.34"], "dns parser " + str(parsed))

    check(pid_alive(os.getpid()), "own pid")
    check(not pid_alive(1), "not init")

    live = resolve("example.com")
    check(any(valid_ipv4(ip) for ip in live), "live dns " + str(live))

    if failures:
        print("FAILED")
        for message in failures:
            print(" - " + message)
        return 1
    print("ok")
    return 0


def diagnose():
    """Print whether the helper, token, and hosts block are in place. No root required."""
    home = os.path.expanduser("~")
    token_path = os.path.join(home, "Library", "Application Support", "Notch", "focus-token")
    print("Notch focus helper")
    print("plist: " + ("present" if os.path.exists(PLIST_PATH) else "missing " + PLIST_PATH))
    token = ""
    try:
        with open(token_path, encoding="utf-8") as handle:
            token = handle.read().strip()
        print("token: present" if token else "token: file is empty")
    except OSError as error:
        print("token: missing (%s)" % (error.strerror or "unreadable"))
    try:
        with open(HOSTS_PATH, encoding="utf-8") as handle:
            hosts = handle.read()
        print("hosts block: " + ("active" if BEGIN in hosts else "not present"))
    except OSError as error:
        print("hosts: unreadable (%s)" % (error.strerror or "error"))
    if not token:
        print("helper: not checked, because this user has no token")
        print("Install with: sudo python3 notch-focus-helper.py install --user <your short name>")
        return 1
    try:
        connection = socket.create_connection(("127.0.0.1", PORT), 1.5)
    except OSError as error:
        print("helper: not listening on 127.0.0.1:%s (%s)" % (PORT, error.strerror or error))
        return 1
    try:
        payload = json.dumps({"v": 1, "token": token, "cmd": "status"}) + "\n"
        connection.sendall(payload.encode("utf-8"))
        connection.shutdown(socket.SHUT_WR)
        data = b""
        while len(data) < 8192:
            chunk = connection.recv(4096)
            if not chunk:
                break
            data += chunk
    except OSError as error:
        print("helper: connection failed (%s)" % (error.strerror or error))
        return 1
    finally:
        connection.close()
    line = data.split(b"\n", 1)[0]
    try:
        reply = json.loads(line.decode("utf-8"))
    except (UnicodeError, ValueError):
        print("helper: unexpected reply")
        return 1
    if not isinstance(reply, dict) or reply.get("ok") is not True:
        print("helper: refused the status check")
        return 1
    active = reply.get("active")
    print("helper: running, block " + ("active" if active else "not active"))
    return 0


def main():
    parser = argparse.ArgumentParser(description="Notch focus blocker helper")
    parser.add_argument("command", choices=("daemon", "install", "uninstall", "self-test", "status"))
    parser.add_argument("--user", default="")
    args = parser.parse_args()
    if args.command == "self-test":
        sys.exit(self_test())
    if args.command == "status":
        sys.exit(diagnose())
    if args.command == "install":
        if not args.user:
            sys.exit("--user is required")
        install(args.user)
        return
    if args.command == "uninstall":
        uninstall()
        return
    serve()


if __name__ == "__main__":
    main()
