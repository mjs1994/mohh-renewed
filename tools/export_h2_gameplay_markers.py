"""Export exact Player/waypoint classes using the corrected counted string table."""
from pathlib import Path
import hashlib
import json
from export_map_entities import parse_stream, extract_world_blob, WORLD_TYPE

ROOT = Path(__file__).resolve().parents[1]

def main():
    for level in ['2_181', '2_281', '2_381', '2_481', '2_581', '2_681']:
        path = Path('D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data/2') / level / 'level_a.str'
        data = path.read_bytes()
        record = next(r for r in parse_stream(data, path) if r['type'] == WORLD_TYPE)
        _, _, offset, size = record['fields'][0]
        blob = data[offset:offset+size]
        world = extract_world_blob(blob, level, 'MOH Heroes 2', '2/' + level + '/level_a.str', hashlib.sha256(data).hexdigest(), record)
        destination = ROOT / 'assets/maps' / ('h2_' + level)
        previous = json.loads((destination / 'spawns.json').read_text())
        def entry(entity):
            return {'id': entity['instance_name'], 'name': entity['instance_name'], 'class_name': entity['class_name'],
                    'pos': entity['position_godot'], 'yaw': entity['yaw_degrees_candidate'], 'source_offset': entity['blob_offset']}
        players = [dict(entry(e), team_bias='neutral') for e in world['entities'] if e['class_name'] == 'Player']
        waypoints = [entry(e) for e in world['entities'] if e['class_name'] in ['Waypoint', 'SquadWaypoint', 'TacticalPosition']]
        pickups = [entry(e) for e in world['entities'] if e['class_name'] == 'WeaponPowerup']
        output = {'map_id': 'h2_' + level, 'map_name': json.loads((destination / 'map.json').read_text())['label'],
                  'provenance': 'Bounded source world; corrected counted string table; exact entity classes',
                  'source_sha256': world['source_sha256'], 'team_status': 'Deathmatch source players; neutral, no inferred teams',
                  'player_spawn_count': len(players), 'player_spawns': players,
                  'squad_waypoints': waypoints, 'weapon_pickups': pickups}
        (destination / 'spawns.json').write_text(json.dumps(output, indent=2) + '\n')
        (ROOT / 'assets/mohh2/placements' / (level + '.json')).write_text(json.dumps(world, indent=2) + '\n')
        print(level, 'players', len(players), 'waypoints', len(waypoints), 'old candidate players', len(previous['player_spawns']))

if __name__ == '__main__':
    main()
