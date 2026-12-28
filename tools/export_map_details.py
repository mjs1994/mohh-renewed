"""Restore source lamp glass, wire, cables and railings that the scenery export leaves out.

They sit in the extra geometry groups of each Heroes 1 map. Writes recovered_details.glb
beside the scenery; scenery, collision and the edited Holland files are not touched.
"""
from pathlib import Path
import collections
import hashlib
import json
import struct
from cpt_static_decoder import decode_group
from recover_cpt import write_glb

ROOT = Path(__file__).resolve().parents[1]
RESEARCH = ROOT.parent / 'moh-heroes-research'
PANES = {'xwtn', 'X6pN', 'BQne', 'js0o'}                      # soft alpha: blended
SOLIDS = {'fmQk', 'jr7q', 'dl7v', 'zvJE', 'TpaQ', 'Xo0p', 'v6Oe', 'wSnu', '6poP',   # barbed wire
          'mKOf', 'UpHF',                                    # cables
          'j_S6', 'l06q', 'gI6V', 'Dn3z',                    # lamp brackets and ironwork
          '2yfR', 'Dr41', 'xq9H', 'kw26', '8_AH', '2yN7', 'wAxH', '7Kdv', '0gbd', 'RDen', 'UCTp',  # railings
          '6Qpz', 'rsdQ', 'dmQa', 'rGWl', 'UCQu', 'squH'}    # lattice, chains, bars, girders
ALREADY = {'2_285': {'X6pN', 'dl7v', 'zvJE'}}                 # in recovered_wire.glb


def export_map(map_id):
    wanted = (PANES | SOLIDS) - ALREADY.get(map_id, set())
    key = lambda d: (d['target'], tuple(d['bone']), tuple(d['world']))
    draws = []
    for path in sorted((RESEARCH / 'extracted' / ('map_' + map_id)).rglob('*.cpt')):
        data = path.read_bytes()
        count = struct.unpack_from('<I', data, 0x64)[0]
        existing = {key(d) for d in decode_group(path)}
        for index in range(1, count):
            origin = struct.unpack_from('<I', data, 0x68 + index * 8)[0]
            if not origin:
                continue
            for draw in decode_group(path, origin):
                if key(draw) in existing:
                    continue
                existing.add(key(draw))
                tag = draw['texture']
                if tag not in wanted:
                    continue
                reference = ((draw['alpha_test'] or 0x1006) >> 8) & 255
                draw['material'] = tag + ('__GE_BLEND_%d' % reference if tag in PANES else '__alpha_%d' % reference)
                draws.append(draw)
    output = ROOT / 'assets/maps' / map_id / 'recovered_details.glb'
    if not draws:
        return print(map_id, 'nothing to restore')
    write_glb(draws, RESEARCH / 'extracted/map_textures' / map_id, output)
    raw = output.read_bytes()
    size = struct.unpack_from('<I', raw, 12)[0]
    scene = json.loads(raw[20:20 + size])
    for material in scene['materials']:
        name = material['name']
        if '__GE_BLEND_' in name:
            material['alphaMode'] = 'BLEND'
            material.pop('alphaCutoff', None)
        else:
            material['alphaMode'] = 'MASK'
            material['alphaCutoff'] = (int(name.rsplit('__alpha_', 1)[1]) + 0.5) / 255.0
    encoded = json.dumps(scene, separators=(',', ':')).encode()
    encoded += b' ' * (-len(encoded) % 4)
    rest = raw[20 + size:]
    output.write_bytes(struct.pack('<5I', 0x46546C67, 2, 20 + len(encoded) + len(rest), len(encoded), 0x4E4F534A) + encoded + rest)
    report = {'map_id': map_id, 'draws': len(draws), 'textures': dict(collections.Counter(d['texture'] for d in draws)),
              'sha256': hashlib.sha256(output.read_bytes()).hexdigest()}
    output.with_suffix('.sources.json').write_text(json.dumps(report, indent=2))
    print(map_id, report['draws'], 'draws', report['textures'])


if __name__ == '__main__':
    for folder in sorted((ROOT / 'assets/maps').iterdir()):
        if not folder.name.startswith('h2') and (RESEARCH / 'extracted' / ('map_' + folder.name)).is_dir():
            export_map(folder.name)
