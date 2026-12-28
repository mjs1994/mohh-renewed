"""Recover the original separately stored H1 sky model for every MP map."""
from pathlib import Path
import argparse
import json
import math
import shutil
import struct
import sys

PROJECT = Path(__file__).resolve().parents[1]
RESEARCH = PROJECT.parent / "moh-heroes-research"
sys.path.insert(0, str(RESEARCH))

from str_assets import Stream
from recover_bridge_extras import sky_model
from recover_cpt import write_glb
from recover_roster import decode_image

MAPS = ["2_181", "2_182", "2_183", "2_184", "2_185", "2_281", "2_282",
        "2_283", "2_285", "2_286", "2_381", "2_382", "2_383", "2_384", "2_386"]
SKY_TYPE = 0x9A5872D8
TEX_TYPE = 0xEE14BFD7


def spherical_uv(position):
    x, y, z = position
    radius = math.sqrt(x * x + y * y + z * z)
    if radius < 1e-6:
        return [0.5, 0.5]
    u = (math.atan2(x, z) / (2.0 * math.pi) + 0.5) % 1.0
    v = math.acos(max(-1.0, min(1.0, y / radius))) / math.pi
    return [u, v]


def remap_spherical_uvs(draws):
    """Map the Airfield equirectangular panorama over the Bridge sky shell."""
    for draw in draws:
        source_vertices = draw["vertices"]
        vertices, faces = [], []
        for face in draw["faces"]:
            points = [dict(source_vertices[index]) for index in face]
            uv = [spherical_uv(point["position"]) for point in points]
            # Keep triangles crossing the longitude seam locally continuous.
            if max(point[0] for point in uv) - min(point[0] for point in uv) > 0.5:
                for point in uv:
                    if point[0] < 0.5:
                        point[0] += 1.0
            start = len(vertices)
            for point, texcoord in zip(points, uv):
                point["uv"] = texcoord
                vertices.append(point)
            faces.append([start + offset for offset in range(len(points))])
        draw["vertices"] = vertices
        draw["faces"] = faces


def export(source_root):
    source_root = source_root.resolve()
    results = {}
    for map_id in MAPS:
        metadata_path = PROJECT / "assets" / "maps" / map_id / "map.json"
        metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
        texture_dir = None
        try:
            archive = source_root / "data" / "2" / map_id / "level_a.str"
            stream = Stream(archive)
            texture_blob = next(stream.blob(r) for r in stream.records if r["type"] == TEX_TYPE)
            texture_dir = PROJECT / "assets" / "maps" / map_id / "sky_textures"
            texture_dir.mkdir(parents=True, exist_ok=True)
            count = struct.unpack_from("<I", texture_blob, 4)[0]
            offsets = struct.unpack_from("<%dI" % count, texture_blob, 8)
            available = {}
            for offset in offsets:
                size = struct.unpack_from("<I", texture_blob, offset + 4)[0]
                image = texture_blob[offset:offset + size]
                tag = image[16:20].decode("ascii")
                path = texture_dir / (tag + ".png")
                try:
                    decode_image(image, path)
                except ValueError:
                    continue
                available[tag] = path
            (texture_dir / "manifest.json").write_text(
                json.dumps([{"tag": tag, "png": path.name} for tag, path in sorted(available.items())], indent=2),
                encoding="utf-8")

            geometry_map_id = map_id
            model_blob = next(stream.blob(r) for r in stream.records if r["type"] == SKY_TYPE)
            # The Airfield source sky is only a 77-triangle partial shell with
            # a central coverage hole. Use the known closed Holland Bridge
            # shell as geometry, but bind every UV surface to Airfield's own
            # full sky panorama (~oel). This keeps the sky art map-specific.
            if map_id == "2_182":
                bridge_archive = source_root / "data" / "2" / "2_285" / "level_a.str"
                bridge_stream = Stream(bridge_archive)
                model_blob = next(bridge_stream.blob(r) for r in bridge_stream.records if r["type"] == SKY_TYPE)
                geometry_map_id = "2_285"
            draws = sky_model(model_blob)
            if map_id == "2_182":
                for draw in draws:
                    if any("uv" in vertex for vertex in draw["vertices"]):
                        draw["texture"] = "~oel"
                remap_spherical_uvs(draws)
            output = PROJECT / "assets" / "maps" / map_id / "sky.glb"
            write_glb(draws, texture_dir, output)
            summary = json.loads(output.with_suffix(".recovery.json").read_text(encoding="utf-8"))
        except Exception as error:
            if texture_dir is not None and texture_dir.exists():
                shutil.rmtree(texture_dir)
            metadata["sky_profile"] = {"type": "solid_fallback", "background": "26323a"}
            metadata["sky_source"] = {
                "archive": "data/2/%s/level_a.str" % map_id,
                "record_type": "0x9a5872d8",
                "status": "decoder_gap",
                "error": str(error),
            }
            metadata_path.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
            results[map_id] = metadata["sky_source"]
            continue
        profile = metadata.get("sky_profile", {})
        if not isinstance(profile, dict):
            profile = {}
        profile["type"] = "original_mesh"
        profile["mesh"] = "res://assets/maps/%s/sky.glb" % map_id
        if map_id == "2_182" and "~oel" in available:
            panorama_path = PROJECT / "assets" / "maps" / map_id / "sky_panorama.png"
            shutil.copy2(available["~oel"], panorama_path)
            profile["panorama"] = "res://assets/maps/%s/sky_panorama.png" % map_id
        else:
            profile.pop("panorama", None)
        metadata["sky_profile"] = profile
        metadata["sky_source"] = {
            "archive": "data/2/%s/level_a.str" % map_id,
            "geometry_archive": "data/2/%s/level_a.str" % geometry_map_id,
            "geometry_map_id": geometry_map_id,
            "texture_archive": "data/2/%s/level_a.str" % map_id,
            "record_type": "0x9a5872d8",
            "source_draws": summary["draws"],
            "source_triangles": summary["triangles"],
            "textures_resolved": len(set(summary["textures"]) & set(available)),
            "textures_unresolved": summary["unresolved_texture_tags"],
            "material_fallback_tag": "",
            "material_remap_tag": "~oel" if map_id == "2_182" else "",
        }
        metadata_path.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
        results[map_id] = {"status": "recovered", **metadata["sky_source"]}
        # Referenced images are embedded in the GLB, so discard the temporary
        # dictionary instead of registering hundreds of loose runtime PNGs.
        shutil.rmtree(texture_dir)
    print(json.dumps(results, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path,
                        default=Path(r"D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR"))
    args = parser.parse_args()
    export(args.source)


if __name__ == "__main__":
    # The former path substituted Bridge geometry for Airfield and omitted
    # unsupported packets. Use the bounded-model/RTC recovery instead.
    from export_verified_skies import main as verified_main
    verified_main()
