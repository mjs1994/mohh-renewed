"""Recover original command/keyboard textures from bounded GUI archive members."""
import hashlib
import json
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[1]
RESEARCH = ROOT.parent / "moh-heroes-research"
sys.path.insert(0, str(RESEARCH))
from moh_assets import big_members
from recover_roster import decode_image


def main():
    output = ROOT / "assets/ui/original/communication"
    output.mkdir(exist_ok=True)
    inventory = []
    for screen in ["Command", "Keyboard"]:
        source = RESEARCH / f"extracted/archives/gui/pause.big/screens/hud/ScrHud{screen}.big"
        archive = source.read_bytes()
        member = next((o, n) for name, o, n in big_members(archive) if name.endswith(".msh"))
        data = archive[member[0]:member[0]+member[1]]
        if data[:4] != b"SHPM":
            raise ValueError("Unsupported GUI texture dictionary")
        count = struct.unpack_from("<I", data, 8)[0]
        entries = [struct.unpack_from("<4sI", data, 16+i*8) for i in range(count)]
        for i, (tag, offset) in enumerate(entries):
            end = entries[i+1][1] if i+1 < count else len(data)
            if not 16+count*8 <= offset < end <= len(data):
                raise ValueError("Invalid image bounds")
            payload = data[offset:end]
            # Same PSP BC3 alias already used by recover_menu_motion.py.
            decoded_payload = bytes([0x46])+payload[1:] if payload[0] == 0x47 else payload
            wrapper = struct.pack("<4sII4s4sI8s", b"SHPM", 32+len(payload), 1, b"G359", tag, 32, b"00000000")+decoded_payload
            target = output / f"{screen.lower()}_{i:02d}.png"
            info = decode_image(wrapper, target)
            inventory.append({"screen": screen, "index": i, "tag": tag.decode("ascii").strip(),
                              "source": str(source), "source_sha256": hashlib.sha256(archive).hexdigest(),
                              "member_offset": offset, "image_sha256": hashlib.sha256(payload).hexdigest(),
                              "path": "res://"+target.relative_to(ROOT).as_posix(), **info})
    (output / "catalog.json").write_text(json.dumps(inventory, indent=2)+"\n")
    # The command APT explicitly names moh_11 (caption) and moh_8 (Cancel).
    source_font = Path("D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/fonts/moh_8.mfn")
    data = source_font.read_bytes()
    if data[:4] != b"FntM": raise ValueError("Unsupported command font")
    count = struct.unpack_from("<H",data,10)[0]
    glyphs = struct.unpack_from("<I",data,20)[0]
    image = struct.unpack_from("<I",data,28)[0]
    payload = data[image:]
    header = struct.pack("<4sII4s4sI8s",b"SHPM",32+len(payload),1,b"G359",b"font",32,b"00000000")
    info = decode_image(header+payload,output/"moh_8.png")
    height = struct.unpack_from("<I",data,36)[0]
    lines = [f'info face="moh_8" size={height} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=0,0',
             f'common lineHeight={height+2} base={height} scaleW={info["width"]} scaleH={info["height"]} pages=1 packed=0',
             'page id=0 file="moh_8.png"', f'chars count={count}']
    for i in range(count):
        at = glyphs+i*16
        code,w,h,x,y = struct.unpack_from("<HBBHH",data,at)
        xo,yo = struct.unpack_from("<2b",data,at+9)
        advance = struct.unpack_from("<H",data,at+14)[0]
        if x+w > info["width"] or y+h > info["height"]: raise ValueError("Glyph exceeds font atlas")
        lines.append(f'char id={code} x={x} y={y} width={w} height={h} xoffset={xo} yoffset={yo} xadvance={advance} page=0 chnl=15')
    (output/"moh_8.fnt").write_text("\n".join(lines)+"\n")
    (output/"font_recovery.json").write_text(json.dumps({"source":str(source_font),"source_sha256":hashlib.sha256(data).hexdigest(),"glyphs":count,"image":info},indent=2)+"\n")
    print(f"Recovered {len(inventory)} original communication textures")


if __name__ == "__main__":
    main()
