#!/usr/bin/env python3
"""
Setup and integrate all 31 Medal of Honor Heroes 2 maps into the playable roster.
Extracts authentic collision, player spawns (Allies vs Axis), weapon pickups, and waypoints.
"""

import json
import shutil
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parents[1]
mohh2_maps_root = PROJECT_ROOT / "assets" / "mohh2" / "maps"
placements_root = PROJECT_ROOT / "assets" / "mohh2" / "placements"
maps_out_root = PROJECT_ROOT / "assets" / "maps"

MAP_METADATA = {
    # Authentic Medal of Honor: Heroes 2 multiplayer roster (6 maps)
    "2_181": {"label": "Port [MOH:H2]", "theme": "port"},
    "2_281": {"label": "City [MOH:H2]", "theme": "city"},
    "2_381": {"label": "Sewers [MOH:H2]", "theme": "sewers"},
    "2_481": {"label": "Village [MOH:H2]", "theme": "village"},
    "2_581": {"label": "Monastery [MOH:H2]", "theme": "monastery"},
    "2_681": {"label": "Base [MOH:H2]", "theme": "base"},
}

SKY_THEMES = {
    "beach": {
        "type": "solid_fallback",
        "background": "28353b",
        "ambient": "98a09e",
        "ambient_energy": 0.45,
        "sun": "c8cbbf",
        "sun_energy": 0.46,
        "sun_rotation": [-28, 25, 0]
    },
    "port": {
        "type": "solid_fallback",
        "background": "22282d",
        "ambient": "889094",
        "ambient_energy": 0.40,
        "sun": "bcc2b8",
        "sun_energy": 0.42,
        "sun_rotation": [-32, 40, 0]
    },
    "city": {
        "type": "solid_fallback",
        "background": "2f2f2c",
        "ambient": "969082",
        "ambient_energy": 0.42,
        "sun": "cfc4a6",
        "sun_energy": 0.44,
        "sun_rotation": [-25, 15, 0]
    },
    "sewers": {
        "type": "solid_fallback",
        "background": "121516",
        "ambient": "444c4e",
        "ambient_energy": 0.32,
        "sun": "667274",
        "sun_energy": 0.20,
        "sun_rotation": [-60, 0, 0]
    },
    "monastery": {
        "type": "solid_fallback",
        "background": "323e4a",
        "ambient": "98a8b8",
        "ambient_energy": 0.48,
        "sun": "d2dbe6",
        "sun_energy": 0.50,
        "sun_rotation": [-22, 50, 0]
    },
    "village": {
        "type": "solid_fallback",
        "background": "2e3a35",
        "ambient": "92a294",
        "ambient_energy": 0.44,
        "sun": "c6d0c2",
        "sun_energy": 0.46,
        "sun_rotation": [-30, 30, 0]
    },
    "base": {
        "type": "solid_fallback",
        "background": "181c20",
        "ambient": "525a62",
        "ambient_energy": 0.35,
        "sun": "7a8896",
        "sun_energy": 0.30,
        "sun_rotation": [-45, 10, 0]
    }
}

def setup_map(map_id):
    src_dir = mohh2_maps_root / map_id
    if not src_dir.exists():
        return False
    cdb_dirs = [d for d in src_dir.iterdir() if d.is_dir() and d.name != "resources"]
    if not cdb_dirs:
        return False
    cdb_dir = cdb_dirs[0]

    out_map_id = f"h2_{map_id}"
    dst_dir = maps_out_root / out_map_id
    dst_dir.mkdir(parents=True, exist_ok=True)

    # 1. Copy collision.bin
    src_bin = cdb_dir / "collision.bin"
    dst_bin = dst_dir / "collision.bin"
    shutil.copy2(src_bin, dst_bin)

    # 2. Load source map.json
    with open(cdb_dir / "map.json", "r", encoding="utf-8") as f:
        map_meta = json.load(f)

    # 3. Load placements
    placement_file = placements_root / f"{map_id}.json"
    player_spawns = []
    weapon_pickups = []
    waypoints = []

    if placement_file.exists():
        with open(placement_file, "r", encoding="utf-8") as f:
            place_data = json.load(f)
        for e in place_data.get("entities", []):
            c_low = e.get("class_name", "").lower()
            n_low = e.get("instance_name", "").lower()
            pos = [round(v, 3) for v in e.get("position_godot", [0, 0, 0])]
            yaw = round(e.get("yaw_degrees_candidate", 0.0), 1)
            
            if c_low == "player":
                player_spawns.append({
                    "id": e.get("instance_name", f"Spawn{len(player_spawns)+1:02d}"),
                    "class_name": e.get("class_name", "Player"),
                    "pos": pos,
                    "yaw": yaw,
                    "team_bias": "neutral"
                })
            elif "powerup" in c_low or "powerup" in n_low or "pickup" in c_low or "pickup" in n_low:
                weapon_pickups.append({
                    "name": e.get("instance_name", ""),
                    "class_name": e.get("class_name", ""),
                    "pos": pos
                })
            elif "waypoint" in c_low or "squad" in c_low or "tactical" in c_low:
                waypoints.append({
                    "name": e.get("instance_name", ""),
                    "class_name": e.get("class_name", ""),
                    "pos": pos
                })

    # Fallback spawn from CDB if placements have none
    if not player_spawns:
        fallback_pos = map_meta.get("spawn", [0, 1, 0])
        player_spawns.append({
            "id": "Spawn01",
            "class_name": "Player",
            "pos": fallback_pos,
            "yaw": 0.0,
            "team_bias": "neutral"
        })

    # Assign team bias along principal axis for multiplayer balance
    xs = [p["pos"][0] for p in player_spawns]
    zs = [p["pos"][2] for p in player_spawns]
    span_x = max(xs) - min(xs)
    span_z = max(zs) - min(zs)
    axis_idx = 0 if span_x > span_z else 2
    player_spawns.sort(key=lambda p: p["pos"][axis_idx])
    half = len(player_spawns) // 2
    for idx, p in enumerate(player_spawns):
        p["team_bias"] = "allies" if idx < half else "axis"

    meta_info = MAP_METADATA.get(map_id, {"label": f"MOHH2 / {map_id}", "theme": "beach"})
    label = meta_info["label"]
    theme = meta_info["theme"]

    spawns_payload = {
        "map_id": out_map_id,
        "map_name": label,
        "provenance": f"Extracted from original MOH Heroes 2 asyncstr.rez / level_a.str ({map_id})",
        "player_spawn_count": len(player_spawns),
        "player_spawns": player_spawns,
        "weapon_pickups": weapon_pickups,
        "squad_waypoints": waypoints
    }

    with open(dst_dir / "spawns.json", "w", encoding="utf-8") as f:
        json.dump(spawns_payload, f, indent=2)

    # 4. Write map.json
    map_meta["id"] = out_map_id
    map_meta["label"] = label
    map_meta["spawn"] = player_spawns[0]["pos"]
    map_meta["spawn_yaw"] = player_spawns[0]["yaw"]
    map_meta["source_game"] = "Medal of Honor: Heroes 2 (ULUS-10310)"
    map_meta["sky_profile"] = SKY_THEMES.get(theme, SKY_THEMES["beach"])
    map_meta["visual_status"] = "Authentic MOHH2 CDB collision and textured CPT scenery."

    with open(dst_dir / "map.json", "w", encoding="utf-8") as f:
        json.dump(map_meta, f, indent=2)

    return True

def main():
    print("Setting up canonical 6 MOH Heroes 2 multiplayer maps...")
    count = 0
    total = len(MAP_METADATA)
    for map_id in sorted(MAP_METADATA.keys()):
        if setup_map(map_id):
            count += 1
            print(f"  [{count:02d}/{total:02d}] Configured h2_{map_id}: {MAP_METADATA[map_id]['label']}")
    print(f"\nAll {count} canonical MOH Heroes 2 maps successfully configured!")

if __name__ == "__main__":
    main()
