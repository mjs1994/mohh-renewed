"""The build workspace: the two discs unpacked, and a copy of the project's own files. Nothing outside it is written."""
import hashlib, re, shutil
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

try: from .iso import Disc, DiscError
except ImportError: from iso import Disc, DiscError

# Fingerprint: SHA-256 over "PATH SIZE SHA256\n" of every file on the disc, sorted by path. Padding or a different sector order do not matter.
GAMES = {
    "ULUS-10141": ("Medal of Honor: Heroes", "MOH_HEROES", 542, "257a442cb0bfa5bb5969c38af4f6ec54a3e1344626d07af2760c8371127b569a"),
    "ULUS-10310": ("Medal of Honor: Heroes 2", "MOH_HEROES_2", 444, "fd01ddd8b29aa612d1bedfa66d201434c2e00a48a2876d556c029c92b67e5ab2"),
}
PROJECT, RESEARCH, GAME_FILES = "MOH-Heroes-Homebrew", "moh-heroes-research", "PSP"
FIXED_PATH = re.compile(r"D:(?:/|\\{1,2})Emulation(?:/|\\{1,2})PSP(?![A-Za-z])((?:(?:/|\\{1,2})[\w.]+)*)")


def identify(paths):
    """{disc id: path}. Raises DiscError unless the images are exactly one of each supported game."""
    found = {}
    for path in paths:
        with Disc(path) as disc:
            name = disc.disc_id()
            if name not in GAMES:
                raise DiscError(f"{Path(path).name} is {name or 'an unknown game'}. Needed are the US discs: " + " and ".join(f"{g[0]} ({i})" for i, g in GAMES.items()) + ".")
            if name in found: raise DiscError(f"Both images are {GAMES[name][0]}. One of each game is needed.")
            if len(disc.files) != GAMES[name][2]: raise DiscError(f"{Path(path).name} has been changed: {len(disc.files)} files instead of {GAMES[name][2]}.")
            found[name] = Path(path)
    missing = [f"{g[0]} ({i})" for i, g in GAMES.items() if i not in found]
    if missing: raise DiscError("Both games are needed; nothing is built from one alone. Missing: " + " and ".join(missing) + ".")
    return found


def unpack(path, target, progress=lambda done, total: None):
    """Unpacks one disc and checks its fingerprint; a folder left by a stopped run is not taken for a whole one."""
    target = Path(target)
    done = target.with_name(target.name + ".ok")
    with Disc(path) as disc:
        game = GAMES[disc.disc_id()]
        if done.is_file() and done.read_text() == game[3] and all((target / n).is_file() and (target / n).stat().st_size == s for n, _, s in disc.files.values()): return False
        done.unlink(missing_ok=True)
        total, count, whole = sum(f[2] for f in disc.files.values()), 0, hashlib.sha256()
        for key, (name, _, size) in sorted(disc.files.items()):
            out = target / name
            out.parent.mkdir(parents=True, exist_ok=True)
            one = hashlib.sha256()
            with open(out, "wb") as file:
                for part in disc.chunks(key):
                    file.write(part); one.update(part); count += len(part)
                    progress(count, total)
            whole.update(f"{key} {size} {one.hexdigest()}\n".encode())
        if whole.hexdigest() != game[3]: raise DiscError(f"{Path(path).name} is not an unchanged copy of {game[0]}: its contents differ from the disc this was made for.")
        done.write_text(game[3])
        return True


def unpack_both(found, root, progress=lambda name, done, total: None):
    with ThreadPoolExecutor(2) as pool:
        jobs = [pool.submit(unpack, path, Path(root) / GAME_FILES / GAMES[name][1], lambda d, t, n=name: progress(n, d, t)) for name, path in found.items()]
        for job in jobs: job.result()


def copy_scripts(source, target, games):
    """Copies Python scripts; the author's fixed folder of game files becomes the workspace's."""
    where = Path(games).resolve().as_posix()
    for file in sorted(Path(source).rglob("*.py")):
        if "__pycache__" in file.parts: continue
        out = Path(target) / file.relative_to(source)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(FIXED_PATH.sub(lambda found: where + re.sub(r"\\{1,2}", "/", found.group(1)), file.read_bytes().decode("utf8")).encode("utf8"))
