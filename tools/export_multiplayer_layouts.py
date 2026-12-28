"""Recover all original MOHH1 multiplayer mode worlds, without modifying sources.

game.xml links mode variants through mpaudiopath. Matching named world objects
at identical coordinates independently establishes their shared coordinate frame.
"""
import hashlib
import json
import math
import struct
from pathlib import Path
import xml.etree.ElementTree as ET
from export_map_entities import parse_stream, extract_world_blob, WORLD_TYPE

PROJECT = Path(__file__).resolve().parents[1]
SOURCE = Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR\data')


def main():
    xml = SOURCE / 'game.xml'
    levels = {}
    worlds = {}
    for level in ET.parse(xml).iter('level'):
        if level.get('type') != 'multiplayer':
            continue
        mid = level.get('name')
        levels[mid] = {child.tag: child.get('value') for child in level}
        path = SOURCE / '2' / mid / 'level_a.str'
        data = path.read_bytes()
        record, = [r for r in parse_stream(data, path) if r['type'] == WORLD_TYPE]
        _, kind, offset, size = record['fields'][0]
        assert kind == 9 and len(record['fields']) == 1
        worlds[mid] = extract_world_blob(data[offset:offset+size], mid, 'MOHH1',
            path.relative_to(SOURCE).as_posix(), hashlib.sha256(data).hexdigest(), record)
        blob = data[offset:offset+size]
        table = struct.unpack_from('<I', blob, 0x54)[0]
        count = struct.unpack_from('<I', blob, table)[0]
        strings = [blob[table+struct.unpack_from('<I', blob, table+4+i*4)[0]:]
                   .split(b'\0', 1)[0].decode('utf-8', errors='replace') for i in range(count)]
        for entity in worlds[mid]['entities']:
            if entity['class_name'] != 'Player':
                continue
            assert entity['size'] >= 132
            start = entity['blob_offset']
            tag = struct.unpack_from('<I', blob, start+0x60)[0]
            weapons = [strings[struct.unpack_from('<I', blob, start+a)[0]] for a in (0x48, 0x4c, 0x50)]
            # This interpretation is independently supported by original loadouts:
            # 1 = Thompson/45Auto/Frag, 2 = MP40/P08/Stick. 3 is left neutral.
            team = {1: 'Allies', 2: 'Axis'}.get(tag, '')
            if tag == 1:
                assert 'Thompson' in weapons[0], (mid, entity['instance_name'], weapons)
            elif tag == 2:
                assert 'MP40' in weapons[0], (mid, entity['instance_name'], weapons)
            entity['source_spawn_fields'] = {'team_tag_offset': '0x60', 'team_tag': tag,
                'team': team, 'loadout_definitions': weapons,
                'status': 'Faction tags 1/2 corroborated by source loadout definitions; other tags not assigned.'}
            matrix = entity['transform_3x4_original']
            entity['source_facing_yaw_degrees'] = math.degrees(math.atan2(matrix[1][0], matrix[0][0]))
    output = PROJECT / 'assets/mohh1/multiplayer_layouts'
    output.mkdir(parents=True, exist_ok=True)
    catalog = {'source_game_xml_sha256': hashlib.sha256(xml.read_bytes()).hexdigest(),
               'world_count': len(worlds), 'maps': {}}
    for mid, world in worlds.items():
        (output / (mid + '.json')).write_text(json.dumps(world, indent=2), encoding='utf-8')
    for runtime in sorted((PROJECT / 'assets/maps').glob('2_*')):
        mid = runtime.name
        if mid not in worlds:
            continue
        entry = {'variants': [], 'ctf': None}
        reference = {(e['class_name'], e['instance_name']): e for e in worlds[mid]['entities']}
        for variant, world in worlds.items():
            if variant == mid or levels[variant].get('mpaudiopath') != levels[mid].get('mpaudiopath'):
                continue
            matches = [e for e in world['entities'] if
                (e['class_name'], e['instance_name']) in reference and math.dist(
                    e['position_godot'], reference[(e['class_name'], e['instance_name'])]['position_godot']) < .001]
            entry['variants'].append({'map_id': variant, 'matching_named_positions': len(matches)})
            entities = {e['instance_name']: e for e in world['entities']}
            if all(entities.get(team + 'FlagSpawn', {}).get('class_name') == 'FlagSpawn'
                   and entities.get(team + 'FlagBase', {}).get('class_name') == 'MPObject'
                   for team in ['Allied', 'Axis']):
                assert len(matches) >= 20, 'Insufficient coordinate alignment evidence'
                assert entry['ctf'] is None, 'Ambiguous CTF variant'
                entry['ctf'] = {'source_map': variant, 'source_sha256': world['source_sha256'],
                    'status': 'Explicit named source entities; shared coordinate frame verified. Original runtime attachment offset remains unverified.',
                    'teams': {team: {'spawn': entities[prefix+'FlagSpawn'], 'base': entities[prefix+'FlagBase']}
                              for team, prefix in [('Allies', 'Allied'), ('Axis', 'Axis')]}}
        catalog['maps'][mid] = entry
    (output / 'catalog.json').write_text(json.dumps(catalog, indent=2), encoding='utf-8')
    print('Recovered', len(worlds), 'multiplayer worlds; CTF source layouts:',
          ', '.join(mid for mid, entry in catalog['maps'].items() if entry['ctf']))


if __name__ == '__main__':
    main()
