"""Recover Holland's placed smoke packages without changing scenery/collision."""
from pathlib import Path
import hashlib
import json
import struct
from export_map_entities import parse_stream, WORLD_TYPE

ROOT = Path(__file__).resolve().parents[1]


def main():
    path = Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/data/2/2_285/level_a.str')
    data = path.read_bytes()
    record, = [r for r in parse_stream(data, path) if r['type'] == WORLD_TYPE]
    _, _, offset, size = record['fields'][0]
    blob = data[offset:offset+size]
    table = struct.unpack_from('<I', blob, 0x54)[0]
    count = struct.unpack_from('<I', blob, table)[0]
    strings = [blob[table+struct.unpack_from('<I', blob, table+4+i*4)[0]:].split(b'\0', 1)[0].decode('latin1') for i in range(count)]
    entities = json.loads((ROOT/'assets/mohh1/placements/2_285.json').read_text())['entities']
    packages = []
    for entity in entities:
        if entity['class_name'] != 'EffectsPackage':
            continue
        start = entity['blob_offset']
        definition = strings[struct.unpack_from('<I', blob, start+60)[0]]
        if 'smoke' in definition.lower():
            packages.append(dict(name=entity['instance_name'], position=entity['position_godot'],
                definition=definition, blob_offset=start))
    result = dict(source=str(path), source_sha256=hashlib.sha256(data).hexdigest(),
        status='Original package positions/definition links; runtime plume simulation approximated from reference.', smoke=packages)
    (ROOT/'assets/maps/2_285/effects_source.json').write_text(json.dumps(result, indent=2)+'\n')
    print('Recovered smoke package placements:', len(packages))


if __name__ == '__main__':
    main()
