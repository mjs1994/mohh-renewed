"""Recovery steps that were once done by hand: run inside the workspace's research folder, as  python sources.py STEP."""
import json, shutil, struct, sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path.cwd()
sys.path.insert(0, str(HERE))
OUT, PROJECT = HERE / "extracted", HERE.parent / "MOH-Heroes-Homebrew"
DATA = HERE.parent / "PSP/MOH_HEROES/PSP_GAME/USRDIR/data"
PLAYED = "2_181 2_182 2_183 2_184 2_185 2_281 2_282 2_283 2_285 2_286 2_381 2_382 2_383 2_384 2_386".split()
MORE = "1_101 1_102 1_103 2_115".split()   # their textures are used by the others


def level(name): return DATA / name[0] / name / "level_a.str"


def banks():
    """The whole animation banks next to their named slices: channels point into shared data."""
    for name in ("1_101", "2_115"):
        for file in ("anim.bnk", "animcrc.txt"):
            shutil.copyfile(level(name).with_name(file), OUT / "animation_banks" / name / ("source_" + file))


def model_locations():
    """Which level holds which model."""
    from eagl_models import Elf
    from str_assets import Stream
    found = {}
    for path in sorted(DATA.glob("[12]/*/level_a.str")):
        stream = Stream(path)
        for record in stream.records:
            blob = stream.blob(record)
            if not blob or not blob.startswith(b"\x7fELF"): continue
            names = Elf(blob).symbols_with("__Model:::")
            if len(names) == 1:
                where = found.setdefault(names[0]["name"].split(":::")[-1], [])
                if path.parent.name not in where: where.append(path.parent.name)
    (OUT / "all_model_locations.json").write_text(json.dumps(found, indent=2), encoding="utf8")
    print(len(found), "models")


def _map(name):
    import contextlib, io
    import burger_rez, recover_cpt, recover_map, recover_texture_bundle
    with contextlib.redirect_stdout(io.StringIO()):
        burger_rez.extract(level(name).with_name("asyncstr.rez"), OUT / f"map_{name}")
        data = level(name).read_bytes()
        sheets, at = [], data.find(b"SHPM")
        while at >= 0:   # the level's own dictionary is the one with the most pictures
            size, count = struct.unpack_from("<II", data, at + 4)
            if 1 < count < 4096 and 16 + count * 8 < size <= len(data) - at: sheets.append((count, data[at:at + size]))
            at = data.find(b"SHPM", at + 4)
        sheet = max(sheets, key=lambda item: item[0])[1]
        source = OUT / "map_textures" / (name + ".shpm")
        source.parent.mkdir(parents=True, exist_ok=True)
        source.write_bytes(sheet)
        recover_texture_bundle.recover(source, source.with_suffix(""))
        if name in PLAYED:
            target = PROJECT / "assets/maps" / name
            collision = next((OUT / f"map_{name}").rglob("*_C_C0.cdb"))
            recover_map.recover(collision, target)
            draws = [d for part in sorted((OUT / f"map_{name}").rglob("*.cpt")) for d in recover_cpt.decode(part)]
            recover_cpt.write_glb(draws, source.with_suffix(""), target / "scenery.glb")
    return name


def maps():
    with ProcessPoolExecutor(6) as pool:
        for name in pool.map(_map, PLAYED + MORE): print("map", name, flush=True)


H2_PLAYED = "2_181 2_281 2_381 2_481 2_581 2_681".split()


def texture_addresses():
    """Heroes 2 multiplayer maps: which texture lies at which address of the display lists (the place of its palette)."""
    import re
    for name in H2_PLAYED:
        data, found = (HERE.parent / "PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data/2" / name / "level_a.str").read_bytes(), {}
        for match in re.finditer(b"SHPM", data):
            start = match.start()
            _, count, magic = struct.unpack_from("<II4s", data, start + 4)
            if count <= 1 or magic != b"G359": continue
            for i in range(count):
                tag, offset = struct.unpack_from("<4sI", data, start + 16 + i * 8)
                at = offset + (struct.unpack_from("<I", data, start + offset)[0] >> 8) + 16
                found[str(at)] = found[hex(at)] = tag.decode("latin1").strip("\0")
        (PROJECT / "assets/mohh2/maps" / name / "tbp_catalog.json").write_text(json.dumps(found, indent=2), encoding="utf8")
        print(name, len(found) // 2, "textures")


def _scenery(name):
    import subprocess
    subprocess.run([sys.executable, str(PROJECT / "tools/mohh2/export_cpt_scenery.py"), "--level", name], cwd=PROJECT, check=True)


def h2_scenery():
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(6) as pool: list(pool.map(_scenery, H2_PLAYED))


if __name__ == "__main__":
    {"banks": banks, "model_locations": model_locations, "maps": maps, "texture_addresses": texture_addresses, "h2_scenery": h2_scenery}[sys.argv[1]]()
