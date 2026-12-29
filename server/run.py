#!/usr/bin/env python3
"""Runs everything on the server: the finder and one dedicated game for each file in games/. Whatever stops is started again."""
import os, shutil, signal, subprocess, sys, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("MOH_DATA", HERE / "data"))
stopping = False

def commands():
    found = {"finder": [sys.executable, "-u", str(HERE / "finder.py"), *os.environ.get("MOH_FINDER_OPTIONS", "").split()]}
    for config in sorted((HERE / "games").glob("*.json"))[:8]:
        # Line by line into the journal: held back, the last lines before a crash are lost with it.
        found[config.stem] = (["stdbuf", "-oL"] if shutil.which("stdbuf") else []) + [str(HERE / "godot-server.x86_64"), "--main-pack", str(HERE / "heroes-server.pck"), "--", "--dedicated", f"--server-config={config}"]
    return found

def start(name, command):
    home = DATA / name; home.mkdir(parents=True, exist_ok=True)
    print(f"[{name}] starting", flush=True)
    return subprocess.Popen(command, cwd=HERE, env=dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home), HOME=str(home)))

def stop(*_):
    global stopping
    stopping = True

def main():
    signal.signal(signal.SIGTERM, stop); signal.signal(signal.SIGINT, stop)
    all_of_them, running, again = commands(), {}, {}
    while not stopping:
        now = time.monotonic()
        for name, command in all_of_them.items():
            process = running.get(name)
            if process and process.poll() is None: continue
            if process:
                print(f"[{name}] stopped with {process.returncode}, again in 5 seconds", flush=True)
                running[name], again[name] = None, now + 5
            elif now >= again.get(name, 0): running[name] = start(name, command)
        time.sleep(0.5)
    alive = [p for p in running.values() if p and p.poll() is None]
    for process in alive: process.terminate()
    until = time.monotonic() + 8
    for process in alive:
        try: process.wait(max(0.1, until - time.monotonic()))
        except subprocess.TimeoutExpired: process.kill()

if __name__ == "__main__": main()
