"""What the author added to the recovered game: run inside the workspace's project, as  python finish.py STEP."""
import hashlib, json, shutil, sys
from pathlib import Path

HERE, PROJECT = Path(__file__).resolve().parent, Path.cwd()
RESEARCH, OWN = PROJECT.parent / "moh-heroes-research", HERE / "own"


def tuning():
    """Names, light, footsteps; routes and points; the changes to Holland's collision; three weapons of Heroes 2."""
    import collision_edit, window_panes
    shutil.copytree(OWN / "files", PROJECT, dirs_exist_ok=True)
    for name, changes in json.loads((OWN / "maps.json").read_text()).items():
        path = PROJECT / "assets/maps" / name / "map.json"
        info = json.loads(path.read_text(encoding="utf8"))
        info.setdefault("sky_profile", {}).update(changes.pop("sky_profile", {}))
        info.update(changes)
        path.write_text(json.dumps(info, indent=2) + "\n", encoding="utf8")
        spawns = path.with_name("spawns.json")
        if spawns.is_file():
            data = json.loads(spawns.read_text(encoding="utf8")); data["map_name"] = info["label"]
            spawns.write_text(json.dumps(data, indent=2) + "\n", encoding="utf8")
    holland = PROJECT / "assets/maps/2_285"
    collision_edit.apply(holland / "collision.bin", OWN / "holland_collision.json", holland / "collision_editable.glb")
    for name in ("2_285", "2_286"):
        if window_panes.open_windows(PROJECT / "assets/maps" / name / "scenery.glb") != 4: raise ValueError("Holland Bridge's windows were not found: " + name)
    path = PROJECT / "assets/weapons/catalog.json"
    weapons, extra = json.loads(path.read_text(encoding="utf8")), json.loads((OWN / "weapons.json").read_text())
    path.write_text(json.dumps([w for w in weapons if w["id"] not in {e["id"] for e in extra}] + extra, indent=2), encoding="utf8")


def pictures():
    """Muzzle flashes enlarged from the disc, Holland's river under the Sewers, the menu's shade."""
    from PIL import Image
    sheets = RESEARCH / "extracted/bridge_extra_textures"
    named = {entry["tag"]: entry["png"] for entry in json.loads((sheets / "manifest.json").read_text())}
    for tag, name in (("sDBJ", "smg"), ("66Wt", "rifle")):
        Image.open(sheets / named[tag]).convert("RGBA").resize((256, 256), Image.BICUBIC).save(PROJECT / f"assets/effects/original/flash_sheet_{name}.png")
    river = next((RESEARCH / "extracted/map_textures/2_285").glob("*_QItL.png"))
    sewers = PROJECT / "assets/maps/h2_2_381"
    shutil.copyfile(river, sewers / "water.png")
    (sewers / "water.source.json").write_text(json.dumps({"source_texture": "Holland Bridge QItL", "sha256": hashlib.sha256(river.read_bytes()).hexdigest(), "purpose": "Moving water under the map; Holland's river, not the original's"}, indent=2))
    shutil.copyfile(PROJECT / "assets/ui/original/netcore/StdArt_StdArt_16.png", PROJECT / "assets/ui/menu/h1/shade.png")
    font = PROJECT / "assets/ui/original/mainhud.fnt"   # the original's space is too narrow for our counters
    font.write_text(font.read_text().replace("char id=32 x=3 y=1 width=0 height=0 xoffset=0 yoffset=13 xadvance=2", "char id=32 x=3 y=1 width=0 height=0 xoffset=0 yoffset=13 xadvance=5"))


def artwork(logo=None, replace=False):
    """Icons and splashes: the disc's logo with our word below it, over a muted grey Holland Bridge; the Vita's opening screen shows the bridge in colour.
    Runs before the engine's first import (plain, it needs the icons) and again once the bridge has been photographed. The user's own pictures stay."""
    from PIL import Image, ImageEnhance, ImageFilter, ImageOps
    folder, shots = PROJECT / "platform/artwork", [PROJECT / f"logs/artwork/bridge_0{n}.png" for n in (0, 1)]
    folder.mkdir(parents=True, exist_ok=True)
    marker = PROJECT / "logs/artwork_made.json"
    ours = json.loads(marker.read_text()) if marker.is_file() else []
    if logo is None:
        logo, word = Image.open(PROJECT / "assets/ui/original/frontend/menu_logo.png").convert("RGBA"), Image.open(OWN / "renewed.png").convert("RGBA")
        logo = logo.crop(logo.getbbox()); logo = logo.resize((1200, logo.height * 1200 // logo.width), Image.LANCZOS)
        word = Image.merge("RGBA", [c.point(lambda v: v * 85 // 100) for c in word.split()[:3]] + [word.getchannel("A")])   # the disc's logo is not pure white
        word = word.resize((900, word.height * 900 // word.width), Image.LANCZOS)   # as wide as HEROES
        whole = Image.new("RGBA", (1200, logo.height + 30 + word.height)); whole.alpha_composite(logo); whole.alpha_composite(word, (150, logo.height + 30)); logo = whole

    def behind(size, muted):
        if not all(s.is_file() for s in shots): return Image.new("RGBA", size, "black")
        picture = ImageOps.fit(Image.open(shots[0 if muted else 1]).convert("RGB"), size, Image.LANCZOS)
        if muted:   # the tone of the main menu's film: grey, dark, darker to the edges
            picture = ImageEnhance.Brightness(ImageOps.autocontrast(ImageOps.grayscale(picture), cutoff=1)).enhance(.8).convert("RGB")
            shade = Image.new("L", size, 0); inner = tuple(int(v * .12) for v in size)
            shade.paste(255, (*inner, size[0] - inner[0], size[1] - inner[1])); shade = shade.filter(ImageFilter.GaussianBlur(min(size) * .12))
            picture = Image.composite(picture, ImageEnhance.Brightness(picture).enhance(.45), shade)
        else: picture = ImageEnhance.Color(ImageEnhance.Contrast(ImageEnhance.Brightness(picture).enhance(1.35)).enhance(1.12)).enhance(1.25)
        return picture.convert("RGBA")

    for name, size, share, high in (("application.png", (256, 256), .9, .5), ("windows.png", (256, 256), .9, .5), ("macos.png", (1024, 1024), .84, .5), ("android.png", (512, 512), .84, .5), ("linux.png", (256, 256), .9, .5),
                                    ("switch.jpg", (256, 256), .9, .5), ("vita-icon.png", (128, 128), .92, .5), ("vita-start.png", (280, 158), .8, .5), ("vita-splash.png", (960, 544), .3, .185), ("vita-background.png", (840, 500), 0, 0)):
        if (folder / name).is_file() and name not in ours and not replace: continue
        out = behind(size, name not in ("vita-splash.png", "vita-background.png"))
        if share or not shots[1].is_file():
            width = int(size[0] * (share or .4)); mark = logo.resize((width, logo.height * width // logo.width), Image.LANCZOS)
            place = ((size[0] - width) // 2, int(size[1] * (high or .5)) - mark.height // 2)
            shadow = Image.new("L", size); shadow.paste(mark.getchannel("A"), place)
            shadow = shadow.filter(ImageFilter.GaussianBlur(max(1, width / 45))).point(lambda v: min(255, int(v * 1.3)))
            out.paste((0, 0, 0, 255), (0, 0), shadow); out.alpha_composite(mark, place)
        out = out.convert("RGB")
        if name.startswith("vita"): out.quantize(palette=out.quantize(256), dither=Image.Dither.FLOYDSTEINBERG).save(folder / name, bits=8)   # the Vita takes only indexed pictures
        elif name.endswith("jpg"): out.save(folder / name, quality=92, progressive=False)
        else: out.save(folder / name)
        if name not in ours: ours.append(name)
    if not replace: marker.parent.mkdir(exist_ok=True); marker.write_text(json.dumps(ours))


def touch():
    """The grenades' buttons for touch screens, from the pictures of the models."""
    from PIL import Image
    for name in ("grenade_frag_gun_geo", "grenade_mills_geo", "grenade_stick_geo"):
        image = Image.open(PROJECT / f"assets/ui/renders/weapons/{name}.png").convert("RGBA")
        image = image.crop(image.getchannel("A").getbbox()); image.thumbnail((92, 92), Image.LANCZOS)
        out = Image.new("RGBA", (96, 96)); out.paste(image, ((96 - image.width) // 2, (96 - image.height) // 2)); out.save(PROJECT / f"assets/touch/{name}.png")


KINDS = {".glb": ("scene", "PackedScene", "scn"), ".png": ("texture", "StreamTexture", "stex"), ".wav": ("wav", "AudioStreamSample", "sample"), ".ogg": ("ogg_vorbis", "AudioStreamOGGVorbis", "oggstr")}


UNUSED = ("assets/mohh2/textures", "assets/mohh2/models", "assets/mohh2/maps")   # only needed on the way


def imports():
    """The engine's import settings for every file, so that it need not guess them. What the game never opens is set aside first."""
    for name in UNUSED:
        if (PROJECT / name).is_dir():
            aside = PROJECT.parent / "set-aside" / name
            shutil.rmtree(aside, ignore_errors=True); aside.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(PROJECT / name), str(aside))
    for name in ("research", "logs", "builds", "docs"):   # working folders the engine must not look into
        (PROJECT / name).mkdir(exist_ok=True); (PROJECT / name / ".gdignore").touch()
    settings = json.loads((OWN / "import_settings.json").read_text()); count = 0
    for file in sorted((PROJECT / "assets").rglob("*")):
        if file.suffix not in KINDS or Path(str(file) + ".import").exists(): continue
        name = file.relative_to(PROJECT).as_posix(); importer, kind, ending = KINDS[file.suffix]
        values = dict(settings["usual"][importer])
        for start, changed in settings["rules"]:
            if name.startswith(start): values.update({k: v for k, v in changed.items() if k in values})
        made = f"res://.import/{file.name}-{hashlib.md5(('res://' + name).encode()).hexdigest()}.{ending}"
        Path(str(file) + ".import").write_text(f'[remap]\n\nimporter="{importer}"\ntype="{kind}"\npath="{made}"\n\n[deps]\n\nsource_file="res://{name}"\ndest_files=[ "{made}" ]\n\n[params]\n\n' + "".join(f"{k}={v}\n" for k, v in values.items()), newline="\n")
        count += 1
    print(count, "settings")


if __name__ == "__main__": {"tuning": tuning, "pictures": pictures, "touch": touch, "artwork": artwork, "imports": imports}[sys.argv[1]]()
