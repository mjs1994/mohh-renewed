"""Use explicit GE CLUTFORMAT, not ambiguous SHPM header flags, for world palettes."""
from pathlib import Path
import collections
import hashlib
import json
import struct
import sys
from mohh2.export_cpt_scenery import decode_cpt

sys.path.insert(0, str(Path(__file__).resolve().parent / 'mohh2'))
from eagl_models import decode_texture
ROOT = Path(__file__).resolve().parents[1]

def main():
    reports = []
    for level in ['2_181', '2_281', '2_381', '2_481', '2_581', '2_681']:
        folder = ROOT / 'assets/mohh2/maps' / level
        formats = collections.defaultdict(set)
        catalog = json.loads((folder / 'tbp_catalog.json').read_text())
        for path in (folder / 'resources').rglob('*.cpt'):
            for draw in decode_cpt(path, tbp_map=catalog):
                state = draw['render_state']
                if '0xc5' in state:
                    formats[draw['tag']].add(state['0xc5'] & 3)
        source = Path('D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data/2') / level / 'level_a.str'
        data = source.read_bytes()
        texture_dir = ROOT / 'assets/mohh2/textures' / level
        manifest = json.loads((texture_dir / 'manifest.json').read_text())
        repaired = []
        for entry in manifest:
            tag = entry['tag']
            if tag not in formats or len(formats[tag]) != 1 or not entry.get('clean_tag'):
                continue
            offset = entry['offset']
            image_size = struct.unpack_from('<I', data, offset)[0] >> 8
            if data[offset + image_size] != 0x3a:
                continue
            hardware_format = next(iter(formats[tag]))
            if hardware_format not in (0, 1, 2):
                raise ValueError('16-bit source palette used with unsupported GE format')
            payload = data[offset:offset + entry['size']]
            wrapped = b'SHPM' + struct.pack('<II4s4sI8s', 32 + len(payload), 1, b'G359', tag.encode('latin1'), 32, b'00000000') + payload
            output = texture_dir / entry['file']
            before = hashlib.sha256(output.read_bytes()).hexdigest()
            decode_texture(wrapped, output, palette_format=hardware_format)
            after = hashlib.sha256(output.read_bytes()).hexdigest()
            entry['ge_palette_format'] = hardware_format
            repaired.append({'tag': tag, 'ge_format': hardware_format, 'changed': before != after, 'png_sha256': after})
        (texture_dir / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
        (folder / 'palette_formats.json').write_text(json.dumps({tag: next(iter(values)) for tag, values in formats.items() if len(values) == 1}, indent=2) + '\n')
        reports.append({'level': level, 'source_sha256': hashlib.sha256(data).hexdigest(), 'palettes': repaired})
        print(level, repaired, flush=True)
    (ROOT / 'logs/h2_palette_repair.json').write_text(json.dumps(reports, indent=2))

if __name__ == '__main__':
    main()
