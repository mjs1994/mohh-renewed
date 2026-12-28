"""Recover each map's own sky geometry, colours and UVs; exclude Holland Bridge.

Reads bounded model entries in the sky resource instead of treating all embedded
ELFs as one model. Supports leading GE commands and float-position packets.
"""
from pathlib import Path
import collections
import hashlib
import json
import re
import struct
import sys
import contextlib
import io
from cpt_static_decoder import decode_group  # research module path
from str_assets import Stream
from recover_cpt import attributes, texture_for_program, write_glb
from recover_roster import decode_image
from eagl_models import Elf

ROOT = Path(__file__).resolve().parents[1]
SKIP = {'2_285', '2_286'}


def decode_model(blob, symbols):
    if blob[:4] != b'\x7fELF':
        raise ValueError('Sky model entry is not ELF')
    elf = Elf(blob + symbols)
    data = elf.data
    identity = struct.pack('<16f', 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
    models = [m.start() - 12 for m in re.finditer(re.escape(identity), data)]
    if len(models) != 1:
        raise ValueError('Ambiguous model quantization transform')
    model = models[0]
    scale = struct.unpack_from('<3f', data, model + 0x4C)
    translate = struct.unpack_from('<3f', data, model + 0x5C)
    draws = []
    for header in range(0, len(data) - 28, 4):
        stride, vtype, size = struct.unpack_from('<3I', data, header)
        if not 4 <= stride <= 64 or not 4 <= size <= 4096 or size % 4:
            continue
        start = header + 12
        if start + size > len(data):
            continue
        commands = struct.unpack_from('<' + str(size // 4) + 'I', data, start)
        if 0x12000000 | vtype not in commands[:4] or commands[-1] != 0x0B000000:
            continue
        attrs, expected = attributes(vtype)
        if stride != expected or vtype & 0x1800:
            raise ValueError('Unsupported sky vertex layout')
        primitives = [(word >> 16 & 7 if word >> 24 == 4 else -1, word & 65535)
                      for word in commands if word >> 24 in (4, 7)]
        count = sum(n for _, n in primitives)
        if start + size + count * stride > len(data):
            raise ValueError('Sky vertex buffer exceeds model entry')
        vertices = []
        for index in range(count):
            at = start + size + index * stride
            vertex = {}
            for name, (offset, fmt, n, kind) in attrs.items():
                values = list(struct.unpack_from('<' + str(n) + fmt, data, at + offset))
                if name == 'position':
                    if kind != 3:
                        divisor = 128 if kind == 1 else 32768
                        values = [values[j] / divisor * scale[j] + translate[j] for j in range(3)]
                    values = [values[0], values[2], -values[1]]
                elif name == 'uv' and kind != 3:
                    values = [x / (128 if kind == 1 else 32768) * 64 - 32 for x in values]
                elif name == 'color':
                    value = values[0]
                    if kind == 4:
                        values = [(value & 31) / 31, ((value >> 5) & 63) / 63, ((value >> 11) & 31) / 31, 1]
                    elif kind == 5:
                        values = [((value >> (5 * j)) & 31) / 31 for j in range(3)] + [(value >> 15) & 1]
                    elif kind == 6:
                        values = [((value >> (4 * j)) & 15) / 15 for j in range(4)]
                    elif kind == 7:
                        values = [((value >> (8 * j)) & 255) / 255 for j in range(4)]
                    else:
                        raise ValueError('Unsupported sky vertex colour')
                vertex[name] = values
            vertices.append(vertex)
        faces, first = [], 0
        for mode, n in primitives:
            if mode == -1:
                pass
            elif mode == 4:
                faces.extend(([first + i + 1, first + i, first + i + 2] if i & 1
                              else [first + i, first + i + 1, first + i + 2]) for i in range(n - 2))
            elif mode == 3 and n % 3 == 0:
                faces.extend([first + i, first + i + 1, first + i + 2] for i in range(0, n, 3))
            else:
                raise ValueError('Unsupported sky primitive')
            first += n
        shader_refs = [offset for offset, relocation in elf.relocations.items()
                       if relocation['symbol']['section'] == elf.data_index and
                       struct.unpack_from('<I', data, offset)[0] + relocation['symbol']['value'] == start]
        bindings = []
        for reference in shader_refs:
            function = elf.relocations.get(reference - 4, {}).get('symbol', {}).get('name', '')
            if not function:
                continue
            upcoming_functions = [offset for offset, relocation in elf.relocations.items()
                                  if reference < offset and (relocation['symbol']['name'].startswith('Moh_Msh_')
                                                           or relocation['symbol']['name'] == 'Gouraud')]
            end = min([reference + 0x60] + upcoming_functions)
            names = [relocation['symbol']['name'] for offset, relocation in elf.relocations.items()
                     if reference < offset < end]
            tars = [name for name in names if 'TAR:::' in name]
            if len(set(tars)) > 1:
                raise ValueError('Ambiguous sky shader texture binding')
            tar = tars[0] if tars else ''
            tag_match = re.search(r';1=([^,;]+)', tar)
            tag = tag_match.group(1) if tag_match else None
            states = [name for name in names if 'GeoPrimState:::' in name]
            state = states[0] if states else ''
            properties = dict(re.findall(r'(\d+)=([^;]+)', state))
            glow = properties.get('26') == '51' and properties.get('27') == '53'
            bindings.append((tag, function, glow, state))
        if not bindings or len(set(bindings)) != 1:
            raise ValueError('Unresolved sky shader relocation')
        tag, function, glow, state = bindings[0]
        draws.append({'vertices': vertices, 'faces': faces, 'texture': tag,
                      'material': (tag or 'VertexColor') + '__' + function + ('__Glow' if glow else ''),
                      'source_state': state})
    if not draws:
        raise ValueError('No sky programs decoded')
    points = [v['position'] for d in draws for v in d['vertices']]
    source_min = struct.unpack_from('<3f', data, model + 0x6C)
    source_max = struct.unpack_from('<3f', data, model + 0x7C)
    expected = [source_min[0], source_min[2], -source_max[1], source_max[0], source_max[2], -source_min[1]]
    actual = [min(p[j] for p in points) for j in range(3)] + [max(p[j] for p in points) for j in range(3)]
    error = max(abs(a - b) for a, b in zip(actual, expected))
    if error > max(0.05, max(scale) / 32768 * 2):
        raise ValueError('Decoded sky disagrees with original model bounds: ' + str(error))
    return draws


def recover(map_id):
    h2 = map_id.startswith('h2_')
    source_id = map_id[3:] if h2 else map_id
    game = 'MOH_HEROES_2' if h2 else 'MOH_HEROES'
    source = Path('D:/Emulation/PSP') / game / 'PSP_GAME/USRDIR/data' / source_id[0] / source_id / 'level_a.str'
    stream = Stream(source)
    record = next(r for r in stream.records if r['type'] == 0x9A5872D8)
    blob = stream.blob(record)
    rtc = next(stream.blob(r) for r in stream.records if r['type'] == 0x4C8FA6D7)
    rtc_count = struct.unpack_from('<I', rtc, 16)[0]
    symbols = {}
    for index in range(rtc_count):
        key, offset, size = struct.unpack_from('<3I', rtc, 24 + index * 12)
        symbols[key] = rtc[offset:offset + size]
    if struct.unpack_from('<2I', blob) != (20, len(blob)):
        raise ValueError('Unexpected sky resource header')
    draws, entries = [], []
    for model_index, table in enumerate((0x14, 0x1C)):
        offset, size = struct.unpack_from('<2I', blob, table)
        if not offset and not size:
            continue
        if offset < 0x100 or offset + size > len(blob):
            raise ValueError('Sky model entry out of bounds')
        symbol_key = struct.unpack_from('<I', blob, 0x38 + model_index * 4)[0]
        decoded = decode_model(blob[offset:offset + size], symbols[symbol_key])
        for draw in decoded:
            # Keep source layers and draw order distinct even when they share
            # the same texture/shader. Merging them loses sky compositing order.
            draw['material'] += '__SkyOrder_' + str(len(draws))
            draws.append(draw)
        entries.append({'offset': offset, 'size': size, 'draws': len(decoded),
                        'sha256': hashlib.sha256(blob[offset:offset + size]).hexdigest()})
    texture_blob = next(stream.blob(r) for r in stream.records if r['type'] == 0xEE14BFD7)
    count = struct.unpack_from('<I', texture_blob, 4)[0]
    offsets = struct.unpack_from('<' + str(count) + 'I', texture_blob, 8)
    needed = {d['texture'] for d in draws if d['texture'] is not None}
    folder = ROOT / 'logs/sky_sources' / map_id
    folder.mkdir(parents=True, exist_ok=True)
    textures = []
    for offset in offsets:
        size = struct.unpack_from('<I', texture_blob, offset + 4)[0]
        image = texture_blob[offset:offset + size]
        tag = image[16:20].decode('ascii')
        if tag not in needed:
            continue
        filename = 'texture_' + tag.encode().hex() + '.png'
        decode_image(image, folder / filename)
        textures.append({'tag': tag, 'png': filename})
    if needed != {t['tag'] for t in textures}:
        raise ValueError('Sky texture dictionary does not resolve every tag')
    (folder / 'manifest.json').write_text(json.dumps(textures, indent=2))
    output = ROOT / 'assets/maps' / map_id / 'sky_verified.glb'
    with contextlib.redirect_stdout(io.StringIO()):
        write_glb(draws, folder, output)
    raw = output.read_bytes()
    json_size = struct.unpack_from('<I', raw, 12)[0]
    scene = json.loads(raw[20:20 + json_size])
    # RTC filter field 23=4 corresponds to linear sampling in the source GE
    # lists (min/mag 0x101), not the generic writer's forced nearest sampler.
    for sampler in scene['samplers']:
        sampler['magFilter'] = 9729
        sampler['minFilter'] = 9729
    encoded = json.dumps(scene, separators=(',', ':')).encode()
    encoded += b' ' * (-len(encoded) % 4)
    rest = raw[20 + json_size:]
    output.write_bytes(struct.pack('<3I', 0x46546C67, 2, 20 + len(encoded) + len(rest)) +
                       struct.pack('<2I', len(encoded), 0x4E4F534A) + encoded + rest)
    return {'map_id': map_id, 'source': str(source), 'source_sha256': hashlib.sha256(stream.data).hexdigest(),
            'record_key': record['key'], 'record_offset': record['offset'], 'models': entries,
            'draws': len(draws), 'triangles': sum(len(d['faces']) for d in draws), 'textures': sorted(needed),
            'max_radius': max(sum(x * x for x in v['position']) ** 0.5 for d in draws for v in d['vertices']),
            'output_sha256': hashlib.sha256(output.read_bytes()).hexdigest(),
            'material_states': {d['material']: d['source_state'] for d in draws},
            'render_limit': 'Glow additive mapping and soft alpha render policy require matched PSP validation; original model/material bindings are explicit RTC relocations',
            'policy': 'Own bounded source models; original positions/UVs/vertex colours; no shell substitution or panorama remap'}


def main():
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true', help='Activate verified source meshes in map metadata')
    parser.add_argument('--include-holland', action='store_true', help='Also recover both Holland skies when requested')
    args = parser.parse_args()
    report = []
    for directory in sorted((ROOT / 'assets/maps').iterdir()):
        if not directory.is_dir() or (directory.name in SKIP and not args.include_holland):
            continue
        try:
            row = recover(directory.name)
            if args.apply:
                path = directory / 'map.json'
                metadata = json.loads(path.read_text())
                profile = metadata.setdefault('sky_profile', {})
                profile['type'] = 'original_mesh'
                profile['mesh'] = 'res://assets/maps/' + directory.name + '/sky_verified.glb'
                profile.pop('panorama', None)
                if 'sky_source' in metadata and 'sky_source_legacy' not in metadata:
                    metadata['sky_source_legacy'] = metadata.pop('sky_source')
                metadata['sky_source_verified'] = row
                path.write_text(json.dumps(metadata, indent=2) + '\n')
            print(directory.name, row['draws'], 'draws', row['textures'], flush=True)
        except Exception as error:
            row = {'map_id': directory.name, 'error': str(error)}
            print(directory.name, 'ERROR', error, flush=True)
        report.append(row)
    (ROOT / 'logs/sky_source_audit.json').write_text(json.dumps(report, indent=2))
    if any('error' in row for row in report):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
