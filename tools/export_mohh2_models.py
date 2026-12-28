"""Export unique supported MOHH2 EAGL models, textures, and skin metadata.

Outputs static OBJ/MTL models plus original joint-index/weight sidecars. The
mesh decoder is vendored under tools/mohh2/ from the Heroes 1 research tools;
every reused format is validated against this Heroes 2 source before export.
"""
from pathlib import Path
import argparse
import hashlib
import json
import re
import struct
import sys

LIB = Path(__file__).resolve().parent / 'mohh2'
sys.path.insert(0, str(LIB))
import eagl_models
import moh_assets

TEXTURE_OVERRIDES_1_101 = {
    'DE_MP40_CM': '0014bcf0_DE_M.png',
    'DE_MG42_CM': '0040e078_DE_M.png',
    'US_THOMPSON_CM': '001138d8_US_T.png',
    'US_M1911A1_PISTOL_CM': '0041f168_US_M.png',
    'US_FRAGGRENADE_CM': '001818ec_US_F.png',
    'AXISROOKIE_BODY': '001d0168_AXIS.png',
    'AXISROOKIE_HELMET': '001bd9fc_AXIS.png',
    'RANGERS5TH_BODY': '00085960_RANG.png',
    'RANGERS5TH_HELMET': '001baf5c_RANG.png',
}

# Texture overrides for levels where the first-4-char SHPM prefix is ambiguous (multiple
# SHPM blobs share the same 4-char tag). Resolved by inspecting SHPM image dimensions
# (largest = highest-LOD colour map) and cross-checking TAR symbol material names.
TEXTURE_OVERRIDES_1_201 = {
    'US_M12SHOTGUN_CM': '0018ae58_US_M.png',  # 256x256; other candidate identical dims
}

TEXTURE_OVERRIDES_1_202 = {
    'ARTILLERY_GUN_CM': '0012fdf0_ARTI.png',   # 256x256 (larger) vs 64x64 detail map
    'AXISREGULAR_BODY':   '0019e2ac_AXIS.png',  # 128x128 (LOD0 body atlas)
    'AXISREGULAR_HELMET': '0019e2ac_AXIS.png',  # same atlas as body in H2
}

TEXTURE_OVERRIDES_1_301 = {
    'AXISELITE_BODY':   '0031a40c_AXIS.png',   # 128x128 (largest unique)
    'AXISELITE_HELMET': '0031a40c_AXIS.png',   # same atlas
    'US_M1_BAZOOKA_CM': '000d6f54_US_M.png',  # 256x256 (first occurrence / lower offset)
}

TEXTURE_OVERRIDES_2_171 = {
    'DE_STICKGRENADE_CM': '0057a2b4_DE_S.png',  # 256x256 (first occurrence)
    'RANGERS2ND_BODY':    '000f46c0_RANG.png',  # 256x128 largest (LOD0 combined atlas)
    'RANGERS2ND_HELMET':  '000f46c0_RANG.png',  # same atlas as body in H2
    'RANGERS4TH_1200':    '000f46c0_RANG.png',  # LOD naming; largest atlas
    'RANGERS4TH_600_300': '000f46c0_RANG.png',  # mid-LOD refs same atlas
    'RANGERS4TH_HELMET':  '000f46c0_RANG.png',  # same atlas
}

# Merged override lookup: maps level directory name -> override dict
_LEVEL_OVERRIDES = {
    '1_101': TEXTURE_OVERRIDES_1_101,
    '1_201': TEXTURE_OVERRIDES_1_201,
    '1_202': TEXTURE_OVERRIDES_1_202,
    '1_301': TEXTURE_OVERRIDES_1_301,
    '2_171': TEXTURE_OVERRIDES_2_171,
}


def category(name):
    low = name.lower()
    if '_gun_geo' in low or low.startswith('grenade_') or low in ('mortar_geo.mesh', 'artillery_gun_geo.mesh'):
        return 'weapons'
    if 'arms' in low:
        return 'arms'
    if '_lod' in low:
        return 'characters'
    return 'other'


def source_models(data):
    for match in re.finditer(b'\x7fELF\x01\x01\x01', data):
        offset = match.start()
        try:
            elf = eagl_models.Elf(data[offset:])
            models = elf.symbols_with('__Model:::')
            if len(models) != 1:
                continue
            model = models[0]
            parts, _metadata = eagl_models.mesh_parts(elf, model)
            name = model['name'].split(':::')[-1]
            payload = data[offset:offset + elf.size]
            yield {
                'name': name,
                'offset': offset,
                'size': elf.size,
                'sha256': hashlib.sha256(payload).hexdigest(),
                'payload': payload,
                'texture_tags': sorted(set(p['texture_tag'] for p in parts if p['texture_tag'])),
            }
        except (ValueError, IndexError, KeyError, struct.error):
            continue


def decode_needed_textures(data, needed, output, level, overrides):
    candidates = {}
    prefixes = {tag[:4] for tag in needed}
    for match in re.finditer(b'SHPM', data):
        offset = match.start()
        if offset + 32 > len(data):
            continue
        size = eagl_models.u32(data, offset + 4)
        if not 32 <= size <= 8 * 1024 * 1024 or offset + size > len(data):
            continue
        payload = data[offset:offset + size]
        tag = payload[16:20].decode('ascii', 'replace')
        if tag not in prefixes:
            continue
        filename = f'{offset:08x}_{tag}.png'
        target = output / 'textures' / level / filename
        try:
            info = eagl_models.decode_texture(payload, target)
        except (ValueError, IndexError, struct.error) as error:
            candidates.setdefault(tag, []).append({'file': filename, 'error': str(error)})
            continue
        candidates.setdefault(tag, []).append({'file': filename, **info})

    by_full_tag = {}
    unresolved = {}
    for material_tag in sorted(needed):
        options = candidates.get(material_tag[:4], [])
        override = overrides.get(material_tag)
        if override:
            selected = next((item for item in options if item['file'] == override), None)
            if selected:
                by_full_tag[material_tag] = output / 'textures' / level / selected['file']
                continue
        decoded = [item for item in options if 'error' not in item]
        unique = {item['file']: item for item in decoded}
        if len(unique) == 1:
            by_full_tag[material_tag] = output / 'textures' / level / next(iter(unique))
        elif len(unique) > 1:
            # Auto-pick by largest pixel area (highest-resolution LOD0 colour map).
            # This resolves cases where the same 4-char prefix covers multiple SHPM blobs
            # of different sizes (e.g. 256x256 body atlas vs 64x64 detail/specular map).
            best = max(unique.values(), key=lambda item: item.get('width', 0) * item.get('height', 0))
            by_full_tag[material_tag] = output / 'textures' / level / best['file']
        else:
            unresolved[material_tag] = [item.get('file', item.get('error')) for item in options]
    return by_full_tag, unresolved, candidates


def decode_shared_arm_textures(source, model_name, output):
    """Resolve the two shared first-person arm atlas textures by their bank slots."""
    stem = re.sub(r'(?<=[a-z0-9])(?=[A-Z])', '_', model_name.split('_Arms', 1)[0]).lower()
    archive = source / 'data' / 'shared' / 'arms' / f'{stem}_arms.big'
    if not archive.is_file():
        return {}
    data = archive.read_bytes()
    decoded = {}
    for name, offset, size in moh_assets.big_members(data):
        slot = Path(name).stem.lower()
        if slot not in ('tex0', 'tex1'):
            continue
        payload, _compressed = moh_assets.refpack(data[offset:offset + size])
        target = output / 'textures' / 'shared_arms' / f'{stem}_{slot}.png'
        try:
            info = eagl_models.decode_texture(payload, target)
        except (ValueError, IndexError, struct.error):
            continue
        decoded[slot] = target
    return decoded


def export(source, output):
    source, output = source.resolve(), output.resolve()
    if not source.is_dir():
        raise ValueError(f'Source directory not found: {source}')
    if output == source or source in output.parents or output in source.parents:
        raise ValueError('Source and output must be separate directory trees')
    output.mkdir(parents=True, exist_ok=True)
    seen = set()
    manifest, skipped = [], []
    level_files = sorted((source / 'data').rglob('level_a.str'))
    for stream in level_files:
        level = stream.parent.name
        data = stream.read_bytes()
        models = list(source_models(data))
        unique = []
        for model in models:
            if model['sha256'] in seen:
                continue
            seen.add(model['sha256'])
            unique.append(model)
        if not unique:
            continue
        needed = {tag for model in unique for tag in model['texture_tags'] if len(tag) >= 4}
        overrides = _LEVEL_OVERRIDES.get(level, {})
        lookup, ambiguous, candidates = decode_needed_textures(data, needed, output, level, overrides)
        # Persist candidate-to-material detail so ambiguous four-byte aliases can
        # be resolved later without rescanning or guessing.
        for model in unique:
            if model['name'].endswith('_Arms.mesh'):
                arm_textures = decode_shared_arm_textures(source, model['name'], output)
                for tag in model['texture_tags']:
                    slot = 'tex0' if tag.endswith('_HAND') else ('tex1' if tag.endswith('_ARM') else None)
                    if slot in arm_textures:
                        lookup[tag] = arm_textures[slot]
            folder = output / category(model['name']) / Path(model['name']).stem
            source_folder = output / '_source'
            source_folder.mkdir(parents=True, exist_ok=True)
            raw_obj = source_folder / f"{model['sha256']}.o"
            if not raw_obj.exists():
                raw_obj.write_bytes(model['payload'])
            material_lookup = {tag: lookup[tag] for tag in model['texture_tags'] if tag in lookup}
            try:
                result = eagl_models.export_model(raw_obj, folder, material_lookup)
                result.update({
                    'category': category(model['name']),
                    'source': str(stream.relative_to(source)).replace('\\', '/'),
                    'source_offset': model['offset'],
                    'source_size': model['size'],
                    'source_sha256': model['sha256'],
                    'output': str(folder.relative_to(output)).replace('\\', '/'),
                    'resolved_textures': {tag: str(path.relative_to(output)).replace('\\', '/') for tag, path in material_lookup.items()},
                    'unresolved_textures': {tag: ambiguous.get(tag, []) for tag in model['texture_tags'] if tag not in material_lookup},
                })
                manifest.append(result)
            except (ValueError, IndexError, struct.error) as error:
                skipped.append({'source': str(stream.relative_to(source)), 'name': model['name'], 'offset': model['offset'], 'error': str(error)})
    (output / 'catalog.json').write_text(json.dumps(manifest, indent=2), encoding='utf8')
    (output / 'errors.json').write_text(json.dumps(skipped, indent=2), encoding='utf8')
    return manifest, skipped


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=Path(r'D:\Emulation\PSP\MOH_HEROES_2\PSP_GAME\USRDIR'))
    parser.add_argument('--output', type=Path, default=Path(__file__).resolve().parents[1] / 'assets' / 'mohh2' / 'models')
    args = parser.parse_args()
    manifest, errors = export(args.source, args.output)
    print(f'Exported {len(manifest)} unique EAGL models; {len(errors)} unsupported models.')
    print(json.dumps({kind: sum(item['category'] == kind for item in manifest) for kind in ('weapons', 'characters', 'arms', 'other')}, indent=2))
    print('Unresolved material assignments:', sum(len(item['unresolved_textures']) for item in manifest))


if __name__ == '__main__':
    main()
