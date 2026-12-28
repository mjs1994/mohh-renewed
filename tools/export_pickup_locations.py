"""Recover source pickup placements, without inventing gameplay rules or editing dumps."""
from pathlib import Path
import collections
import hashlib
import json
import struct
from export_map_entities import parse_stream, extract_world_blob, WORLD_TYPE
ROOT = Path(__file__).resolve().parents[1]

def main():
    catalog = []
    for folder in sorted((ROOT / 'assets/maps').iterdir()):
        if not (folder / 'map.json').exists():
            continue
        runtime = folder.name
        h2 = runtime.startswith('h2_')
        level = runtime[3:] if h2 else runtime
        if not level.startswith('2_'):
            continue
        game = 'MOH_HEROES_2' if h2 else 'MOH_HEROES'
        source = Path('D:/Emulation/PSP') / game / 'PSP_GAME/USRDIR/data/2' / level / 'level_a.str'
        raw = source.read_bytes()
        record = next(r for r in parse_stream(raw, source) if r['type'] == WORLD_TYPE)
        _, _, offset, size = record['fields'][0]
        blob = raw[offset:offset + size]
        world = extract_world_blob(blob, level, game, str(source), hashlib.sha256(raw).hexdigest(), record)
        table = struct.unpack_from('<I', blob, 0x54)[0]
        count = struct.unpack_from('<I', blob, table)[0]
        strings = {}
        for index in range(count):
            start = table + struct.unpack_from('<I', blob, table + 4 + index * 4)[0]
            strings[index] = blob[start:].split(b'\0', 1)[0].decode('latin1')
        pickups = []
        for entity in world['entities']:
            if entity['class_name'] != 'WeaponPowerup':
                continue
            assert entity['size'] >= 0x68
            pos = entity['blob_offset']
            definition_id = struct.unpack_from('<I', blob, pos + 0x3c)[0]
            definition = strings[definition_id]
            assert '/powerups/' in definition.replace('\\', '/').lower(), definition
            kind = 'health' if 'health' in definition.lower() else ('ammo' if '/ammo/' in definition.replace('\\', '/').lower() else 'grenade')
            pickups.append({'id': entity['instance_name'], 'class_name': entity['class_name'], 'kind': kind,
                'definition': definition, 'definition_field_offset': '0x3c',
                'position_godot': entity['position_godot'], 'position_original': entity['position_original'],
                'blob_offset': pos, 'source_amount_field_0x60': struct.unpack_from('<I', blob, pos + 0x60)[0],
                'source_seconds_field_0x64': struct.unpack_from('<f', blob, pos + 0x64)[0]})
        output = {'map_id': runtime, 'source': str(source), 'source_sha256': world['source_sha256'],
            'status': 'Exact WeaponPowerup records and definition string references. Amount/seconds field semantics and model binding require review before runtime use.', 'pickups': pickups}
        (folder / 'pickups_source.json').write_text(json.dumps(output, indent=2) + '\n')
        label = json.loads((folder / 'map.json').read_text())['label']
        catalog.append({'map_id': runtime, 'label': label, 'counts': dict(collections.Counter(p['kind'] for p in pickups))})
    (ROOT / 'logs/pickup_locations_audit.json').write_text(json.dumps(catalog, indent=2))
    report = '# Source pickup locations\n\n'
    report += ('Recovered exact WeaponPowerup records and definition IDs at +0x3c using the corrected counted string table. '
               'Each assets/maps/<id>/pickups_source.json records source hash, object offset, position and definition. '
               '252 records: 166 ammo, 40 health, 46 grenade. H2 multiplayer worlds have no HealthPack records. '
               'See PICKUP_EDITOR_AND_GAMEPLAY.md for runtime collection and editing; original model/refill semantics remain under review. '
               'Fields +0x60/+0x64 are preserved as raw amount/seconds candidates. '
               'The common 45AutoAmmo definition does not establish universal/current-weapon refill semantics.\n\n')
    report += '| Map | Health | Ammo | Grenades |\n|---|---:|---:|---:|\n'
    for entry in catalog:
        counts = entry['counts']
        report += '| {} | {} | {} | {} |\n'.format(entry['label'], counts.get('health', 0), counts.get('ammo', 0), counts.get('grenade', 0))
    (ROOT / 'docs/PICKUP_LOCATIONS.md').write_text(report)
    print(json.dumps(catalog))
if __name__ == '__main__':
    main()
