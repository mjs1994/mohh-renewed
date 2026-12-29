#!/usr/bin/env python3
"""Finds games for Medal of Honor Heroes: Renewed (fan project). Python 3.8+, nothing to install.

Games announce themselves here, players ask for the list, and two players who want to meet are introduced to each other, so that a
campaign co-op runs directly between them. Only when their routers do not let that happen are packets passed on (--no-relay turns
that off). It keeps nothing on disk and knows no accounts.

Every control packet is "MOHF" and a small JSON object; passed-on game data is "MOHR", eight bytes of the visit and the data."""
import argparse, hashlib, hmac, json, os, select, socket, struct, time

GAMES = 200          # at most
FORGET = 16.0        # seconds without a sign of life
VISIT = 40.0         # an introduction, and a relayed connection without traffic
CONTROL, DATA = b"MOHF", b"MOHR"
TEXT = {"name": 32, "map": 16, "mode": 20, "version": 12}
PROBE = 60.0         # how often a dedicated game is tried again
ANSWERED = 150.0     # and how long one answer counts

class Bucket:
    """So many units a second for one address, with some in reserve."""
    def __init__(self, rate, reserve): self.rate, self.reserve, self.of = rate, reserve, {}
    def take(self, who, amount, now):
        left, at = self.of.get(who, (self.reserve, now))
        left = min(self.reserve, left + (now - at) * self.rate)
        if left < amount: self.of[who] = (left, now); return False
        self.of[who] = (left - amount, now); return True
    def tidy(self, now): self.of = {k: v for k, v in self.of.items() if now - v[1] < 60}

def knock_enet(number):
    """The first packet of the engine's own connection (ENet CONNECT). A game that can be reached answers it; nobody joins."""
    return struct.pack(">HHBBH", 0x8FFF, 0, 0x82, 0xFF, 1) + struct.pack(">HBB10I", 0, 0xFF, 0xFF, 1392, 65536, 8, 0, 0, 5000, 2, 2, number, number)

class Finder:
    def __init__(self, sock, relay=True, relay_rate=400_000, probe=None):
        self.sock, self.relay = sock, relay
        self.probe = probe   # a socket of its own to try dedicated games from; None: they are taken at their word
        self.key = os.urandom(32)
        self.games, self.visits = {}, {}
        self.asks, self.bytes = Bucket(20, 60), Bucket(relay_rate, relay_rate * 2)
        self.tidied = 0.0

    def say(self, address, **what):
        try: self.sock.sendto(CONTROL + json.dumps(what, separators=(",", ":")).encode(), address)
        except OSError: pass

    def cookie(self, address, step):
        return hmac.new(self.key, f"{address[0]}|{address[1]}|{step}".encode(), hashlib.sha256).hexdigest()[:16]

    def known(self, address, given, now):
        """Answers longer than the question go only to who really has that address."""
        step = int(now // 60)
        if any(hmac.compare_digest(str(given), self.cookie(address, s)) for s in (step, step - 1)): return True
        self.say(address, t="cookie", c=self.cookie(address, step))
        return False

    def handle(self, packet, address, now):
        if now - self.tidied > 2: self.tidy(now)
        if packet[:4] == DATA: return self.pass_on(packet, address, now)
        if packet[:4] != CONTROL or len(packet) > 1200 or not self.asks.take(address[0], 1, now): return
        try: ask = json.loads(packet[4:])
        except (ValueError, UnicodeDecodeError, RecursionError): return
        if not isinstance(ask, dict): return
        what = {"host": self.host, "gone": self.gone, "list": self.list, "join": self.join, "relay": self.want_relay}.get(str(ask.get("t")))
        if what:
            try: what(ask, address, now)
            except (ValueError, TypeError, KeyError, OverflowError): pass

    # --- games ---
    def host(self, ask, address, now):
        if not self.known(address, ask.get("c", ""), now): return
        secret, info = str(ask["key"]), ask["info"]
        if not 16 <= len(secret) <= 64 or not isinstance(info, dict): return
        number = hashlib.sha256(secret.encode()).hexdigest()[:12]
        if number not in self.games:
            if len(self.games) >= GAMES or sum(g["at"][0] == address[0] for g in self.games.values()) >= 8: return
        row = {k: "".join(c for c in str(info.get(k, "")) if c.isprintable())[:n] for k, n in TEXT.items()}
        row.update({k: max(0, min(65535, int(info.get(k, 0)))) for k in ("port", "players", "max")})
        lan = [str(ip)[:15] for ip in ask.get("lan", [])[:4]] if isinstance(ask.get("lan"), list) else []
        old = self.games.get(number, {})
        if ask.get("server"):   # a game that was started again has a new key: its old line must not stay beside it
            for other in [k for k, g in self.games.items() if k != number and g["server"] and g["at"][0] == address[0] and g["row"]["port"] == row["port"]]: del self.games[other]
        self.games[number] = {"tried": old.get("tried", -PROBE), "answered": old.get("answered"), "at": address, "seen": now, "row": row, "server": bool(ask.get("server")), "lan": lan, "lan_port": int(ask.get("lan_port", 0))}
        self.say(address, t="ok", id=number)
        self.try_server(self.games[number], now)

    def try_server(self, game, now):
        # Not while full (it would not answer). The address was proven by the cookie, so nobody else can be made a target.
        row = game["row"]
        if not self.probe or not game["server"] or not row["port"] or now - game["tried"] < (PROBE if game["answered"] else 10) or (row["max"] and row["players"] >= row["max"]): return
        game["tried"] = now
        try: self.probe.sendto(knock_enet(int.from_bytes(os.urandom(4), "big") or 1), (game["at"][0], row["port"]))
        except OSError: pass

    def answered(self, address, now):
        for game in self.games.values():
            if game["server"] and address == (game["at"][0], game["row"]["port"]): game["answered"] = now

    def gone(self, ask, address, now):
        self.games.pop(hashlib.sha256(str(ask["key"]).encode()).hexdigest()[:12], None)

    def list(self, ask, address, now):
        if not self.known(address, ask.get("c", ""), now): return
        rows = []
        for number, game in self.games.items():
            if game["server"] and self.probe and (game["answered"] is None or now - game["answered"] > ANSWERED): continue
            row = dict(game["row"], id=number)
            if game["server"]: row["ip"] = "" if game["at"][0].startswith("127.") else game["at"][0]  # "": this machine
            rows.append(row)
        parts = [rows[i:i + 6] for i in range(0, len(rows), 6)] or [[]]
        for part in parts: self.say(address, t="games", list=part)

    # --- introductions ---
    def join(self, ask, address, now):
        if not self.known(address, ask.get("c", ""), now): return
        game = self.games.get(str(ask["id"]))
        if not game or game["server"]: return self.say(address, t="no")
        # Asked again because an answer was lost: the same visit.
        visit = next((v for v in self.visits.values() if v["guest"] == address and v["game"] == str(ask["id"])), None)
        if not visit:
            if sum(v["guest"][0] == address[0] for v in self.visits.values()) >= 16: return
            number = os.urandom(8).hex()
            visit = self.visits[number] = {"n": number, "guest": address, "host": game["at"], "game": str(ask["id"]), "seen": now, "relay": False}
        host = game["at"]
        near = host[0] == address[0]  # behind the same router: there they may meet at home
        self.say(address, t="meet", n=visit["n"], to=[list(host)] + ([[ip, game["lan_port"]] for ip in game["lan"]] if near else []))
        self.say(host, t="visitor", n=visit["n"], to=[list(address)])

    def want_relay(self, ask, address, now):
        visit = self.visits.get(str(ask["n"]))
        if not visit or address != visit["guest"]: return
        if not self.relay: return self.say(address, t="no")
        visit["relay"], visit["seen"] = True, now
        for who in (visit["guest"], visit["host"]): self.say(who, t="relay", n=visit["n"])

    def pass_on(self, packet, address, now):
        visit = self.visits.get(packet[4:12].hex())
        if not visit or not visit["relay"] or address not in (visit["guest"], visit["host"]): return
        if not self.bytes.take(visit["n"], len(packet), now): return
        visit["seen"] = now
        try: self.sock.sendto(packet, visit["host"] if address == visit["guest"] else visit["guest"])
        except OSError: pass

    def tidy(self, now):
        self.tidied = now
        self.games = {k: g for k, g in self.games.items() if now - g["seen"] < FORGET}
        self.visits = {k: v for k, v in self.visits.items() if now - v["seen"] < VISIT}
        self.asks.tidy(now); self.bytes.tidy(now)

def serve(port, relay=True, bind="0.0.0.0", ready=None, stop=None):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1 << 20)
    sock.bind((bind, port))
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    probe.bind((bind, 0))
    finder = Finder(sock, relay, probe=probe)
    print(f"FINDER_LISTENING port={sock.getsockname()[1]} relay={'on' if relay else 'off'}", flush=True)
    if ready: ready(finder)
    while not (stop and stop()):
        for ready_one in select.select([sock, probe], [], [], 0.5)[0]:
            try: packet, address = ready_one.recvfrom(2048)
            except OSError: continue   # Windows reports a closed port this way
            if ready_one is probe: finder.answered(address, time.monotonic())
            else: finder.handle(packet, address, time.monotonic())
    sock.close(); probe.close()

if __name__ == "__main__":
    options = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    options.add_argument("--port", type=int, default=24570)
    options.add_argument("--bind", default="0.0.0.0")
    options.add_argument("--no-relay", action="store_true", help="never pass game data on")
    chosen = options.parse_args()
    try: serve(chosen.port, not chosen.no_relay, chosen.bind)
    except KeyboardInterrupt: pass
