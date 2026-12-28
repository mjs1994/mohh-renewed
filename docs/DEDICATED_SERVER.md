# Heroes dedicated server

## Host a server that everyone can see

1. In the launcher tick **Dedicated server** and press **Build**. It is made from your own discs: it holds the game's files, so do not share it.
2. Change `server.json`: the server's name, the port and the maps.
3. Open that **UDP** port (24567 unless changed) on your router or provider's firewall, to the computer that runs it.
4. Start it: `start-server.cmd` on Windows, `./start-server.sh` on Linux.

That is all: it announces itself to the official list, which shows it to every player once it has answered from outside (within a minute).
If it does not appear, the port is not open. Players see only servers of their own version, so rebuild after updating the launcher.

For a VPS with a list of games for all platforms, use the ready package described in [VPS_SERVER.md](VPS_SERVER.md). This page explains the dedicated game itself.

The server uses Godot 3.5.3 / ENet. It is independent of Steam and has no accounts or ranked backend. LAN and direct-IP clients use the normal Multiplayer menu. Use clients built from the same revision.

## Run the packaged server

Windows: extract the complete ZIP, edit `server.json`, then run `start-server.cmd`. Run `start-client.cmd` for the matching updated desktop game client. The bundled Homebrodot runtime is used with its render loop disabled, no game window, Dummy audio, no playable host, no local input and no displayed menus. The server retains nonparticipant helper objects/resources used by existing gameplay code; dedicated remote humans/bots use metadata-only actors with collision bodies rather than rendered models. This is not a stripped physics-only asset pack.

Linux x86-64: the official Godot **3.5.3 server/headless** runtime is bundled as `godot-server.x86_64`. Its download is checked against the official SHA-512 release checksum; provenance is in `linux-runtime.json`. Extract `heroes-dedicated-server-linux.tar.gz`, edit `server.json`, then run `./start-server.sh`. The TAR preserves executable bits. If extracting the combined ZIP with a tool that discards permissions, run `chmod +x start-server.sh godot-server.x86_64` first. `GODOT_SERVER_BIN` can override the bundled runtime. This is an x86-64 Linux/glibc build, not an ARM/Raspberry Pi build. Do not use Godot 4.

```sh
mkdir heroes-server
cd heroes-server
tar -xzf /path/to/heroes-dedicated-server-linux.tar.gz
# Edit server.json for your rotation and port.
./start-server.sh
```

The Linux executable and packaged game are tested in Ubuntu WSL with two Windows clients through TDM/Deathmatch rotation, bot fill, match logs and personal-stat receipts. This is local virtual-network testing, not a public Internet or physical-console test. The launcher enables line-buffered output with `stdbuf` when available, so service/redirected logs show readiness immediately.

From source:

```powershell
& 'path/to/godot-3.5.3.exe' --path . --no-window --audio-driver Dummy --video-driver GLES2 -- --dedicated --server-config=config/server.json
```

Build with `python tools/build.py server`; inspect and boot the result with `python tools/verify_packs.py server`. `python tools/setup_linux_server.py` downloads/verifies the Linux runtime when setting up a clean build workspace; subsequent server builds retain and bundle it. Building preserves an existing packaged `server.json`; updated defaults are written to `server.example.json`. Default `all` still builds the existing Vita/Switch targets.

## Configuration

`server.json` contains the name, UDP port (default24567), capacity1-32, intermission1-60 seconds, Hardcore/friendly-fire flags, match log path, and rotation. Each rotation entry selects a map ID, mode ID, bot fill total and optional score/time/round limits. Copy examples from `server.example.json`. Available modes: dm, tdm, infiltration, demolition, hold_the_line, battlelines, domination. Map IDs must exist in the included project catalog. Invalid JSON, unknown modes/maps, bad capacity fail startup with exit code2. 

The default rotation is Holland Bridge TDM, Holland Bridge FFA, then Airfield Infiltration. Bot fill defaults Off. Bot fill works in every mode but the campaign and counts humans plus bots, excluding the server. Fill-to32 is locally tested with two Windows clients on the Linux server; oversized bot state updates are split into bounded packets. This does not establish32-human/WAN or console performance. `bot_fill: 4` maintains four participants. The server supports32 human connections without reserving a host player slot.

The server loads the first match immediately. Without bot fill, FFA waits for two ready humans; team modes require ready humans on both sides. Then the15-second warmup runs and everyone respawns/restores for live play. Match victory or timeout writes one result and advances after the intermission. Players remain connected through map/mode changes. No manual Start button or playable server soldier is required. A match with time_limit0 can run indefinitely until its score/objective condition is met.

For Internet direct joining, make the configured UDP port reachable at the server's public endpoint. LAN beacons use UDP24568. A dedicated server does not provide NAT traversal, authentication or DDoS protection. It announces itself to the lists named in `config/online.json` and `online.txt`; add `"finder": "none.invalid"` to `server.json` to stay private.

Stop with Ctrl+C or terminate the process. Match logs close/flush after each completed match. An interrupted in-progress match has no completed result.

## Text entry and input

In-game chat and focused text fields block gameplay movement, lean, look, aim, jump, crouch, firing, reload/weapon commands and objective Use. Opening chat clears existing lean/aim/sprint/zoom holds. Gravity, active reload completion, grenade fuses and live match simulation continue. Close chat to resume controls. Use the updated Windows client launcher when testing these changes; older clients do not contain the input guard or chunked bot-state receiver.

## Local stats and match logs

Normal clients keep `personal_stats.json` in Godot's `user://` directory. It holds a generated32-character profile ID, completed-match totals (matches/wins/losses/draws/kills/deaths/damage/headshots/score), and bounded match IDs for duplicate suppression. Preferences/callsign remain in the existing settings.cfg. Results screens show the personal record. Completed offline matches are included; network totals are applied from a host-issued final result for participating players. Local identity is not verified, and all of these stats are casual/unranked. Incomplete/disconnected matches do not gain completed-match totals. No global rankings, SQLite database or account service is required.

Saves use a temporary file and previous-good `.bak`, with fallback recovery. Back up the whole profile if moving machines. Separate installations/dev instances should use separate user-data directories; concurrent processes sharing one profile are not a supported multi-user database.

The dedicated server appends JSON Lines to `match_log` (default `user://server/matches.jsonl`). Each completed match records schema, random match ID, timestamp, map, mode, limits, winner/reason and participant rows, explicitly marked unranked. Rows can contain a client-supplied profile ID; it is metadata, not proof of identity. Logs are not uploaded and may be archived by the administrator. A future central service can import trusted results without changing the gameplay transport.

Godot user data normally resides under the platform's application-data directory in `Godot/app_userdata/MOH Heroes - Homebrew Prototype`. Server console output prints listening and match-ready/completed events. Development tests redirect user data into project logs.

## Practical limits

Two-client automated checks cover no ghost host, waiting, real warmup/timeouts, map/mode rotation, bot fill counts, match logs and persistent/deduplicated personal results. Larger WAN/player-count tests and Vita/Switch transport tests remain. Movement is still client-owned with host validation; dedicated hosting does not turn it into fully host-simulated movement. Objective placement/bot limitations remain as described in HANDOVER.
