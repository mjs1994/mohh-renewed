#!/usr/bin/env python3
"""Build multi-LOD character GLBs for Godot 3.5.3 GLES2.

Injects pre-baked LOD1, LOD2, and LOD3 meshes into a single glTF 2.0 container,
bound to the authentic 38-bone skeleton so Godot can dynamically switch mesh LODs
based on camera distance to eliminate Vita skeletal skinning bottlenecks.
"""

from pathlib import Path
import json
import struct
import sys


def axis(coords):
    # EA PSP coordinate conversion to Godot: (x, z, -y)
    return [coords[0], coords[2], -coords[1]]


class GlbBuilder:
    def __init__(self):
        self.blob = bytearray()
        self.views = []
        self.accessors = []
        self.images = []
        self.textures = []
        self.materials = []
        self.meshes = []
        self.nodes = []

    def store(self, data_bytes):
        data_bytes += b'\0' * ((-len(data_bytes)) % 4)
        offset = len(self.blob)
        self.blob.extend(data_bytes)
        self.views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(data_bytes)})
        return len(self.views) - 1

    def accessor(self, values, fmt, comp_type, kind, compute_bounds=False):
        packed = b''.join(struct.pack('<' + fmt, *v) if isinstance(v, (list, tuple)) else struct.pack('<' + fmt, v) for v in values)
        view_idx = self.store(packed)
        entry = {
            "bufferView": view_idx,
            "componentType": comp_type,
            "count": len(values),
            "type": kind
        }
        if compute_bounds and kind == 'VEC3':
            entry["min"] = [min(p[i] for p in values) for i in range(3)]
            entry["max"] = [max(p[i] for p in values) for i in range(3)]
        self.accessors.append(entry)
        return len(self.accessors) - 1


def build_multi_lod_character(base_glb_path, lod_skins, output_glb_path):
    """
    base_glb_path: Existing character GLB to extract skeleton nodes & inverse bind matrices from.
    lod_skins: dict {1: Path to LOD1 .skin.json, 2: Path to LOD2 .skin.json, 3: Path to LOD3 .skin.json}
    output_glb_path: Target path to save the combined multi-LOD GLB.
    """
    base_glb_path = Path(base_glb_path)
    output_glb_path = Path(output_glb_path)

    # 1. Read base GLB to get skeleton joints, hierarchy, and inverse bind matrices
    base_data = base_glb_path.read_bytes()
    magic, ver, total_len = struct.unpack_from('<3I', base_data, 0)
    j_len, j_type = struct.unpack_from('<2I', base_data, 12)
    doc = json.loads(base_data[20 : 20 + j_len].decode('utf8'))
    b_len, b_type = struct.unpack_from('<2I', base_data, 20 + j_len)
    base_blob = base_data[28 + j_len : 28 + j_len + b_len]

    builder = GlbBuilder()

    # Copy skeleton nodes
    skin_def = doc['skins'][0]
    num_joints = len(skin_def['joints'])
    for j_idx in skin_def['joints']:
        orig_node = doc['nodes'][j_idx]
        builder.nodes.append({
            "name": orig_node.get("name", f"joint_{j_idx}"),
            "translation": orig_node.get("translation", [0.0, 0.0, 0.0]),
            "rotation": orig_node.get("rotation", [0.0, 0.0, 0.0, 1.0]),
            "children": list(orig_node.get("children", []))
        })

    # Copy inverse bind matrices accessor data
    inv_acc = doc['accessors'][skin_def['inverseBindMatrices']]
    inv_view = doc['bufferViews'][inv_acc['bufferView']]
    inv_offset = inv_view.get('byteOffset', 0)
    inv_bytes = base_blob[inv_offset : inv_offset + inv_acc['count'] * 64]
    inv_view_idx = builder.store(inv_bytes)
    inv_acc_idx = len(builder.accessors)
    builder.accessors.append({
        "bufferView": inv_view_idx,
        "componentType": 5126, # FLOAT
        "count": num_joints,
        "type": "MAT4"
    })

    skins = [{
        "name": "OriginalSkeleton",
        "joints": list(range(num_joints)),
        "inverseBindMatrices": inv_acc_idx,
        "skeleton": 0
    }]

    # Texture cache to avoid duplicating PNGs across LODs
    texture_cache = {}

    scene_nodes = [0] # Skeleton root

    # 2. Build primitives for each LOD
    for lod_level in (1, 2, 3):
        skin_path = lod_skins.get(lod_level)
        if not skin_path or not Path(skin_path).exists():
            continue

        skin = json.loads(Path(skin_path).read_text(encoding="utf8"))
        primitives = []

        for part in skin['parts']:
            tag = part['texture_tag']
            tex_file = Path(skin_path).parent / (tag + ".png")
            if not tex_file.exists():
                # Try finding in other sibling folders
                for cand in Path(skin_path).parent.parent.glob(f"*/{tag}.png"):
                    tex_file = cand
                    break

            if tag not in texture_cache:
                if tex_file.exists():
                    img_view = builder.store(tex_file.read_bytes())
                    builder.images.append({"bufferView": img_view, "mimeType": "image/png"})
                    builder.textures.append({"source": len(builder.images) - 1, "sampler": 0})
                    tex_idx = len(builder.textures) - 1
                    texture_cache[tag] = tex_idx
                else:
                    texture_cache[tag] = None

            tex_idx = texture_cache[tag]
            mat_idx = len(builder.materials)
            mat_def = {
                "name": f"{tag}_LOD{lod_level}",
                "doubleSided": True,
                "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 1.0},
                "extensions": {"KHR_materials_unlit": {}}
            }
            if tex_idx is not None:
                mat_def["pbrMetallicRoughness"]["baseColorTexture"] = {"index": tex_idx}
            builder.materials.append(mat_def)

            positions, normals, uvs, joints, weights = [], [], [], [], []
            for vertex in part['vertices']:
                positions.append(axis(vertex['position']))
                normals.append(axis(vertex['normal']))
                uvs.append([vertex['uv'][0], 1.0 - vertex['uv'][1]])

                pairs = [(min(j, num_joints - 1) if j < 65536 else 0, w) for j, w in zip(vertex['joints'], vertex['weights']) if w > 0]
                total = sum(w for j, w in pairs) if pairs else 1.0
                pairs = [(j, w / total) for j, w in pairs]
                pairs += [(0, 0.0)] * (4 - len(pairs))
                pairs = pairs[:4]

                joints.append([p[0] for p in pairs])
                weights.append([p[1] for p in pairs])

            indices = [v for face in part['faces'] for v in face]

            prim = {
                "attributes": {
                    "POSITION": builder.accessor(positions, "3f", 5126, "VEC3", compute_bounds=True),
                    "NORMAL": builder.accessor(normals, "3f", 5126, "VEC3"),
                    "TEXCOORD_0": builder.accessor(uvs, "2f", 5126, "VEC2"),
                    "JOINTS_0": builder.accessor(joints, "4H", 5123, "VEC4"),
                    "WEIGHTS_0": builder.accessor(weights, "4f", 5126, "VEC4")
                },
                "indices": builder.accessor(indices, "H", 5123, "SCALAR"),
                "material": mat_idx
            }
            primitives.append(prim)

        mesh_idx = len(builder.meshes)
        mesh_name = f"{skin['model']}_LOD{lod_level}"
        builder.meshes.append({"name": mesh_name, "primitives": primitives})

        node_idx = len(builder.nodes)
        node_name = f"OriginalMesh_LOD{lod_level}"
        builder.nodes.append({"name": node_name, "mesh": mesh_idx, "skin": 0})
        scene_nodes.append(node_idx)

    # 3. Assemble glTF doc
    out_doc = {
        "asset": {"version": "2.0", "generator": "MOH Multi-LOD Character Exporter"},
        "extensionsUsed": ["KHR_materials_unlit"],
        "buffers": [{"byteLength": len(builder.blob)}],
        "bufferViews": builder.views,
        "accessors": builder.accessors,
        "images": builder.images,
        "textures": builder.textures,
        "samplers": [{
            "magFilter": 9728,
            "minFilter": 9728,
            "wrapS": 10497,
            "wrapT": 10497
        }],
        "materials": builder.materials,
        "meshes": builder.meshes,
        "nodes": builder.nodes,
        "skins": skins,
        "scenes": [{"nodes": scene_nodes}],
        "scene": 0
    }

    json_bytes = json.dumps(out_doc, separators=(',', ':')).encode('utf8')
    json_bytes += b' ' * ((-len(json_bytes)) % 4)
    builder.blob += b'\0' * ((-len(builder.blob)) % 4)

    header = struct.pack("<3I", 0x46546C67, 2, 12 + 8 + len(json_bytes) + 8 + len(builder.blob))
    json_chunk = struct.pack("<2I", len(json_bytes), 0x4E4F534A) + json_bytes
    bin_chunk = struct.pack("<2I", len(builder.blob), 0x004E4942) + builder.blob

    output_glb_path.parent.mkdir(parents=True, exist_ok=True)
    output_glb_path.write_bytes(header + json_chunk + bin_chunk)
    print(f"Exported {output_glb_path} ({output_glb_path.stat().st_size:,} bytes) with {len(builder.meshes)} LOD meshes.")


def main():
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--character", type=str, default="all", help="Character identifier or 'all'")
    args = parser.parse_args()

    characters = [
        ("MAinfantry", "Body_MAinfantry"),
        ("MGgermanInfantry", "Body_MGgermanInfantry")
    ]
    if args.character != "all":
        characters = [(args.character, "Body_" + args.character if not args.character.startswith("Body_") else args.character)]

    lod_dir = Path("assets/mohh2/models/characters")
    for char_id, folder_prefix in characters:
        base = Path(f"assets/characters/models/{char_id}.glb")
        if not base.exists():
            print(f"Base GLB not found: {base}, skipping.")
            continue
        skins = {
            1: lod_dir / f"{folder_prefix}_LOD1/{folder_prefix}_LOD1.mesh.skin.json",
            2: lod_dir / f"{folder_prefix}_LOD2/{folder_prefix}_LOD2.mesh.skin.json",
            3: lod_dir / f"{folder_prefix}_LOD3/{folder_prefix}_LOD3.mesh.skin.json",
        }
        out = Path(f"assets/characters/models/{char_id}.glb")
        print(f"Building multi-LOD GLB for {char_id}...")
        build_multi_lod_character(base, skins, out)


if __name__ == "__main__":
    main()
