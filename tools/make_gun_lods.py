"""Generate third-person gun LODs (gun_lod.glb) by decimating only the mesh data.

Run with Blender as the simplifier:
    blender --background --python tools/make_gun_lods.py -- [--ratio 0.35] [--name gun_lod.glb]
    blender --background --python tools/make_gun_lods.py -- --name gun_lod2.glb --max-error 0.015         --ratios 0.12,0.15,0.2,0.25,0.3,0.35     # per gun: lowest ratio whose worst error fits

Tiers in use: gun_lod.glb (ratio 0.35, Android/Switch) and gun_lod2.glb (more aggressive,
Vita). ModelTools.third_person_gun_path picks the tier per platform.

The first-person viewmodel and bots load the same gun.glb. Bots only need a lighter
mesh. This rewrites just each primitive's POSITION/NORMAL/TEXCOORD_0/JOINTS_0/WEIGHTS_0
and index data (skeleton, animations, materials and textures are untouched, so bone names
like JO_fire and every clip keep working). Primitives under MIN_INDICES are left as is.
Source files are read-only; output is assets/animated/<id>/gun_lod.glb plus a JSON report.
"""
import bpy, bmesh, json, struct, sys
from pathlib import Path
import numpy as np
from mathutils.bvhtree import BVHTree

ROOT = Path(__file__).resolve().parents[1]
MIN_INDICES = 300
COMPONENT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
WIDTH = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}


def read_glb(path):
    data = Path(path).read_bytes()
    assert data[:4] == b'glTF'
    json_len, _json_type = struct.unpack_from('<II', data, 12)
    document = json.loads(data[20:20 + json_len])
    offset = 20 + json_len
    bin_len, _bin_type = struct.unpack_from('<II', data, offset)
    binary = bytearray(data[offset + 8:offset + 8 + bin_len])
    return document, binary


def write_glb(path, document, binary):
    while len(binary) % 4:
        binary.append(0)
    document['buffers'][0]['byteLength'] = len(binary)
    text = json.dumps(document, separators=(',', ':')).encode()
    while len(text) % 4:
        text += b' '
    total = 12 + 8 + len(text) + 8 + len(binary)
    out = bytearray(b'glTF') + struct.pack('<II', 2, total)
    out += struct.pack('<II', len(text), 0x4E4F534A) + text
    out += struct.pack('<II', len(binary), 0x004E4942) + binary
    Path(path).write_bytes(bytes(out))


def read_accessor(document, binary, index):
    accessor = document['accessors'][index]
    view = document['bufferViews'][accessor['bufferView']]
    dtype = np.dtype(COMPONENT[accessor['componentType']])
    width = WIDTH[accessor['type']]
    count = accessor['count']
    start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
    stride = view.get('byteStride') or dtype.itemsize * width
    array = np.ndarray((count, width), dtype=dtype, buffer=bytes(binary), offset=start,
                       strides=(stride, dtype.itemsize))
    return np.array(array)


def add_accessor(document, binary, array, comp_type, kind, target, with_bounds=False):
    while len(binary) % 4:
        binary.append(0)
    data = np.ascontiguousarray(array).tobytes()
    view = {'buffer': 0, 'byteOffset': len(binary), 'byteLength': len(data), 'target': target}
    binary.extend(data)
    document['bufferViews'].append(view)
    accessor = {'bufferView': len(document['bufferViews']) - 1, 'componentType': comp_type,
                'count': int(array.shape[0]), 'type': kind}
    if with_bounds:
        accessor['min'] = [float(v) for v in array.min(axis=0)]
        accessor['max'] = [float(v) for v in array.max(axis=0)]
    document['accessors'].append(accessor)
    return len(document['accessors']) - 1


def decimate_primitive(positions, uvs, joints, weights, indices, ratio):
    # Weld by position so the decimator sees one connected surface; UV seams survive as per-corner UVs.
    keys = {}
    welded = []
    remap = np.zeros(len(positions), dtype=np.int64)
    for i, p in enumerate(positions):
        key = (round(float(p[0]), 5), round(float(p[1]), 5), round(float(p[2]), 5))
        if key not in keys:
            keys[key] = len(welded)
            welded.append(i)
        remap[i] = keys[key]
    mesh = bpy.data.meshes.new('gun')
    verts = [tuple(float(c) for c in positions[i]) for i in welded]
    faces = []
    corner_source = []
    for t in range(0, len(indices), 3):
        tri = [int(indices[t + k]) for k in range(3)]
        face = tuple(int(remap[v]) for v in tri)
        if len(set(face)) == 3:
            faces.append(face)
            corner_source.extend(tri)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    uv_layer = mesh.uv_layers.new(name='UVMap')
    for loop in mesh.loops:
        source = corner_source[loop.index]
        uv_layer.data[loop.index].uv = (float(uvs[source][0]), float(uvs[source][1]))
    obj = bpy.data.objects.new('gun', mesh)
    bpy.context.collection.objects.link(obj)
    groups = {}
    for new_index, old_index in enumerate(welded):
        for slot in range(4):
            weight = float(weights[old_index][slot])
            if weight <= 0.0:
                continue
            joint = int(joints[old_index][slot])
            if joint not in groups:
                groups[joint] = obj.vertex_groups.new(name='j%d' % joint)
            groups[joint].add([new_index], weight, 'ADD')
    modifier = obj.modifiers.new('d', 'DECIMATE')
    modifier.decimate_type = 'COLLAPSE'
    modifier.ratio = ratio
    modifier.use_collapse_triangulate = True
    modifier.delimit = {'UV'}
    ev = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    out = ev.to_mesh()
    out.calc_loop_triangles()
    out_uv = out.uv_layers['UVMap'].data
    vertex_table = {}
    new_positions, new_uvs, new_joints, new_weights, new_indices = [], [], [], [], []
    for tri in out.loop_triangles:
        for loop_index in tri.loops:
            vi = out.loops[loop_index].vertex_index
            uv = out_uv[loop_index].uv
            key = (vi, round(uv[0], 5), round(uv[1], 5))
            if key not in vertex_table:
                vertex_table[key] = len(new_positions)
                v = out.vertices[vi]
                new_positions.append((v.co.x, v.co.y, v.co.z))
                new_uvs.append((uv[0], uv[1]))
                influences = sorted(((g.weight, g.group) for g in v.groups), reverse=True)[:4]
                js = [int(obj.vertex_groups[g].name[1:]) for _, g in influences]
                ws = [w for w, _ in influences]
                total = sum(ws) or 1.0
                ws = [w / total for w in ws]
                while len(js) < 4:
                    js.append(0)
                    ws.append(0.0)
                new_joints.append(js)
                new_weights.append(ws)
            new_indices.append(vertex_table[key])
    # Geometric error: original vertices against the decimated surface.
    bm = bmesh.new()
    bm.from_mesh(out)
    bvh = BVHTree.FromBMesh(bm)
    errors = []
    for v in verts:
        found = bvh.find_nearest(v)
        errors.append(found[3] if found and found[3] is not None else 0.0)
    bm.free()
    ev.to_mesh_clear()
    bpy.data.objects.remove(obj)
    bpy.data.meshes.remove(mesh)
    return (np.array(new_positions, dtype=np.float32), np.array(new_uvs, dtype=np.float32),
            np.array(new_joints, dtype=np.uint16), np.array(new_weights, dtype=np.float32),
            np.array(new_indices, dtype=np.uint16), (max(errors) if errors else 0.0))


def build_lod(source, target, ratio):
    document, binary = read_glb(source)
    report = {'source': str(source), 'primitives': []}
    for mesh in document['meshes']:
        for primitive in mesh['primitives']:
            attributes = primitive['attributes']
            indices = read_accessor(document, binary, primitive['indices']).reshape(-1)
            if len(indices) <= MIN_INDICES or 'JOINTS_0' not in attributes:
                report['primitives'].append({'indices_before': int(len(indices)),
                                             'indices_after': int(len(indices)), 'kept': True})
                continue
            positions = read_accessor(document, binary, attributes['POSITION'])
            uvs = read_accessor(document, binary, attributes['TEXCOORD_0'])
            joints = read_accessor(document, binary, attributes['JOINTS_0'])
            weight_accessor = document['accessors'][attributes['WEIGHTS_0']]
            weights = read_accessor(document, binary, attributes['WEIGHTS_0']).astype(np.float32)
            if weight_accessor.get('normalized'):
                weights /= float(np.iinfo(COMPONENT[weight_accessor['componentType']]).max)
            new_pos, new_uv, new_j, new_w, new_i, error = decimate_primitive(
                positions, uvs, joints, weights, indices, ratio)
            normals = np.zeros_like(new_pos)
            for t in range(0, len(new_i), 3):
                a, b, c = new_pos[new_i[t]], new_pos[new_i[t + 1]], new_pos[new_i[t + 2]]
                n = np.cross(b - a, c - a)
                for k in range(3):
                    normals[new_i[t + k]] += n
            lengths = np.linalg.norm(normals, axis=1, keepdims=True)
            lengths[lengths == 0] = 1
            normals = (normals / lengths).astype(np.float32)
            attributes['POSITION'] = add_accessor(document, binary, new_pos, 5126, 'VEC3', 34962, True)
            attributes['NORMAL'] = add_accessor(document, binary, normals, 5126, 'VEC3', 34962)
            attributes['TEXCOORD_0'] = add_accessor(document, binary, new_uv, 5126, 'VEC2', 34962)
            attributes['JOINTS_0'] = add_accessor(document, binary, new_j, 5123, 'VEC4', 34962)
            attributes['WEIGHTS_0'] = add_accessor(document, binary, new_w, 5126, 'VEC4', 34962)
            primitive['indices'] = add_accessor(document, binary, new_i.reshape(-1, 1), 5123, 'SCALAR', 34963)
            extent = float(np.max(positions.max(axis=0) - positions.min(axis=0)))
            report['primitives'].append({'indices_before': int(len(indices)), 'indices_after': int(len(new_i)),
                                         'max_error': float(error), 'gun_extent': extent})
    write_glb(target, document, binary)
    report['target'] = str(target)
    return report


def main():
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    ratio = float(args[args.index('--ratio') + 1]) if '--ratio' in args else 0.35
    name = args[args.index('--name') + 1] if '--name' in args else 'gun_lod.glb'
    max_error = float(args[args.index('--max-error') + 1]) if '--max-error' in args else None
    ratios = [float(v) for v in args[args.index('--ratios') + 1].split(',')] if '--ratios' in args else [ratio]
    catalog = json.loads((ROOT / 'assets/weapons/catalog.json').read_text())
    weapons = catalog if isinstance(catalog, list) else catalog.get('weapons', [])
    done, reports = set(), []
    for weapon in weapons:
        path = weapon.get('gun_animations')
        if not path or path in done or not path.endswith('/gun.glb'):
            continue
        done.add(path)
        source = ROOT / path.replace('res://', '')
        target = source.with_name(name)
        # Per gun, the lowest ratio whose worst vertex error (metres) stays within the limit.
        report = None
        for candidate in sorted(ratios):
            report = build_lod(source, target, candidate)
            report['ratio'] = candidate
            worst = max([p.get('max_error', 0.0) for p in report['primitives']] or [0.0])
            if max_error is None or worst <= max_error:
                break
        reports.append(report)
        before = sum(p['indices_before'] for p in reports[-1]['primitives'])
        after = sum(p['indices_after'] for p in reports[-1]['primitives'])
        print('LOD', source.parent.name, before, '->', after, flush=True)
    (ROOT / ('logs/' + name.replace('.glb', '') + '_report.json')).write_text(json.dumps(reports, indent=1))
    print('DONE', len(reports))


main()
