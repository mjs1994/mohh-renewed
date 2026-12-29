"""Gets the programs the build needs from their makers, once, into one folder. A download whose fingerprint is not the expected one is thrown away."""
import hashlib, json, os, shutil, subprocess, sys, tarfile, tempfile, urllib.request, zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path, PurePosixPath

HERE = Path(__file__).resolve().parent


class FetchError(Exception): pass


def download(entry, folder, report=print, progress=lambda done, total: None):
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / entry["url"].rsplit("/", 1)[1]
    def good(): return target.is_file() and target.stat().st_size == entry["bytes"] and digest(target) == entry["sha256"]
    if good(): return target
    report(f"Downloading {entry['name']}, {entry['bytes'] // 1_000_000} MB")
    part = target.with_name(target.name + ".part")
    try:
        with urllib.request.urlopen(urllib.request.Request(entry["url"], headers={"User-Agent": "python"}), timeout=60) as source, open(part, "wb") as out:
            while chunk := source.read(1 << 18): out.write(chunk); progress(out.tell(), entry["bytes"])
    except OSError as error:
        part.unlink(missing_ok=True)
        raise FetchError(f"{entry['name']} could not be downloaded: {error}")
    if digest(part) != entry["sha256"]:
        part.unlink()
        raise FetchError(f"{entry['name']} is not the expected file; it was thrown away.")
    part.replace(target)
    return target


def digest(path):
    with open(path, "rb") as file: return hashlib.file_digest(file, "sha256").hexdigest()


def unpack(archive, folder, only=None):
    """Only plain paths below the folder; `only` picks file names."""
    if archive.name.endswith(".tar.xz"):
        if (folder / ".unpacked").is_file(): return
        with tarfile.open(archive) as source: source.extractall(folder, filter="data")   # refuses paths and links that lead out of the folder
        return (folder / ".unpacked").touch()
    if archive.name.endswith(".dmg"):
        if (folder / ".unpacked").is_file(): return
        with tempfile.TemporaryDirectory() as place:
            subprocess.run(["hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", place, str(archive)], check=True, stdout=subprocess.DEVNULL)
            try:
                for app in Path(place).glob("*.app"): shutil.copytree(app, folder / app.name, symlinks=True, dirs_exist_ok=True)
            finally: subprocess.run(["hdiutil", "detach", place], check=True, stdout=subprocess.DEVNULL)
        return (folder / ".unpacked").touch()
    with zipfile.ZipFile(archive) as source:
        for info in source.infolist():
            path = PurePosixPath(info.filename.replace("\\", "/"))
            if info.is_dir() or only and path.name not in only: continue
            if path.is_absolute() or ".." in path.parts or ":" in info.filename: raise FetchError(f"{archive.name} holds an unsafe name")
            target = folder / path.name if only else folder / path
            if target.is_file() and target.stat().st_size == info.file_size: continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(source.read(info))


def entries(names):
    return [e for e in json.loads((HERE / "programs.json").read_text()) if e["name"] in names and e.get("system", sys.platform) == sys.platform]


def present(entry, home):
    """Downloaded in an earlier run (checked in full only when it is used)."""
    target = home / "downloads" / entry["url"].rsplit("/", 1)[1]
    return target.is_file() and target.stat().st_size == entry["bytes"]


def seconds(size):
    """A guess at what a download takes, for the overall bar."""
    return size / 8e6 + 3


def fetch(names, home, report=print, meter=None):
    """Returns {program: its path}. `home` keeps the downloads for the next time."""
    wanted = entries(names)
    if meter: archives = [None] * len(wanted)   # one after another, so that each has a bar of its own
    else:
        with ThreadPoolExecutor(3) as pool: archives = list(pool.map(lambda e: download(e, home / "downloads", report), wanted))
    found = {}
    for entry, archive in zip(wanted, archives):
        folder = home / entry["folder"]
        if meter:
            if not present(entry, home): meter("start", f"Downloading {entry['name']}", seconds(entry["bytes"]), False)
            archive = download(entry, home / "downloads", report, lambda done, total: meter("part", 0.9 * done / total))
        unpack(archive, folder, entry.get("only"))
        place = folder if entry["program"] == "." else next(iter(sorted(folder.rglob(entry["program"]))), None)
        if place is None: raise FetchError(f"{entry['name']} does not hold {entry['program']}")
        if place.is_file() and not os.access(place, os.X_OK): place.chmod(0o755)   # macOS objects to changes inside an app
        found[entry["name"]] = place
    return found


if __name__ == "__main__": print(fetch(sys.argv[2:], Path(sys.argv[1])))
