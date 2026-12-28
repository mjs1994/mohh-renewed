"""Make reviewable catalogs and a deduplicated static weapon import folder."""
from pathlib import Path
from collections import defaultdict
import hashlib
import json
import math
import re
import shutil
import struct

ROOT = Path(__file__).resolve().parent
SOURCE = Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR')


def joint_candidates(level):
    data = (SOURCE / 'data' / ('1' if level == '1_101' else '2') / level / 'level_a.str').read_bytes()
    groups = defaultdict(list)
    # Original node records retain their ASCII names, name lengths, hashes,
    # parent indices, and relative name pointers. Keep group association
    # explicit: matching a group to a skinned model needs separate validation.
    for match in re.finditer(rb'(?:character_root|JO_[A-Za-z0-9_]+)\0', data):
        pos = match.start()
        name = match.group()[:-1].decode('ascii')
        if pos < 28 or struct.unpack_from('<I', data, pos - 28)[0] != len(name):
            continue
        crc, parent, unknown, relative_name = struct.unpack_from('<IiII', data, pos - 24)
        base = pos - relative_name
        if not 0 <= base < pos:
            continue
        vector_pos = (match.end() + 3) & ~3
        if data[vector_pos:vector_pos + 4] != bytes.fromhex('df 93 11 76'):
            continue
        translation = list(struct.unpack_from('<3f', data, vector_pos + 4))
        matrix = list(struct.unpack_from('<16f', data, vector_pos + 16))
        if not all(math.isfinite(x) for x in translation + matrix):
            continue
        groups[base].append({'name': name, 'crc': f'{crc:08x}', 'parent_index': parent, 'source_name_offset': pos, 'translation': translation, 'following_matrix': matrix})
    result = []
    for base, nodes in sorted(groups.items()):
        valid = all(-1 <= n['parent_index'] < len(nodes) for n in nodes)
        result.append({'source_group_base': base, 'status': 'candidate joint group; model association not established', 'parent_indices_in_range': valid, 'nodes': nodes})
    return result


def animation_catalog(level, joint_names):
    folder = ROOT / 'extracted/animation_banks' / level
    data = (folder / 'source_anim.bnk').read_bytes()
    records = json.loads((folder / 'manifest.json').read_text())
    catalog = []
    for item in records:
        off = item['offset']
        magic, unused, duration, time_pointer, joint_pointer, count = struct.unpack_from('<IIfIII', data, off)
        if magic != 0x4FA41874 or not math.isfinite(duration) or not 0 <= duration < 3600:
            raise ValueError('Animation header failed validation')
        if off + 24 + count * 8 > len(data) or joint_pointer + 8 + count * 4 > len(data):
            raise ValueError('Animation pointers exceed full bank')
        if struct.unpack_from('<2I', data, joint_pointer) != (0x7C3E2E80, count):
            raise ValueError('Joint hash table failed validation')
        ids = struct.unpack_from('<' + str(count) + 'I', data, joint_pointer + 8)
        channels = []
        for i, crc in enumerate(ids):
            rotation, translation = struct.unpack_from('<2I', data, off + 24 + i * 8)
            if rotation + 4 > len(data) or translation + 4 > len(data):
                raise ValueError('Channel pointer exceeds full bank')
            channels.append({'joint_crc': f'{crc:08x}', 'candidate_name': joint_names.get(f'{crc:08x}'), 'rotation_offset': rotation, 'translation_offset': translation, 'rotation_type': f'{struct.unpack_from("<I", data, rotation)[0]:08x}', 'translation_type': f'{struct.unpack_from("<I", data, translation)[0]:08x}'})
        catalog.append({'names': item['names'], 'duration_seconds': duration, 'joint_count': count, 'bank_offset': off, 'raw_file': item['file'], 'time_table_offset': time_pointer, 'channels': channels})
    (folder / 'channel_catalog.json').write_text(json.dumps(catalog, indent=2), encoding='utf8')
    return {'records': len(catalog), 'source_sha256': hashlib.sha256(data).hexdigest(), 'named_channels': sum(c['candidate_name'] is not None for r in catalog for c in r['channels'])}


def main():
    skeletons = {level: joint_candidates(level) for level in ('1_101', '2_115')}
    (ROOT / 'extracted/joint_candidates.json').write_text(json.dumps(skeletons, indent=2), encoding='utf8')
    aliases = defaultdict(set)
    for groups in skeletons.values():
        for group in groups:
            for node in group['nodes']:
                aliases[node['crc']].add(node['name'])
    names = {crc: next(iter(options)) for crc, options in aliases.items() if len(options) == 1}
    banks = {level: animation_catalog(level, names) for level in ('1_101', '2_115')}
    report = json.loads((ROOT / 'converted/manifest.json').read_text())
    by_name = defaultdict(list)
    for item in report:
        if item.get('kind') == 'weapons':
            by_name[item['model']].append(item)
    ready = ROOT / 'ready_to_import/weapons'
    ready.mkdir(parents=True, exist_ok=True)
    weapons = []
    for name, options in sorted(by_name.items()):
        chosen = min(options, key=lambda x: len(x.get('missing_or_ambiguous_textures', [])))
        source = ROOT / chosen['output']
        target = ready / name.removesuffix('.mesh')
        target.mkdir(exist_ok=True)
        for f in source.iterdir():
            if f.is_file() and f.suffix in ('.obj', '.mtl', '.png', '.json'):
                shutil.copyfile(f, target / f.name)
        weapons.append({**chosen, 'output': str(target.relative_to(ROOT))})
    (ready / 'manifest.json').write_text(json.dumps(weapons, indent=2), encoding='utf8')
    summary = {'weapon_models': len(weapons), 'weapon_models_with_all_texture_tags_resolved': sum(not w.get('missing_or_ambiguous_textures') for w in weapons), 'model_exports_including_duplicates_and_lods': len(report), 'shared_arm_variants': sum(r.get('level') == 'shared' and r.get('kind') == 'arms' for r in report), 'animation_banks': banks, 'joint_candidate_groups': {level: len(groups) for level, groups in skeletons.items()}}
    (ROOT / 'recovery_summary.json').write_text(json.dumps(summary, indent=2), encoding='utf8')
    print(json.dumps(summary, indent=2))


if __name__ == '__main__':
    main()
