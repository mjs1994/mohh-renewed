"""Recover original static flag geometry/materials through bounded ELF + RTC links."""
from pathlib import Path
import contextlib
import hashlib
import io
import json
import re
import struct
from export_verified_skies import decode_model
from str_assets import Stream
from recover_cpt import write_glb
from recover_roster import decode_image

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR\data\2\2_285\level_a.str')
NAMES = {'CTF_BlueFlag': 'ctf_blue', 'CTF_RedFlag': 'ctf_red',
         'flag_allied': 'allied_small', 'flag_axis': 'axis_small'}


def main():
    stream = Stream(SOURCE)
    rtc_record = next(r for r in stream.records if r['type'] == 0x4C8FA6D7)
    rtc = stream.blob(rtc_record)
    symbols = {}
    for index in range(struct.unpack_from('<I', rtc, 16)[0]):
        key, offset, size = struct.unpack_from('<3I', rtc, 24 + index * 12)
        if offset + size > len(rtc):
            raise ValueError('RTC symbol bounds invalid')
        symbols[key] = rtc[offset:offset + size]
    selected = {}
    for resource in stream.records:
        blob = stream.blob(resource)
        if resource['type'] != 0x42161ECC or not blob:
            continue
        first_key = struct.unpack_from('<I', blob, 0x38)[0]
        names = re.findall(rb'__Model:::([A-Za-z0-9_]+)_Art_0\0', symbols.get(first_key, b''))
        if not names or names[0].decode() not in NAMES:
            continue
        name = names[0].decode()
        if name in selected or struct.unpack_from('<2I', blob) != (20, len(blob)):
            raise ValueError('Duplicate flag or invalid resource size')
        draws, parts = [], []
        for index, table in enumerate((0x14, 0x1C)):
            offset, size = struct.unpack_from('<2I', blob, table)
            if not offset and not size:
                continue
            if offset < 0x100 or offset + size > len(blob):
                raise ValueError('Flag model bounds invalid')
            key = struct.unpack_from('<I', blob, 0x38 + index * 4)[0]
            decoded = decode_model(blob[offset:offset + size], symbols[key])
            for draw in decoded:
                draw['material'] += '__FlagPart_' + str(index)
                draws.append(draw)
            parts.append({'symbol_key': key, 'offset': offset, 'size': size,
                          'sha256': hashlib.sha256(blob[offset:offset + size]).hexdigest(),
                          'rtc_sha256': hashlib.sha256(symbols[key]).hexdigest()})
        selected[name] = (resource, draws, parts)
    if set(selected) != set(NAMES):
        raise ValueError('Did not recover all four named flags')
    texture_blob = next(stream.blob(r) for r in stream.records if r['type'] == 0xEE14BFD7)
    texture_count = struct.unpack_from('<I', texture_blob, 4)[0]
    needed = {d['texture'] for _, ds, _ in selected.values() for d in ds if d['texture']}
    folder = ROOT / 'logs/flag_source_textures'
    folder.mkdir(parents=True, exist_ok=True)
    textures = []
    for offset in struct.unpack_from('<' + str(texture_count) + 'I', texture_blob, 8):
        size = struct.unpack_from('<I', texture_blob, offset + 4)[0]
        image = texture_blob[offset:offset + size]
        tag = image[16:20].decode('ascii')
        if tag in needed:
            filename = 'texture_' + tag.encode().hex() + '.png'
            decode_image(image, folder / filename)
            textures.append({'tag': tag, 'png': filename,
                             'source_sha256': hashlib.sha256(image).hexdigest()})
    if {t['tag'] for t in textures} != needed:
        raise ValueError('Unresolved original flag texture')
    (folder / 'manifest.json').write_text(json.dumps(textures, indent=2))
    output = ROOT / 'assets/objectives/original_flags'
    output.mkdir(parents=True, exist_ok=True)
    catalog = {'source': str(SOURCE), 'source_sha256': hashlib.sha256(stream.data).hexdigest(),
               'scope': 'Original static flag models; animation and map placements not recovered',
               'models': {}, 'textures': textures}
    for name, (resource, draws, parts) in selected.items():
        path = output / (NAMES[name] + '.glb')
        with contextlib.redirect_stdout(io.StringIO()):
            write_glb(draws, folder, path)
        points = [v['position'] for d in draws for v in d['vertices']]
        entry = {'path': 'res://' + path.relative_to(ROOT).as_posix(), 'model': name,
                 'resource_key': resource['key'], 'resource_type': hex(resource['type']),
                 'resource_offset': resource['offset'], 'parts': parts, 'draws': len(draws),
                 'resource_sha256': hashlib.sha256(stream.blob(resource)).hexdigest(),
                 'triangles': sum(len(d['faces']) for d in draws),
                 'textures': sorted({d['texture'] for d in draws}),
                 'bounds': [[min(p[i] for p in points) for i in range(3)],
                            [max(p[i] for p in points) for i in range(3)]],
                 'output_sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
        catalog['models'][NAMES[name]] = entry
        print(name, entry['triangles'], 'triangles', entry['textures'], entry['bounds'])
    # Prove these are shared source assets before using them across MOHH1 maps.
    catalog['map_verification'] = []
    expected_models = {e['resource_key']: e['resource_sha256'] for e in catalog['models'].values()}
    expected_textures = {e['tag']: e['source_sha256'] for e in textures}
    for map_id in sorted(json.loads((ROOT / 'assets/map_foliage_catalog.json').read_text())['maps']):
        source = SOURCE.parent.parent / map_id / 'level_a.str'
        other = Stream(source)
        actual_models = {r['key']: hashlib.sha256(other.blob(r)).hexdigest() for r in other.records
                         if r['key'] in expected_models and r['type'] == 0x42161ECC}
        other_textures = next(other.blob(r) for r in other.records if r['type'] == 0xEE14BFD7)
        actual_textures = {}
        count = struct.unpack_from('<I', other_textures, 4)[0]
        for offset in struct.unpack_from('<' + str(count) + 'I', other_textures, 8):
            size = struct.unpack_from('<I', other_textures, offset + 4)[0]
            image = other_textures[offset:offset + size]
            tag = image[16:20].decode('ascii')
            if tag in expected_textures:
                if tag in actual_textures:
                    raise ValueError('Ambiguous shared flag texture')
                actual_textures[tag] = hashlib.sha256(image).hexdigest()
        if actual_models != expected_models or actual_textures != expected_textures:
            raise ValueError('Map-specific flag variant requires separate recovery: ' + map_id)
        catalog['map_verification'].append({'map_id': map_id,
                                           'source_sha256': hashlib.sha256(other.data).hexdigest(),
                                           'geometry_matches': True, 'textures_match': True})
    (output / 'catalog.json').write_text(json.dumps(catalog, indent=2))


if __name__ == '__main__':
    main()
