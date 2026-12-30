"""The launcher without a window, for another launcher to drive (RecompLauncher):
    headless.py --prepare --disc1=A.iso --disc2=B.iso --out=DATA    makes this computer's game
    headless.py --play --out=DATA                                   starts it
Everything is written under DATA, the game's settings and saves included."""
import os, re, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def say(share, text): print(f"progress {share:.2f} {text}", flush=True)


def main(arguments):
    given = dict(a.split("=", 1) for a in arguments if a.startswith("--") and "=" in a)
    data = Path(given.get("--out") or os.environ.get("RECOMPLAUNCHER_DATA") or HERE.parent.parent / "data").resolve()
    os.environ["HEROES_TOOLS"] = str(data / "tools")   # before build is imported
    for name in ("PYTHONHOME", "PYTHONPATH"): os.environ.pop(name, None)   # the programs the build starts must use ours
    os.environ.update(PYTHONDONTWRITEBYTECODE="1", PYTHONIOENCODING="utf8")
    sys.path.insert(0, str(HERE))
    import build, finished, recipe, workspace
    from iso import Disc, DiscError
    game, stamp = data / finished.GAMES / finished.KINDS[finished.OWN][1], data / "built.txt"
    program = finished.playable(data)
    if "--play" in arguments:
        if not program: print("The game has not been made yet.", flush=True); return 4
        environment = {k: v for k, v in os.environ.items() if k not in ("PYTHONHOME", "PYTHONPATH")}
        user = data / "user"; user.mkdir(parents=True, exist_ok=True)   # settings and saves stay with the game
        environment.update(APPDATA=str(user), LOCALAPPDATA=str(user), XDG_DATA_HOME=str(user), XDG_CONFIG_HOME=str(user))
        if finished.OWN == "macos": program = next((program / "Contents/MacOS").iterdir())   # the program inside the app
        else: program.chmod(0o755)
        return subprocess.call([str(program)], cwd=program.parent, env=environment)
    mark = finished.fingerprint()
    if program and stamp.is_file() and stamp.read_text() == mark: say(1, "Already built"); return 0
    images = []
    for number, (disc_id, info) in enumerate(workspace.GAMES.items(), 1):
        path, name = given.get(f"--disc{number}", ""), None
        try:
            with Disc(path) as disc: name = disc.disc_id()
        except (DiscError, OSError): pass
        if name != disc_id:
            print(f"wrong-input disc{number} Disc {number} must be {info[0]}, US ({disc_id}).", flush=True); return 2
        images.append(path)
    work = finished.work_folder(data)   # a short folder at the drive's top when DATA is too deep for Windows
    if not finished.usable(work): print(f"{work} holds other things; move it aside.", flush=True); return 4
    stages = len(recipe.STAGES) + 1

    def report(text):
        found = re.match(r"\[(\d+)/(\d+)\]", text)
        report.share = max(report.share, int(found[1]) / stages if found else 0.02)
        say(report.share, text)
    report.share = 0.0
    finished.mark(work)
    try:
        job = build.Build(work, report, [finished.OWN])
        say(0, "Getting the tools"); job.prepare(images); job.assets(); job.games_for([finished.OWN])
        finished.collect(job.project, data, [finished.OWN])
    except (build.BuildError, DiscError, OSError) as error:
        print(str(error), flush=True); return 1
    finished.remove_work(work)
    stamp.write_text(mark)
    say(1, "Ready to play")
    return 0


if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
