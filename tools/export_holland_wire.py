"""Restore source barbed-wire and lamp panes without replacing edited assets."""
from pathlib import Path
import hashlib
import json
import struct
from cpt_static_decoder import decode_group
from recover_cpt import write_glb

ROOT = Path(__file__).resolve().parents[1]
RESEARCH = ROOT.parent / 'moh-heroes-research'

def main():
    draws, sources = [], []
    for path in sorted((RESEARCH / 'extracted/map_2_285').rglob('*.cpt')):
        data = path.read_bytes()
        count = struct.unpack_from('<I', data, 0x64)[0]
        for i in range(1, count):
            origin = struct.unpack_from('<I', data, 0x68 + i * 8)[0]
            if not origin:
                continue
            for draw in decode_group(path, origin):
                if draw['texture'] not in ['dl7v', 'zvJE', 'X6pN']:
                    continue
                if draw['alpha_test'] != 0xff1006:
                    raise ValueError('Unexpected wire alpha state')
                draws.append(draw)
        sources.append({'path': str(path.relative_to(RESEARCH)), 'sha256': hashlib.sha256(data).hexdigest()})
    output = ROOT / 'assets/maps/2_285/recovered_wire.glb'
    write_glb(draws, RESEARCH / 'extracted/map_textures/2_285', output)
    raw = output.read_bytes()
    size = struct.unpack_from('<I', raw, 12)[0]
    doc = json.loads(raw[20:20+size])
    for material in doc['materials']:
        if material['name'] == 'X6pN':
            material['alphaMode'] = 'BLEND'
            material['name'] += '__GE_BLEND_16'
        else:
            material['alphaMode'] = 'MASK'
            material['alphaCutoff'] = 16.5 / 255.0
    encoded = json.dumps(doc, separators=(',', ':')).encode()
    encoded += b' ' * (-len(encoded) % 4)
    tail = raw[20+size:]
    output.write_bytes(struct.pack('<5I', 0x46546c67, 2, 20+len(encoded)+len(tail), len(encoded), 0x4e4f534a) + encoded + tail)
    report = {'draws': len(draws), 'triangles': sum(len(d['faces']) for d in draws), 'sources': sources,
              'sha256': hashlib.sha256(output.read_bytes()).hexdigest()}
    report['targets'] = {}
    for tag in ['dl7v', 'X6pN']:
        draw = next(d for d in draws if d['texture'] == tag)
        report['targets'][tag] = [(min(v['position'][i] for v in draw['vertices']) + max(v['position'][i] for v in draw['vertices'])) / 2 for i in range(3)]
    output.with_suffix('.sources.json').write_text(json.dumps(report, indent=2))
    print('Recovered wire:', report['draws'], 'draws,', report['triangles'], 'triangles')

if __name__ == '__main__':
    main()
