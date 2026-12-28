"""Recover omitted Holland vegetation groups without replacing scenery/collision."""
from pathlib import Path
import collections
import hashlib
import json
import struct
from cpt_static_decoder import decode_group
from recover_cpt import write_glb

ROOT = Path(__file__).resolve().parents[1]
RESEARCH = ROOT.parent / 'moh-heroes-research'
# geaP and 5LFZ alternate around the perimeter; both are needed for the
# continuous distant treeline (see research reference tree_hb_plane.png).
LEAVES = {'Rbsv', 'Bk~w', 'geaP', '5LFZ', 'kBXr', '745A', 'KBR7', 'MD9h', 'oey1'}


def export_map(map_id='2_285'):
    catalog = json.loads((ROOT / 'assets/map_foliage_catalog.json').read_text())['maps']
    leaves = set(catalog[map_id]['tags'])
    if not leaves:
        print(map_id, 'reviewed: no identified omitted vegetation')
        return
    draws, sources = [], []
    duplicates = 0
    key = lambda d: (d['target'], tuple(d['bone']), tuple(d['world']))
    for path in sorted((RESEARCH / 'extracted' / ('map_' + map_id)).rglob('*.cpt')):
        data = path.read_bytes()
        count = struct.unpack_from('<I', data, 0x64)[0]
        if not 1 <= count <= 8 or 0x68 + count * 8 > len(data):
            raise ValueError('Invalid CPT geometry group table')
        existing = {key(d) for d in decode_group(path)}
        kept = 0
        for index in range(1, count):
            origin = struct.unpack_from('<I', data, 0x68 + index * 8)[0]
            if not origin:
                continue
            if origin < 0x80 or origin + 0x48 >= len(data):
                raise ValueError('Invalid geometry group origin')
            for draw in decode_group(path, origin):
                if key(draw) in existing:
                    duplicates += 1
                    continue
                existing.add(key(draw))
                if draw['texture'] in leaves:
                    alpha = draw['alpha_test']
                    if alpha is None or alpha & 0xFF00FF != 0xFF0006:
                        raise ValueError('Unrecognized vegetation alpha comparison')
                    draw['material'] = draw['texture'] + '__alpha_' + str((alpha >> 8) & 255)
                    draws.append(draw)
                    kept += 1
        sources.append({'source': str(path.relative_to(RESEARCH)),
                        'sha256': hashlib.sha256(data).hexdigest(), 'added_draws': kept})
    if not draws:
        raise ValueError('No omitted vegetation recovered')
    output = ROOT / 'assets/maps' / map_id / 'recovered_foliage.glb'
    write_glb(draws, RESEARCH / 'extracted/map_textures' / map_id, output)
    # Preserve the per-draw cutoffs; some source vegetation uses >185, not >16.
    raw = output.read_bytes()
    size = struct.unpack_from('<I', raw, 12)[0]
    scene = json.loads(raw[20:20 + size])
    for material in scene['materials']:
        reference = int(material['name'].rsplit('__alpha_', 1)[1])
        material['alphaCutoff'] = (reference + 0.5) / 255.0
    metadata = json.dumps(scene, separators=(',', ':')).encode()
    metadata += b' ' * (-len(metadata) % 4)
    rest = raw[20 + size:]
    output.write_bytes(struct.pack('<3I', 0x46546C67, 2, 20 + len(metadata) + len(rest)) +
                       struct.pack('<2I', len(metadata), 0x4E4F534A) + metadata + rest)
    report = {'sources': sources, 'draws': len(draws), 'duplicates_skipped': duplicates,
              'textures': dict(collections.Counter(d['texture'] for d in draws)),
              'map_id': map_id,
              'scope': 'Only visually identified vegetation textures from extra geometry groups; source transforms retained',
              'output_sha256': hashlib.sha256(output.read_bytes()).hexdigest()}
    output.with_suffix('.sources.json').write_text(json.dumps(report, indent=2))
    print(json.dumps({k: v for k, v in report.items() if k != 'sources'}, indent=2))


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--all', action='store_true', help='Export every reviewed MOHH1 map')
    parser.add_argument('--map', default='2_285')
    args = parser.parse_args()
    ids = sorted(json.loads((ROOT / 'assets/map_foliage_catalog.json').read_text())['maps']) if args.all else [args.map]
    for map_id in ids:
        export_map(map_id)
