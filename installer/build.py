"""Makes the game from the player's own two discs:  python installer/build.py HEROES1.iso HEROES2.iso [--targets windows,vita] [--work FOLDER]"""
import argparse, json, os, shutil, signal, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import fetch, finished, recipe, workspace
from iso import Disc, DiscError
ROOT = HERE.parent


class BuildError(Exception): pass


HOME = {"win32": Path(os.environ.get("LOCALAPPDATA", Path.home())), "darwin": Path.home() / "Library/Application Support"}.get(sys.platform, Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")))
TOOLS = Path(os.environ.get("HEROES_TOOLS") or HOME / "HeroesRenewedTools")
# What signs the player's Android builds. A new one would mean uninstalling the game, saves and all, to update it: so it
# stays when the work folder and the tools go.
KEYSTORE = HOME / "HeroesRenewedKeys/android-debug.keystore"

# The tools give each engine run a user folder of its own in APPDATA, which only Windows knows. This does the same elsewhere.
LAUNCHER = """#!/bin/sh
if [ -n "$APPDATA" ]; then
  mkdir -p "$APPDATA/Godot"
  if [ "$(uname)" = Darwin ]; then
    mkdir -p "$APPDATA/Library/Application Support"
    ln -sfn "$APPDATA/Godot" "$APPDATA/Library/Application Support/Godot"
    export HOME="$APPDATA"
  else
    ln -sfn "$APPDATA/Godot" "$APPDATA/godot"
    export XDG_DATA_HOME="$APPDATA" XDG_CONFIG_HOME="$APPDATA" XDG_CACHE_HOME="$APPDATA/cache"
  fi
fi
exec "%s" "$@"
"""
PYTHON = Path(sys.executable)
if PYTHON.name.lower() == "pythonw.exe": PYTHON = PYTHON.with_name("python.exe")   # the window's Python has nowhere to write to
ENGINE_VERSION = "3.5.3.stable.custom_build.f4cf737d9"


HINTS = {("darwin", "engine"): "On Apple silicon it needs Rosetta:  softwareupdate --install-rosetta",
         ("darwin", "vgmstream"): "It needs these from Homebrew:  brew install ffmpeg libogg libvorbis mpg123",
         ("darwin", "blender"): "Only Macs with Apple silicon can be used.",
         ("linux", "engine"): "It needs the usual X11 and OpenGL libraries:  libx11-6 libxcursor1 libxinerama1 libxrandr2 libxi6 libgl1",
         ("linux", "blender"): "It needs the usual X11 libraries:  libx11-6 libxxf86vm1 libxfixes3 libxi6 libxkbcommon0 libsm6 libgl1 libegl1"}


def android_sdk():
    places = [os.environ.get("ANDROID_HOME"), os.environ.get("ANDROID_SDK_ROOT"), HOME / "Android/Sdk", Path.home() / "Android/Sdk", Path.home() / "Library/Android/sdk"]
    for place in filter(None, places):
        if list(Path(place).glob("build-tools/*/apksigner*")) and list(Path(place).glob("platform-tools/adb*")): return str(Path(place))


def java_home():
    keytool = "keytool.exe" if os.name == "nt" else "keytool"
    program = shutil.which("java")
    places = [os.environ.get("JAVA_HOME"), Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Android/Android Studio/jbr",
              "/Applications/Android Studio.app/Contents/jbr/Contents/Home", Path(program).resolve().parent.parent if program else None]
    return next((str(Path(p)) for p in places if p and (Path(p) / "bin" / keytool).is_file()), None)


def android_problem():
    """Why this computer cannot build for Android, or nothing. Google's SDK has a licence of its own, so it is not fetched."""
    if android_sdk() and java_home(): return ""
    return "Android needs Android Studio (or its SDK with build-tools and platform-tools, and Java). Install it, then open the launcher again."


def check_targets(targets):
    """Said before anything is downloaded or made."""
    if "android" in targets and android_problem(): raise BuildError(android_problem())
    if "ios" not in targets: return
    sys.path.insert(0, str(ROOT / "tools"))
    import ios_export
    if problem := ios_export.problem(): raise BuildError(problem)


def have(targets=()):
    """What is already on this computer: ({program: path or None}, [programs still to be fetched])."""
    local, ours = HERE / "programs.local.json", ROOT / "tools/engine.local.json"
    known = {**(json.loads(ours.read_text()) if ours.is_file() else {}), **(json.loads(local.read_text()) if local.is_file() else {})}
    try: from imageio_ffmpeg import get_ffmpeg_exe
    except ImportError: get_ffmpeg_exe = lambda: None   # then it is fetched like the others
    found = {"engine": known.get("engine") or known.get("editor"), "templates": known.get("templates"), "blender": known.get("blender"),
             "ffmpeg": known.get("ffmpeg") or get_ffmpeg_exe(),   # the same one for everybody
             "vgmstream": known.get("vgmstream") or shutil.which("vgmstream-cli")}
    if not found["blender"]:   # only the version the recipe was proven with
        place = Path("/Applications/Blender.app/Contents/MacOS/Blender") if sys.platform == "darwin" else Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "Blender Foundation/Blender 5.3/blender.exe"
        if sys.platform == "darwin" and place.is_file() and "Blender 5.3" not in subprocess.run([str(place), "--version"], capture_output=True, text=True).stdout: place = Path("-")
        found["blender"] = str(place) if place.is_file() else None
    wanted = [name for name, path in found.items() if not path or not Path(path).exists()]
    if "android" in targets and "templates" not in wanted and not (Path(found["templates"]) / "android_debug.apk").is_file():
        wanted.append("templates"); found["templates"] = None
    if "templates" in wanted: wanted += [t for t in ("switch", "vita") if t in targets]
    if "server" in targets and sys.platform != "win32": wanted.append("windows_engine")   # the server package holds a Windows program too
    if "server" in targets: wanted.append("server")
    return found, wanted


def downloads(targets):
    """What a build for these would still download: [(name, bytes)]. Said before anything is fetched."""
    _, wanted = have(targets)
    return [(e["name"], e["bytes"]) for e in fetch.entries(wanted) if not fetch.present(e, TOOLS)]


def programs(targets=(), report=print, meter=None):
    """The engine, its export templates, Blender, ffmpeg and vgmstream: ours if named or installed, otherwise fetched from their makers."""
    missing = []
    for module in ("numpy", "PIL"):
        try: __import__(module)
        except ImportError: missing.append({"PIL": "pillow"}.get(module, module))
    if missing: raise BuildError("Python needs these first:  python -m pip install " + " ".join(missing))
    found, wanted = have(targets)
    try: found.update({name: str(path) for name, path in fetch.fetch(wanted, TOOLS, report, meter).items()} if wanted else {})
    except fetch.FetchError as error: raise BuildError(str(error))
    absent = [name for name in ("engine", "templates", "blender", "ffmpeg", "vgmstream") if not found.get(name) or not Path(found[name]).exists()]
    if absent: raise BuildError("Still needed: " + ", ".join(absent))
    checks = {"engine": ["--version"], "vgmstream": ["-V"], "blender": ["--version"]} if sys.platform != "win32" else {}
    for name, words in checks.items():
        try: works = subprocess.run([found[name], *words], capture_output=True, timeout=60).stdout.strip()
        except OSError: works = b""
        if not works: raise BuildError(f"{name} does not start on this computer. {HINTS.get((sys.platform, name), '')}")
    return found


# Seconds each part usually takes, measured roughly; they only shape the progress bars.
READING, FINISHING = 8, 10
STAGE_SECONDS = (35, 55, 55, 10, 10, 20, 40, 10, 80, 2, 80, 10, 55)


def export_seconds(target): return 135 if target == "android" else 80


class Build:
    meter, metered = staticmethod(lambda *_: None), False   # nobody is watching the bars

    def __init__(self, work, report=print, targets=(), meter=None):
        self.targets, self.running = targets, set()
        # meter("plan", seconds), meter("start", name, seconds, timed) and meter("part", share); timed: time is all there is to go by
        if meter: self.meter, self.metered = meter, True
        self.work, self.report, self.stop = Path(work).resolve(), report, threading.Event()
        self.project, self.research, self.games = (self.work / n for n in (workspace.PROJECT, workspace.RESEARCH, workspace.GAME_FILES))
        if self.work == ROOT or ROOT in self.work.parents and self.work.name != "recomp-work": raise BuildError("The work folder must not be the project itself.")

    def resume(self, images):
        workspace.identify(images)
        self.tools = programs(self.targets, self.report)
        if not self.research.is_dir(): raise BuildError("There is no earlier run in this folder.")
        self.ready()
        self.scripts()   # they may have been corrected since

    def scripts(self):
        workspace.copy_scripts(HERE / "recovery", self.research, self.games)
        workspace.copy_scripts(ROOT / "tools", self.project / "tools", self.games)
        for file in (ROOT / "tools").glob("*.gd"): shutil.copy2(file, self.project / "tools")

    def prepare(self, images):
        check_targets(self.targets)
        found = workspace.identify(images)   # both or nothing, before any file is written
        self.meter("plan", sum(fetch.seconds(size) for _, size in downloads(self.targets)) + READING + sum(STAGE_SECONDS) + sum(map(export_seconds, self.targets)) + FINISHING)
        self.tools = programs(self.targets, self.report, self.meter if self.metered else None)
        self.ready()
        self.report("Unpacking and checking both discs")
        self.meter("start", "Reading your discs", READING, False)
        sizes, read, shown = {}, {}, [0]
        for name, path in found.items():
            with Disc(path) as disc: sizes[name] = sum(f[2] for f in disc.files.values())
        def reading(name, done, total):
            read[name] = done
            percent = 100 * sum(read.values()) // sum(sizes.values())
            if percent != shown[0]: shown[0] = percent; self.meter("part", percent / 100)
        workspace.unpack_both(found, self.work, reading)
        old = self.project / "builds/keys/android-debug.keystore"   # 0.1.0 kept it in the work folder
        if old.is_file() and not KEYSTORE.exists():
            KEYSTORE.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(old, KEYSTORE)
        for folder in (self.project, self.research):   # a clean start: these hold only what this program made
            if folder.exists(): shutil.rmtree(folder)
        self.scripts()
        for name in recipe.OWN_FOLDERS:
            if (ROOT / name).is_dir(): shutil.copytree(ROOT / name, self.project / name, dirs_exist_ok=True)
        for name in recipe.OWN_FILES:
            if (ROOT / name).is_file():
                (self.project / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / name, self.project / name)
        (self.project / "tools/engine.local.json").write_text(json.dumps({"editor": self.tools["engine"], "templates": self.tools["templates"], "version": ENGINE_VERSION, "windows_engine": self.tools.get("windows_engine"),
            **({"android_sdk": android_sdk(), "java_home": java_home(), "android_keystore": str(KEYSTORE)} if "android" in self.targets else {})}))
        for name in ("logs", "docs", "assets/characters/models", "assets/characters/arms", "assets/characters/animations", "assets/campaign/missions", "assets/ui/original", "assets/ui/hud", "assets/ui/renders/weapons", "assets/ui/renders/uniforms"):
            (self.project / name).mkdir(parents=True, exist_ok=True)

    def ready(self):
        """Names and wrappers for the programs, in the work folder."""
        folder = self.work / "bin"; folder.mkdir(parents=True, exist_ok=True)
        windows = sys.platform == "win32"
        ffmpeg = folder / ("ffmpeg.exe" if windows else "ffmpeg")   # some steps call it by this name
        if Path(self.tools["ffmpeg"]).resolve() != ffmpeg.resolve(): shutil.copy2(self.tools["ffmpeg"], ffmpeg)
        self.tools["ffmpeg"] = str(ffmpeg)
        if not windows:
            launcher = folder / "engine"
            launcher.write_text(LAUNCHER.replace("%s", self.tools["engine"])); launcher.chmod(0o755); ffmpeg.chmod(0o755)
            self.tools["engine"] = str(launcher)

    def step(self, step):
        label, where, command = step
        if self.stop.is_set(): raise BuildError("Stopped")
        words = {"python": str(PYTHON), "installer": str(HERE), "h1": str(self.games / "MOH_HEROES/PSP_GAME/USRDIR"), **self.tools}
        log = self.work / "logs" / (label + ".log")
        log.parent.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ, PYTHONIOENCODING="utf8", PYTHONDONTWRITEBYTECODE="1")
        env["PATH"] = str(Path(self.tools["ffmpeg"]).parent) + os.pathsep + env["PATH"]
        env["IMAGEIO_FFMPEG_EXE"] = self.tools["ffmpeg"]
        if (TOOLS / "ffmpeg/imageio_ffmpeg").is_dir(): env["PYTHONPATH"] = os.pathsep.join(filter(None, (env.get("PYTHONPATH"), str(TOOLS / "ffmpeg"))))
        user = self.work / "engine-user" / label   # never the player's own settings
        user.mkdir(parents=True, exist_ok=True)
        env.update(APPDATA=str(user), LOCALAPPDATA=str(user), GODOT_NO_MOUSE_CAPTURE="1")
        began = time.time()
        with open(log, "w", encoding="utf8") as out:
            done = subprocess.Popen([part.format(**words) for part in command], cwd=self.research if where == recipe.R else self.project, env=env, stdin=subprocess.DEVNULL, stdout=out,
                                    stderr=subprocess.STDOUT, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), start_new_session=os.name != "nt")
            self.running.add(done)
            try: done.wait()
            finally: self.running.discard(done)
        if done.returncode:
            self.stop.set()
            last = [line for line in log.read_text(encoding="utf8", errors="replace").splitlines() if line.strip()][-1:]
            raise BuildError(f"{label} failed: {last[0][:200] if last else 'no output'}\nThe whole log: {log}")
        return label, time.time() - began

    def cancel(self):
        """Stops the steps under way, with everything they started."""
        self.stop.set()
        for job in list(self.running):
            if os.name == "nt": subprocess.run(["taskkill", "/T", "/F", "/PID", str(job.pid)], capture_output=True, creationflags=subprocess.CREATE_NO_WINDOW)
            else:
                try: os.killpg(job.pid, signal.SIGTERM)
                except ProcessLookupError: pass

    def assets(self, first=1):
        for number, (title, lanes) in enumerate(recipe.STAGES, 1):
            if number < first: continue
            if number == len(recipe.STAGES): self.forget_paths()   # before the maps are prepared: that notes the fingerprint of every file it used
            began = time.time()
            self.meter("start", title, STAGE_SECONDS[number - 1], True)
            count, ended = sum(map(len, lanes)), []
            def run(lane):
                for step in lane: self.step(step); ended.append(step); self.meter("part", len(ended) / count)
            with ThreadPoolExecutor(len(lanes)) as pool:
                jobs = [pool.submit(run, lane) for lane in lanes]
                errors = [job.exception() for job in jobs]
            errors = [error for error in errors if error]
            if errors: raise next((error for error in errors if str(error) != "Stopped"), errors[0])   # the reason, not the other lanes' stopping
            self.report(f"[{number}/{len(recipe.STAGES)}] {title}: {time.time() - began:.0f} s")

    def forget_paths(self):
        """The recovered lists name the file each thing came from; keep the disc's path, not this computer's folders."""
        import re
        def form(folder): return r"(?:/|\\{1,2})".join(re.escape(part.rstrip("\\/")) for part in folder.parts)
        ours = re.compile("(?:" + "|".join(form(f) for f in (self.games, self.work, HERE.parent)) + r")(?:(?:/|\\{1,2})|(?=\"))", re.I)
        for file in (self.project / "assets").rglob("*.json"):
            text = file.read_bytes().decode("utf8")
            clean = ours.sub("", text)
            if clean != text:
                json.loads(clean)
                file.write_bytes(clean.encode("utf8"))

    def missing(self):
        """Files a finished game holds that this run has not made."""
        needed = json.loads((HERE / "needed.json").read_text())
        return [name for name in needed if not (self.project / name).is_file()]

    def games_for(self, targets):
        missing = self.missing()
        (self.work / "missing.json").unlink(missing_ok=True)
        if missing:
            (self.work / "missing.json").write_text(json.dumps(missing, indent=1))
            raise BuildError(f"No game was built: {len(missing)} of its files cannot be made from the discs yet. They are listed in {self.work / 'missing.json'}")
        runtime = "research/vita_native_20261120/Homebrodot-Godot-f4cf737/bin/temp-build"
        if "vita" in targets and (ROOT / runtime / "eboot.bin").is_file():   # otherwise the one in platform/vita/runtime
            (self.project / runtime).mkdir(parents=True, exist_ok=True)
            for name in ("eboot.bin", "godot.vita.opt.32"): shutil.copy2(ROOT / runtime / name, self.project / runtime / name)
        if "server" in targets:
            server = self.project / "builds/server"; server.mkdir(parents=True, exist_ok=True)
            try: engine = fetch.fetch(["server"], TOOLS, self.report)["server"]
            except fetch.FetchError as error: raise BuildError(str(error))
            shutil.copyfile(engine, server / "godot-server.x86_64")
            (server / "linux-runtime.json").write_text(json.dumps({"version": "3.5.3.stable", "platform": "Linux x86_64 server", "runtime_sha256": fetch.digest(engine)}, indent=2))
        # One after another: they share the project's folders and most of the computer's memory.
        for target in targets:
            name = recipe.TARGETS[target]
            command = (["{python}", "-c", "import json,sys;sys.path.insert(0,'tools');import server_package;server_package.build(json.load(open('tools/engine.local.json'))['editor'])"]
                       if target == "server" else ["{python}", "tools/package_all.py", "--targets", name])
            self.meter("start", f"Building the {finished.KINDS[target][1]} version", export_seconds(target), True)
            _, seconds = self.step(("export_" + target, recipe.P, command))
            made = self.project / "builds" / name
            if not made.is_dir() or not any(made.iterdir()): raise BuildError(f"The {target} export left nothing in {made}")
            self.report(f"{target}: {seconds:.0f} s, in {made}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("images", nargs="*", type=Path, help="the .iso files of both games")
    parser.add_argument("--targets", default="windows", help=", ".join(recipe.TARGETS))
    parser.add_argument("--work", type=Path, default=Path.home() / "MOH-Heroes-Renewed-Build")
    parser.add_argument("--assets-only", action="store_true")
    parser.add_argument("--from-stage", type=int, default=1, help="go on from this stage of an earlier run")
    args = parser.parse_args()
    targets = [t.strip() for t in args.targets.split(",") if t.strip()]
    if unknown := [t for t in targets if t not in recipe.TARGETS]: parser.error("Unknown target: " + ", ".join(unknown))
    try:
        build = Build(args.work, lambda text: print(text, flush=True), targets)
        build.resume(args.images) if args.from_stage > 1 else build.prepare(args.images)
        build.assets(args.from_stage)
        if not args.assets_only: build.games_for(targets)
    except (BuildError, DiscError) as error:
        print("\n" + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__": sys.exit(main())
