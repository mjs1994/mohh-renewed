"""Recover effect textures through original typed grenade/rocket definition links."""
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT.parent/"moh-heroes-research"))
from str_assets import Stream
from recover_roster import decode_image


def main():
    source = Path("D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/data/2/2_285/level_a.str")
    stream = Stream(source)
    output = ROOT/"assets/effects/original"
    output.mkdir(parents=True,exist_ok=True)
    textures = {}
    definitions = []
    for record in stream.records:
        names = [stream.data[f["offset"]:f["offset"]+f["size"]].rstrip(b"\0").decode("ascii","replace") for f in record["fields"] if f["type"] == 2]
        names = [name for name in names if name.lower().endswith(".xdd") and re.search(r"grenade|rocket|bazooka|Wood02|Sand01|Water01",name,re.I)]
        if not names: continue
        linked = []
        for ref in stream.references(record):
            blob = stream.blob(ref)
            if not blob or blob[:4] != b"SHPM": continue
            if struct.unpack_from("<I",blob,8)[0] != 1: raise ValueError("Unexpected effect texture dictionary")
            key = "%08x" % ref["key"]
            if key not in textures:
                tag = blob[16:20].decode("ascii").strip()
                target = output/f"{tag}_{key}.png"
                info = decode_image(blob,target)
                strings = re.findall(rb"[A-Za-z][A-Za-z0-9_]{5,}",blob)
                textures[key] = {"key":key,"name":strings[-1].decode() if strings else tag,
                    "source_offset":ref["offset"],"source_sha256":hashlib.sha256(blob).hexdigest(),
                    "path":"res://"+target.relative_to(ROOT).as_posix(),**info}
            linked.append(key)
        # Retain numeric fields without inventing property names or emitter semantics.
        fields = [{"tag":"%08x" % f["tag"],"type":f["type"],
                   "bytes":stream.data[f["offset"]:f["offset"]+f["size"]].hex()}
                  for f in record["fields"] if f["size"] == 4]
        definitions.append({"key":"%08x" % record["key"],"source_names":names,"textures":linked,"fields":fields})
    manifest = {"source":str(source),"source_sha256":hashlib.sha256(source.read_bytes()).hexdigest(),
                "status":"Typed original definition-to-texture links; complete emitter semantics not decoded.",
                "textures":textures,"definitions":definitions}
    (output/"catalog.json").write_text(json.dumps(manifest,indent=2)+"\n")
    for entry in definitions:
        print(entry["source_names"][0].replace("\\","/").split("/")[-1],[(key,textures[key]["name"]) for key in entry["textures"]])
    print("Recovered",len(textures),"textures from",len(definitions),"definitions")


if __name__ == "__main__": main()
