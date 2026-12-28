"""Where a build happens, what stays of it, starting the finished game, and taking everything away again."""
import hashlib, json, os, shutil, subprocess, sys
from pathlib import Path

GAMES = "Heroes Renewed Game"
MARK = ".heroes-renewed-work"   # only folders carrying it are ever removed
OWN = {"win32": "windows", "darwin": "macos"}.get(sys.platform, "linux")
# target -> (folder the export leaves it in, folder it gets, the files that are the game; None: everything)
KINDS = {"windows": ("exe", "Windows", None), "linux": ("linux", "Linux", None), "macos": ("macos", "Mac", None), "ios": ("ios", "iPhone and iPad", None),
         "android": ("apk", "Android", (".apk",)),
         "vita": ("vita", "PS Vita", (".vpk",)), "switch": ("switch", "Switch", (".nro", ".pck")), "server": ("server", "Dedicated server", None)}
PROGRAM = {"windows": "medal-of-honor-heroes-renewed.exe", "linux": "medal-of-honor-heroes-renewed.x86_64"}


def fingerprint():
    """Changes when a release changes what gets built."""
    total = hashlib.sha256()
    for folder in ("installer", "tools", "scripts", "scenes", "shaders"):
        for file in sorted((Path(__file__).resolve().parent.parent / folder).rglob("*")):
            if file.is_file() and "__pycache__" not in file.parts: total.update(file.read_bytes())
    return total.hexdigest()


def stamps(save):
    try: return json.loads((Path(save) / GAMES / "built.json").read_text())
    except (OSError, ValueError): return {}


def stamp(save, targets, mark):
    (Path(save) / GAMES / "built.json").write_text(json.dumps({**stamps(save), **{target: mark for target in targets}}))


def built(save, targets, mark):
    """Whether this release has already made every one of these."""
    made = stamps(save)
    return all(made.get(t) == mark and (Path(save) / GAMES / KINDS[t][1]).is_dir() for t in targets)


def work_folder(save):
    """Inside the chosen folder. Windows refuses paths over 260 characters and the build nests deeply: there a long
    choice gets a short working folder at the top of the same drive."""
    inside = Path(save) / GAMES / "work"
    if sys.platform != "win32" or len(str(inside)) <= 85: return inside
    return Path(Path(save).anchor) / "HeroesRenewedWork"


def usable(work):
    return not work.exists() or (work / MARK).is_file() or not any(work.iterdir())


def mark(work):
    work.mkdir(parents=True, exist_ok=True)
    (work / MARK).write_text("Working files of the Heroes Renewed installer. They may be deleted.\n")


def collect(project, save, targets):
    """Moves the finished game out of the working folder. Returns {target: folder}."""
    made = {}
    for target in targets:
        source, name, kinds = KINDS[target]
        source, out = Path(project) / "builds" / source, Path(save) / GAMES / name
        out.mkdir(parents=True, exist_ok=True)
        for item in source.iterdir():
            if kinds and item.suffix not in kinds: continue
            old = out / item.name
            if old.is_dir() and not old.is_symlink(): shutil.rmtree(old)
            elif old.exists(): old.unlink()
            shutil.move(str(item), str(old))
        if target == "macos" and sys.platform == "darwin":   # an app ready to start, not a zip
            for archive in out.glob("*.zip"):
                for app in out.glob("*.app"): shutil.rmtree(app)
                subprocess.run(["ditto", "-x", "-k", str(archive), str(out)], check=True)
                archive.unlink()
        made[target] = out
    return made


def playable(save):
    """The finished game for this computer, or None."""
    folder = Path(save) / GAMES / KINDS[OWN][1]
    if OWN == "macos": return next(iter(sorted(folder.glob("*.app"))), None)
    program = folder / PROGRAM[OWN]
    return program if program.is_file() else None


def play(save):
    program = playable(save)
    if OWN == "macos": return subprocess.Popen(["open", str(program)])
    if OWN == "linux": program.chmod(0o755)
    environment = {k: v for k, v in os.environ.items() if k not in ("PYTHONHOME", "PYTHONPATH")}
    subprocess.Popen([str(program)], cwd=program.parent, env=environment)


def show(folder):
    if sys.platform == "win32": os.startfile(str(folder))
    else: subprocess.Popen(["open" if sys.platform == "darwin" else "xdg-open", str(folder)])


def size(path):
    total = 0
    for folder, _, files in os.walk(path):
        for name in files:
            try: total += os.lstat(os.path.join(folder, name)).st_size
            except OSError: pass
    return total


def remove(path):
    def writable(function, name, _):   # Windows will not delete read-only files
        os.chmod(name, 0o700); function(name)
    if Path(path).exists(): shutil.rmtree(path, onerror=writable)


def remove_work(work):
    if (Path(work) / MARK).is_file(): remove(work)
