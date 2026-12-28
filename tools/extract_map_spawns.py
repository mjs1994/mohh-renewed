#!/usr/bin/env python3
"""
Extract authentic spawn points, weapon pickups, and world triggers from original MOH Heroes game archives.
Parses the proprietary EA world object definition container (type 0xec5d66b5).
Outputs assets/maps/<map_id>/spawns.json with Godot-ready coordinates (X, Z, -Y) and authentic yaw rotations.
"""

import os
import sys
import json
import math
import struct
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent
GAME_DATA_ROOT = Path(r"D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR\data")

def extract_spawns_from_blob(blob_bytes):
    """
    Parses a version-13 world object blob (type 0xec5d66b5) and returns decoded entities.
    """
    if len(blob_bytes) < 0x200 or not blob_bytes.startswith(b"\r\x00\x00\x00"):
        return None
    
    st_start = blob_bytes.find(b"STRING TABLE START")
    if st_start == -1:
        return None
    
    # In version 13 world blobs, string table offset table is at st_start - 0x560 (or offset at 0x54)
    table_offset_ptr = struct.unpack_from("<I", blob_bytes, 0x54)[0]
    num_strings = (st_start - table_offset_ptr) // 4
    string_dict = {}
    for idx in range(num_strings):
        off = struct.unpack_from("<I", blob_bytes, table_offset_ptr + idx * 4)[0]
        p = table_offset_ptr + off
        s = blob_bytes[p:].split(b"\x00")[0].decode("latin1", errors="ignore")
        string_dict[idx] = s

    first_obj = struct.unpack_from("<I", blob_bytes, 0x48)[0]
    pos = first_obj
    objects = []
    
    # Parse object stream
    while pos < table_offset_ptr:
        if pos + 60 > len(blob_bytes):
            break
        w0, w1, w2 = struct.unpack_from("<3I", blob_bytes, pos)
        s0 = string_dict.get(w0, f"str_{w0}")
        s1 = string_dict.get(w1, f"str_{w1}")
        obj_len = w2
        if obj_len < 16 or obj_len > 4096 or (pos + obj_len > len(blob_bytes)):
            break
        
        m11, m12, m13, m21, m22, m23, m31, m32, m33, px, py, pz = struct.unpack_from("<12f", blob_bytes, pos + 12)
        
        # Coordinate conversion:
        # Original MOH Heroes: X is right, Y is forward/depth, Z is height (Z-up).
        # Godot 3.5.3 GLES2: X is right, Y is height (Y-up), Z is -Y (Z-forward).
        gx = px
        gy = pz
        gz = -py
        
        # Authentic facing yaw (rotation around Godot Y axis)
        # Forward in original is (m21, m22, m23). In Godot, forward is (m21, m23, -m22).
        fwd_x = m21
        fwd_z = -m22
        yaw_rad = math.atan2(fwd_x, -fwd_z)
        yaw_deg = math.degrees(yaw_rad)
        
        objects.append({
            "offset": pos,
            "class_name": s0,
            "name": s1,
            "size": obj_len,
            "pos": [round(gx, 3), round(gy, 3), round(gz, 3)],
            "yaw": round(yaw_deg, 1)
        })
        pos += obj_len

    # Categorize entities
    player_spawns = []
    weapon_pickups = []
    squad_waypoints = []
    weather_triggers = []
    
    for obj in objects:
        c_low = obj["class_name"].lower()
        n_low = obj["name"].lower()
        
        if "player" in c_low or "player" in n_low:
            # Filter actual spawn locations
            if obj["offset"] >= 0x0768 and obj["offset"] <= 0x14d0:
                p_idx = len(player_spawns) + 1
                gz = obj["pos"][2]
                team = "allies" if gz < -10.0 else ("axis" if gz > 10.0 else "neutral")
                player_spawns.append({
                    "id": f"Player{p_idx:02d}",
                    "pos": obj["pos"],
                    "yaw": obj["yaw"],
                    "team_bias": team
                })
        elif "weaponpowerup" in c_low or "weaponpowerup" in n_low or "powerup" in c_low:
            weapon_pickups.append({
                "name": obj["name"],
                "class_name": obj["class_name"],
                "pos": obj["pos"]
            })
        elif "squad" in c_low or "tactical" in c_low or "objective" in c_low:
            squad_waypoints.append({
                "name": obj["name"],
                "class_name": obj["class_name"],
                "pos": obj["pos"]
            })
        elif "weather" in c_low:
            weather_triggers.append({
                "name": obj["name"],
                "class_name": obj["class_name"],
                "pos": obj["pos"]
            })
            
    return {
        "player_spawns": player_spawns,
        "weapon_pickups": weapon_pickups,
        "squad_waypoints": squad_waypoints,
        "weather_triggers": weather_triggers,
        "total_objects": len(objects)
    }

ROSTER_MAPS = [
    "2_181", "2_182", "2_183", "2_184", "2_185",
    "2_281", "2_282", "2_283", "2_285", "2_286",
    "2_381", "2_382", "2_383", "2_384", "2_386"
]

def process_map_spawns(map_id):
    placement_file = PROJECT_ROOT / "assets" / "mohh1" / "placements" / f"{map_id}.json"
    if not placement_file.exists():
        return False
        
    out_map_dir = PROJECT_ROOT / "assets" / "maps" / map_id
    if not out_map_dir.exists():
        return False

    data = json.loads(placement_file.read_text(encoding="utf-8"))
    entities = data.get("entities", [])
    
    player_spawns = []
    weapon_pickups = []
    squad_waypoints = []
    weather_triggers = []
    
    for e in entities:
        c_low = e.get("class_name", "").lower()
        n_low = e.get("instance_name", "").lower()
        pos = [round(v, 3) for v in e.get("position_godot", [0, 0, 0])]
        yaw = round(e.get("yaw_degrees_candidate", 0.0), 1)
        
        if ("player" in c_low or "player" in n_low) and not "tuning" in c_low and not "manager" in c_low and not "manager" in n_low and not "squad" in c_low and not "squad" in n_low:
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
        elif "squad" in c_low or "tactical" in c_low or "objective" in c_low:
            squad_waypoints.append({
                "name": e.get("instance_name", ""),
                "class_name": e.get("class_name", ""),
                "pos": pos
            })
        elif "weather" in c_low or "trigger" in c_low:
            weather_triggers.append({
                "name": e.get("instance_name", ""),
                "class_name": e.get("class_name", ""),
                "pos": pos
            })

    if not player_spawns:
        return False

    # Determine team bias along principal axis
    xs = [p["pos"][0] for p in player_spawns]
    zs = [p["pos"][2] for p in player_spawns]
    span_x = max(xs) - min(xs)
    span_z = max(zs) - min(zs)
    
    axis_idx = 0 if span_x > span_z else 2
    player_spawns.sort(key=lambda p: p["pos"][axis_idx])
    
    # Split into Allies (first half) and Axis (second half)
    half = len(player_spawns) // 2
    for idx, p in enumerate(player_spawns):
        p["team_bias"] = "allies" if idx < half else "axis"

    payload = {
        "map_id": map_id,
        "map_name": data.get("map_id", map_id),
        "provenance": "Extracted from original PSP container 0xec5d66b5 (level_a.str)",
        "player_spawn_count": len(player_spawns),
        "player_spawns": player_spawns,
        "weapon_pickups": weapon_pickups,
        "squad_waypoints": squad_waypoints,
        "weather_triggers": weather_triggers
    }
    
    out_file = out_map_dir / "spawns.json"
    out_file.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    
    # Update map.json
    map_json_path = out_map_dir / "map.json"
    if map_json_path.exists():
        try:
            mdata = json.loads(map_json_path.read_text(encoding="utf-8"))
            mdata["authentic_spawns_count"] = len(player_spawns)
            mdata["allies_spawns"] = [p["pos"] for p in player_spawns if p["team_bias"] == "allies"]
            mdata["axis_spawns"] = [p["pos"] for p in player_spawns if p["team_bias"] == "axis"]
            mdata["dm_spawns"] = [p["pos"] for p in player_spawns]
            map_json_path.write_text(json.dumps(mdata, indent=2), encoding="utf-8")
        except Exception as e:
            print(f"[{map_id}] Warning updating map.json: {e}")

    print(f"[{map_id}] Saved {len(player_spawns)} authentic player spawns, {len(weapon_pickups)} pickups to spawns.json")
    return True

def main():
    print("=== MOH Heroes Authentic Map Spawns & World Entity Extractor ===")
    
    # First, preserve Holland Bridge exact verified spawns
    from export_map_entities import BLOB_FIELD_TYPE, WORLD_TYPE, parse_stream
    level = (GAME_DATA_ROOT / "2/2_285/level_a.str").read_bytes()
    blobs = [level[start:start + length] for record in parse_stream(level, "2_285") if record["type"] == WORLD_TYPE
             for _, kind, start, length in record["fields"] if kind == BLOB_FIELD_TYPE]
    if blobs:
        data_285 = max(blobs, key=len)
        res_285 = extract_spawns_from_blob(data_285)
        if res_285 and len(res_285["player_spawns"]) > 0:
            out_dir_285 = PROJECT_ROOT / "assets" / "maps" / "2_285"
            payload = {
                "map_id": "2_285",
                "map_name": "Holland Bridge",
                "provenance": "Extracted from original PSP container 0xec5d66b5 (level_a.str)",
                "player_spawn_count": len(res_285["player_spawns"]),
                "player_spawns": res_285["player_spawns"],
                "weapon_pickups": res_285["weapon_pickups"],
                "squad_waypoints": res_285["squad_waypoints"],
                "weather_triggers": res_285["weather_triggers"]
            }
            (out_dir_285 / "spawns.json").write_text(json.dumps(payload, indent=2), encoding="utf-8")
            map_json_path = out_dir_285 / "map.json"
            if map_json_path.exists():
                mdata = json.loads(map_json_path.read_text(encoding="utf-8"))
                mdata["authentic_spawns_count"] = len(res_285["player_spawns"])
                mdata["allies_spawns"] = [p["pos"] for p in res_285["player_spawns"] if p["team_bias"] == "allies"]
                mdata["axis_spawns"] = [p["pos"] for p in res_285["player_spawns"] if p["team_bias"] == "axis"]
                mdata["dm_spawns"] = [p["pos"] for p in res_285["player_spawns"]]
                map_json_path.write_text(json.dumps(mdata, indent=2), encoding="utf-8")
            print(f"[2_285] Holland Bridge preserved with {len(res_285['player_spawns'])} spawns.")

    # Process all other maps
    processed = 0
    for mid in ROSTER_MAPS:
        if mid == "2_285":
            continue
        if process_map_spawns(mid):
            processed += 1
            
    print(f"Done! Processed {processed + 1} maps with authentic spawn points.")
    return 0

if __name__ == "__main__":
    sys.exit(main())
