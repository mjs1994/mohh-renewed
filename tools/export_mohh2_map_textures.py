#!/usr/bin/env python3
"""Batch extract and decode authentic MOH Heroes 2 map and world textures.

Scans level_a.str archives from the read-only USRDIR dump, parses all EA SHPM
texture chunks (including 4-bit, 8-bit paletted, 16-bit RGBA 4444/5551, and
swizzled 32-bit RGBA), and writes decoded PNG textures and manifest catalogs.
"""

from pathlib import Path
import argparse
import hashlib
import json
import re
import struct
import sys

# Ensure mohh2 modules are accessible
sys.path.insert(0, str(Path(__file__).resolve().parent / "mohh2"))
import eagl_models


def export_level_textures(level_str_path, output_dir):
    data = level_str_path.read_bytes()
    output_dir.mkdir(parents=True, exist_ok=True)
    manifest = []
    palette_file = output_dir.parent.parent / 'maps' / level_str_path.parent.name / 'palette_formats.json'
    palette_formats = json.loads(palette_file.read_text()) if palette_file.exists() else {}
    seen_tags = set()
    decoded_count = 0
    error_count = 0

    for match in re.finditer(b"SHPM", data):
        offset = match.start()
        if offset + 16 > len(data):
            continue
        size, count, magic = struct.unpack_from("<II4s", data, offset + 4)
        if not 32 <= size <= 8 * 1024 * 1024 or offset + size > len(data):
            continue

        if count == 1:
            # Standalone single SHPM texture
            payload = data[offset:offset + size]
            tag_raw = payload[16:20].decode("ascii", "replace")
            tag = re.sub(r"[^A-Za-z0-9_-]", "_", tag_raw)
            sha256 = hashlib.sha256(payload).hexdigest()
            base_name = f"{tag}"
            if base_name in seen_tags:
                base_name = f"{offset:08x}_{tag}"
            seen_tags.add(base_name)

            entry = {
                "offset": offset,
                "size": size,
                "tag": tag,
                "sha256": sha256,
                "file": f"{base_name}.png"
            }
            png_target = output_dir / f"{base_name}.png"
            try:
                info = eagl_models.decode_texture(payload, png_target)
                entry.update(info)
                decoded_count += 1
            except Exception as err:
                entry["error"] = str(err)
                error_count += 1
            manifest.append(entry)

        elif count > 1 and count < 1000 and magic == b"G359":
            # Master Multi-SHPM dictionary of world scenery textures
            table_off = offset + 16
            sub_entries = []
            for i in range(count):
                sub_tag_bytes, rel_off = struct.unpack_from("<4sI", data, table_off + i * 8)
                sub_tag = sub_tag_bytes.decode("latin1", errors="replace").strip("\x00")
                sub_entries.append((sub_tag, rel_off))

            for i in range(count):
                sub_tag, rel_off = sub_entries[i]
                next_off = sub_entries[i + 1][1] if i + 1 < count else size
                sub_slice = data[offset + rel_off : offset + next_off]
                sub_tag_clean = re.sub(r"[^A-Za-z0-9_~-]", "_", sub_tag)

                # Wrap sub-slice into a standard SHPM envelope for decode_texture
                fake_shpm = (
                    b"SHPM"
                    + struct.pack("<II4s4sI8s", 32 + len(sub_slice), 1, b"G359", sub_tag.encode("latin1")[:4].ljust(4, b"\x00"), 32, b"00000000")
                    + sub_slice
                )
                sha256 = hashlib.sha256(sub_slice).hexdigest()
                png_target = output_dir / f"{sub_tag_clean}.png"
                entry = {
                    "offset": offset + rel_off,
                    "size": len(sub_slice),
                    "tag": sub_tag,
                    "clean_tag": sub_tag_clean,
                    "sha256": sha256,
                    "file": f"{sub_tag_clean}.png"
                }
                try:
                    palette_format = palette_formats.get(sub_tag)
                    info = eagl_models.decode_texture(fake_shpm, png_target, palette_format=palette_format)
                    entry.update(info)
                    if palette_format is not None:
                        entry['ge_palette_format'] = palette_format
                    decoded_count += 1
                except Exception as err:
                    entry["error"] = str(err)
                    error_count += 1
                manifest.append(entry)

    (output_dir / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf8")
    return {
        "level": level_str_path.parent.name,
        "total": len(manifest),
        "decoded": decoded_count,
        "errors": error_count,
        "manifest": str(output_dir / "manifest.json")
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=Path(r"D:\Emulation\PSP\MOH_HEROES_2\PSP_GAME\USRDIR"))
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1] / "assets" / "mohh2" / "textures")
    parser.add_argument("--level", type=str, default="all", help="Level id (e.g. 1_101, 2_171) or 'all'")
    args = parser.parse_args()

    data_dir = args.source / "data"
    level_files = sorted(data_dir.rglob("level_a.str"))

    if args.level != "all":
        level_files = [p for p in level_files if p.parent.name == args.level]
        if not level_files:
            print(f"Error: Level '{args.level}' not found under {data_dir}")
            sys.exit(1)

    print(f"Processing {len(level_files)} level stream(s)...")
    results = []
    for lfile in level_files:
        level_name = lfile.parent.name
        level_out = args.output / level_name
        res = export_level_textures(lfile, level_out)
        results.append(res)
        print(f"[{level_name}] {res['decoded']}/{res['total']} textures decoded (errors: {res['errors']})")

    summary_file = args.output / "catalog_summary.json"
    summary_file.parent.mkdir(parents=True, exist_ok=True)
    summary_file.write_text(json.dumps(results, indent=2), encoding="utf8")
    print(f"\nCompleted! Extracted {sum(r['decoded'] for r in results)} textures across {len(results)} levels.")


if __name__ == "__main__":
    main()
