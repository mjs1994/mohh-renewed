#!/usr/bin/env python3
"""Export every parsed MOH Heroes 1/2 level entity transform to readable JSON.

The exporter reads level_a.str resources without touching the game dumps. It
preserves each entity's names, source offsets, original matrix and converted
coordinates. Category labels are candidates for review, not verified semantics.
"""
from pathlib import Path
import argparse
import hashlib
import json
import math
import struct

WORLD_TYPE = 0xEC5D66B5
BLOB_FIELD_TYPE = 9
COORDINATE_NOTE = "Original (X,Y,Z) with Z up; Godot (X,Z,-Y) with Y up."


def parse_stream(data, source):
    if len(data) < 24:
        raise ValueError("STR file is shorter than its header")
    type_count = struct.unpack_from("<I", data, 20)[0]
    if type_count > 4096 or 24 + type_count * 8 > len(data):
        raise ValueError("Invalid STR resource type table")
    expected = dict(struct.unpack_from("<2I", data, 24 + i * 8)
                    for i in range(type_count))
    pos = 24 + type_count * 8
    actual = {}
    records = []
    while pos < len(data):
        if pos + 20 > len(data):
            raise ValueError(f"Truncated resource header at {pos:#x}")
        key, kind, size, checksum, field_count = struct.unpack_from("<5I", data, pos)
        if size < 20 or pos + size > len(data) or field_count > 10000:
            raise ValueError(f"Invalid resource bounds at {pos:#x}")
        cursor = pos + 20
        fields = []
        for _ in range(field_count):
            if cursor + 12 > pos + size:
                raise ValueError(f"Truncated field header in resource at {pos:#x}")
            tag, field_type, length = struct.unpack_from("<3I", data, cursor)
            start = cursor + 12
            end = start + length
            if end > pos + size:
                raise ValueError(f"Field exceeds resource at {pos:#x}")
            fields.append((tag, field_type, start, length))
            cursor = end
        if cursor != pos + size:
            raise ValueError(f"Unconsumed bytes in resource at {pos:#x}")
        records.append({"key": key, "type": kind, "offset": pos,
                        "size": size, "fields": fields})
        actual[kind] = actual.get(kind, 0) + 1
        pos += size
    if pos != len(data) or actual != expected:
        raise ValueError(f"STR inventory mismatch in {source}")
    return records


def candidate_categories(class_name, instance_name):
    text = f"{class_name} {instance_name}".lower()
    result = []
    class_key = class_name.replace("\\", "/").rsplit("/", 1)[-1].lower()
    instance_key = instance_name.lower()
    if "spawn" in text or "playerstart" in text:
        result.append("spawn_related_candidate")
    if instance_key.startswith("player") and (
            class_key in ("player", "playersquad") or
            (class_key.startswith("player") and class_key[6:].isdigit())):
        result.append("player_spawn_candidate")
    elif "player" in text:
        result.append("player_related_candidate")
    if any(word in text for word in ("powerup", "pickup", "health", "ammo", "weapon")):
        result.append("pickup_candidate")
    if any(word in text for word in ("flag", "ctf", "objective", "bomb", "capture", "controlpoint")):
        result.append("objective_candidate")
    if "flagbase" in text or "flag_base" in text:
        result.append("flag_base_candidate")
    if "flagspawn" in text:
        result.append("flag_spawn_candidate")
    if any(word in text for word in ("flagtrigger", "capturetrigger", "dropzonetrigger")):
        result.append("capture_trigger_candidate")
    if "objectivectf" in text or "ctf" in text:
        result.append("ctf_mode_candidate")
    if "bomb" in text and any(word in text for word in ("site", "trig", "icon", "objective")):
        result.append("bomb_objective_candidate")
    if any(word in text for word in ("squad", "tactical", "waypoint")):
        result.append("tactical_candidate")
    if "weather" in text or "trigger" in text:
        result.append("trigger_candidate")
    return result


def candidate_teams(class_name, instance_name):
    text = f"{class_name} {instance_name}".lower()
    hints = []
    if "axis" in text and any(word in text for word in ("flag", "spawn", "base", "player")):
        hints.append("Axis")
    if any(word in text for word in ("allied", "allies")) and any(
            word in text for word in ("flag", "spawn", "base", "player")):
        hints.append("Allies")
    return hints

def extract_world_blob(blob, map_id, game_name, source_rel, source_sha256, record):
    if len(blob) < 0x60 or struct.unpack_from("<I", blob, 0)[0] != 13:
        raise ValueError("Unsupported world blob version/header")
    marker = blob.find(b"STRING TABLE START")
    if marker < 0:
        raise ValueError("World blob has no string table marker")
    object_start = struct.unpack_from("<I", blob, 0x48)[0]
    object_end = struct.unpack_from("<I", blob, 0x40)[0]
    table_start = struct.unpack_from("<I", blob, 0x54)[0]
    if not (0 < object_start < object_end <= table_start < marker < len(blob)):
        raise ValueError("World blob object/string table bounds are invalid")
    # The table begins with a count, not a string offset. Counting that word
    # as entry zero shifted every entity name/type by one in the old export.
    string_count = struct.unpack_from("<I", blob, table_start)[0]
    if table_start + 4 + string_count * 4 != marker:
        raise ValueError("World string count does not match its bounded offset table")
    strings = {}
    for index in range(string_count):
        relative = struct.unpack_from("<I", blob, table_start + 4 + index * 4)[0]
        start = table_start + relative
        if not (table_start <= start < len(blob)):
            continue
        value = blob[start:].split(b"\0", 1)[0]
        strings[index] = value.decode("latin1", errors="replace")

    entities = []
    pos = object_start
    while pos < object_end:
        if pos + 60 > object_end:
            raise ValueError(f"Truncated entity header at blob offset {pos:#x}")
        name_id, class_id, size = struct.unpack_from("<3I", blob, pos)
        if size < 60 or pos + size > object_end:
            raise ValueError(f"Invalid entity size {size} at blob offset {pos:#x}")
        matrix = struct.unpack_from("<12f", blob, pos + 12)
        if not all(math.isfinite(value) for value in matrix):
            raise ValueError(f"Non-finite transform at blob offset {pos:#x}")
        original_position = list(matrix[9:12])
        godot_position = [original_position[0], original_position[2], -original_position[1]]
        forward_x, forward_y = matrix[3], matrix[4]
        yaw_candidate = math.degrees(math.atan2(forward_x, forward_y))
        instance_name = strings.get(name_id, f"string_{name_id}")
        class_name = strings.get(class_id, f"string_{class_id}")
        entities.append({
            "ordinal": len(entities),
            "blob_offset": pos,
            "size": size,
            "name_id": name_id,
            "class_id": class_id,
            "instance_name": instance_name,
            "class_name": class_name,
            "candidate_categories": candidate_categories(class_name, instance_name),
            "team_hints_candidate": candidate_teams(class_name, instance_name),
            "transform_3x4_original": [[matrix[i], matrix[3 + i], matrix[6 + i], matrix[9 + i]] for i in range(3)],
            "position_original": original_position,
            "position_godot": godot_position,
            "yaw_degrees_candidate": round(yaw_candidate, 4),
        })
        pos += size
    if pos != object_end:
        raise ValueError("Entity stream does not end at object_end")
    return {
        "format": "MOH level_a.str world object blob",
        "game": game_name,
        "map_id": map_id,
        "coordinate_system": COORDINATE_NOTE,
        "source": source_rel,
        "source_sha256": source_sha256,
        "world_resource_type": f"0x{WORLD_TYPE:08x}",
        "world_resource_key": record["key"],
        "world_resource_offset": record["offset"],
        "world_resource_size": record["size"],
        "world_blob_size": len(blob),
        "world_blob_version": 13,
        "entity_count": len(entities),
        "string_count": string_count,
        "name_resolution": "Counted string-offset table; name/type IDs resolved separately.",
        "classification_status": "Names-based candidate tags only; review before gameplay use.",
        "entities": entities,
    }


def scan_game(source_root, output_root, game_name, level_glob):
    source_root = source_root.resolve()
    if not source_root.is_dir():
        raise ValueError(f"Source directory does not exist: {source_root}")
    outputs = []
    errors = []
    for source in sorted(source_root.glob(level_glob)):
        map_id = source.parent.name
        try:
            data = source.read_bytes()
            records = parse_stream(data, source)
            matches = [record for record in records if record["type"] == WORLD_TYPE]
            if len(matches) != 1:
                raise ValueError(f"Expected one world resource, found {len(matches)}")
            record = matches[0]
            fields = record["fields"]
            if len(fields) != 1 or fields[0][1] != BLOB_FIELD_TYPE:
                raise ValueError("World resource is not a single bounded binary blob")
            _, _, blob_offset, blob_size = fields[0]
            blob = data[blob_offset:blob_offset + blob_size]
            payload = extract_world_blob(
                blob, map_id, game_name, source.relative_to(source_root).as_posix(),
                hashlib.sha256(data).hexdigest(), record)
            payload["world_blob_source_offset"] = blob_offset
            destination = output_root / f"{map_id}.json"
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_text(json.dumps(payload, indent=2), encoding="utf-8")
            outputs.append({
                "map_id": map_id,
                "source": payload["source"],
                "source_sha256": payload["source_sha256"],
                "entity_count": payload["entity_count"],
                "output": destination.as_posix(),
            })
        except Exception as exc:
            errors.append({"source": source.as_posix(), "error": f"{type(exc).__name__}: {exc}"})
    output_root.mkdir(parents=True, exist_ok=True)
    summary = {"game": game_name, "map_count": len(outputs), "errors": errors, "maps": outputs}
    (output_root / "catalog.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--h1-source", type=Path,
                        default=Path(r"D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR\data"))
    parser.add_argument("--h2-source", type=Path,
                        default=Path(r"D:\Emulation\PSP\MOH_HEROES_2\PSP_GAME\USRDIR\data"))
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1] / "assets")
    args = parser.parse_args()
    output = args.output.resolve()
    h1 = scan_game(args.h1_source, output / "mohh1" / "placements", "MOH Heroes 1", "2/*/level_a.str")
    h2 = scan_game(args.h2_source, output / "mohh2" / "placements", "MOH Heroes 2", "*/*/level_a.str")
    print(f"MOHH1: {h1['map_count']} maps, {sum(m['entity_count'] for m in h1['maps'])} entities, {len(h1['errors'])} errors")
    print(f"MOHH2: {h2['map_count']} maps, {sum(m['entity_count'] for m in h2['maps'])} entities, {len(h2['errors'])} errors")
    if h1["errors"] or h2["errors"]:
        print(json.dumps({"MOHH1": h1["errors"], "MOHH2": h2["errors"]}, indent=2))
        raise SystemExit(1)


if __name__ == "__main__":
    main()




