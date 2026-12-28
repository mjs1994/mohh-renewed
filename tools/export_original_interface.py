"""Recover original scope overlays and impact decals from bounded SHPM resources."""
import hashlib, json, struct, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent/'moh-heroes-research'))
from str_assets import Stream
from recover_roster import decode_image

def main():
    source = Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/data/2/2_285/level_a.str')
    stream = Stream(source)
    manifest = {'source':str(source), 'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(), 'textures':[]}
    for resource in stream.records:
        blob = stream.blob(resource)
        if not blob or blob[:4] != b'SHPM' or struct.unpack_from('<I',blob,8)[0] != 1: continue
        tag = blob[16:20].decode('ascii',errors='replace')
        headshot = b'icon_headshot\0' in blob
        if tag not in ['over','RUS_','blg '] and not headshot: continue
        folder = ROOT/'assets/ui/original'/('icons' if headshot else 'scopes' if tag == 'over' else 'impacts')
        folder.mkdir(exist_ok=True)
        output = folder/('icon_headshot.png' if headshot else '%s_%08x.png' % (tag.strip().rstrip('_'),resource['key']))
        decode_image(blob, output)
        at = struct.unpack_from('<I',blob,20)[0]
        manifest['textures'].append({'tag':tag, 'key':resource['key'], 'offset':resource['offset'], 'size':list(struct.unpack_from('<2H',blob,at+4)), 'resource_sha256':hashlib.sha256(blob).hexdigest(), 'path':'res://'+output.relative_to(ROOT).as_posix()})
    (ROOT/'assets/ui/original/interface_recovery.json').write_text(json.dumps(manifest,indent=2))
    print([(item['tag'],item['path']) for item in manifest['textures']])

if __name__ == '__main__': main()
