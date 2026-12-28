#!/bin/sh
# Installs or updates the server of Medal of Honor Heroes: Renewed (fan project): sudo ./install.sh
# Your own settings in games/ are kept. To remove everything: sudo ./install.sh remove
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
place=/opt/moh-heroes
data=/var/lib/moh-heroes
unit=/etc/systemd/system/moh-heroes.service
[ "$(id -u)" = 0 ] || { echo "Please run: sudo ./install.sh" >&2; exit 1; }
if [ "${1:-}" = remove ]; then
  systemctl disable --now moh-heroes 2>/dev/null || true
  rm -f "$unit"; systemctl daemon-reload
  rm -rf "$place" "$data"
  echo "Removed. (The user moh-heroes and any firewall rules are still there.)"
  exit 0
fi
[ "$(uname -m)" = x86_64 ] || { echo "This needs a 64-bit Intel/AMD server (x86_64); this one is $(uname -m)." >&2; exit 1; }
command -v systemctl >/dev/null || { echo "This needs a Linux with systemd (Ubuntu, Debian, Fedora, ...)." >&2; exit 1; }
command -v python3 >/dev/null || { echo "Please install Python first: apt install python3" >&2; exit 1; }
sha256sum -c --quiet checksums.txt || { echo "The files are damaged: please upload the archive again." >&2; exit 1; }
id moh-heroes >/dev/null 2>&1 || useradd --system --home-dir "$data" --shell /usr/sbin/nologin moh-heroes
systemctl stop moh-heroes 2>/dev/null || true
mkdir -p "$place/games" "$data"
chown moh-heroes: "$data"
install -m 755 godot-server.x86_64 "$place/"
install -m 644 heroes-server.pck finder.py run.py README.md "$place/"
for file in games/*.json; do [ -e "$place/$file" ] || install -m 644 "$file" "$place/$file"; done
cat > "$unit" <<UNIT
[Unit]
Description=Medal of Honor Heroes: Renewed (games and finder)
After=network-online.target
Wants=network-online.target

[Service]
User=moh-heroes
Environment=MOH_DATA=$data
# Environment=MOH_FINDER_OPTIONS=--no-relay
ExecStart=/usr/bin/env python3 -u $place/run.py
Restart=always
RestartSec=5
# Other things on this machine go first, and nothing here can use up its memory.
Nice=5
CPUWeight=30
IOWeight=30
MemoryMax=800M
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=$data

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable moh-heroes >/dev/null 2>&1
systemctl restart moh-heroes
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  for port in 24567 24569 24570; do ufw allow "$port/udp" >/dev/null; done
  echo "Opened UDP 24567, 24569 and 24570 in ufw."
fi
sleep 8
systemctl --no-pager --lines=12 status moh-heroes || true
echo
echo "Running. Your provider may have a firewall of its own: open UDP 24567, 24569 and 24570 there too."
