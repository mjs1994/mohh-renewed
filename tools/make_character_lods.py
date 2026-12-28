"""Generate third-person body LODs (<uniform>_lod.glb) for single-mesh uniforms.

Run with Blender as the simplifier:
    blender --background --python tools/make_character_lods.py -- [--max-error 0.03] \\
        [--ratios 0.2,0.25,0.3,0.4,0.5]

33 of the 35 uniforms ship one ~3.4k-index body mesh (only the two "infantry" uniforms have the
original LOD1/2/3). At bot distances on the Vita that is far more triangles than pixels. Each body
is decimated as ONE welded mesh (so neighbouring parts such as sleeve/hand stay joined) with
material and UV seams protected. Per uniform the lowest ratio whose worst vertex error stays within
--max-error metres is used. Primitive order and count are preserved (surface indices, e.g. the TNT
accessory mask, keep working) and primitives under MIN_INDICES (the accessory) are not touched.
Skeleton, skin, materials and textures are untouched. Source GLBs are read-only; output is
assets/characters/models/<id>_lod.glb plus logs/character_lod_report.json.
"""
import sys
from pathlib import Path

import bpy
import bmesh
import json
import numpy as np
from mathutils.bvhtree import BVHTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
import glb_lod_common as glb  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
MIN_INDICES = 100


def decimate_body(parts, ratio):
    """parts: list of dicts with positions, uvs, joints, weights, indices for each primitive to decimate.
    Returns (per-part result list or None entries, worst vertex error in metres)."""
    keys = {}
    welded_source = []   # first (part, vertex) per welded vertex, for joints/weights
    verts = []
    remaps = []
    for pi, part in enumerate(parts):
        remap = np.zeros(len(part['positions']), dtype=np.int64)
        for i, p in enumerate(part['positions']):
            key = (round(float(p[0]), 5), round(float(p[1]), 5), round(float(p[2]), 5))
            if key not in keys:
                keys[key] = len(verts)
                verts.append((float(p[0]), float(p[1]), float(p[2])))
                welded_source.append((pi, i))
            remap[i] = keys[key]
        remaps.append(remap)
    faces, face_part, corner_source = [], [], []
    for pi, part in enumerate(parts):
        idx = part['indices']
        for t in range(0, len(idx), 3):
            tri = [int(idx[t + k]) for k in range(3)]
            face = tuple(int(remaps[pi][v]) for v in tri)
            if len(set(face)) == 3:
                faces.append(face)
                face_part.append(pi)
                corner_source.extend((pi, v) for v in tri)
    mesh = bpy.data.meshes.new('body')
    mesh.from_pydata(verts, [], faces)
    for pi in range(len(parts)):
        mesh.materials.append(bpy.data.materials.new('part%d' % pi))
    for poly, pi in zip(mesh.polygons, face_part):
        poly.material_index = pi
    uv_layer = mesh.uv_layers.new(name='UVMap')
    for loop in mesh.loops:
        pi, v = corner_source[loop.index]
        uv = parts[pi]['uvs'][v]
        uv_layer.data[loop.index].uv = (float(uv[0]), float(uv[1]))
    mesh.update()
    obj = bpy.data.objects.new('body', mesh)
    bpy.context.collection.objects.link(obj)
    groups = {}
    for new_index, (pi, v) in enumerate(welded_source):
        for slot in range(4):
            weight = float(parts[pi]['weights'][v][slot])
            if weight <= 0.0:
                continue
            joint = int(parts[pi]['joints'][v][slot])
            if joint not in groups:
                groups[joint] = obj.vertex_groups.new(name='j%d' % joint)
            groups[joint].add([new_index], weight, 'ADD')
    modifier = obj.modifiers.new('d', 'DECIMATE')
    modifier.decimate_type = 'COLLAPSE'
    modifier.ratio = ratio
    modifier.use_collapse_triangulate = True
    modifier.delimit = {'MATERIAL', 'UV'}
    ev = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    out = ev.to_mesh()
    out.calc_loop_triangles()
    out_uv = out.uv_layers['UVMap'].data
    tables = [dict() for _ in parts]
    lists = [dict(p=[], uv=[], j=[], w=[], i=[]) for _ in parts]
    for tri in out.loop_triangles:
        pi = out.polygons[tri.polygon_index].material_index
        for loop_index in tri.loops:
            vi = out.loops[loop_index].vertex_index
            uv = out_uv[loop_index].uv
            key = (vi, round(uv[0], 5), round(uv[1], 5))
            table = tables[pi]
            if key not in table:
                table[key] = len(lists[pi]['p'])
                v = out.vertices[vi]
                lists[pi]['p'].append((v.co.x, v.co.y, v.co.z))
                lists[pi]['uv'].append((uv[0], uv[1]))
                influences = sorted(((g.weight, g.group) for g in v.groups), reverse=True)[:4]
                js = [int(obj.vertex_groups[g].name[1:]) for _, g in influences]
                ws = [w for w, _ in influences]
                total = sum(ws)
                if total <= 0.0:
                    js, ws, total = [0], [1.0], 1.0
                ws = [w / total for w in ws]
                while len(js) < 4:
                    js.append(0)
                    ws.append(0.0)
                lists[pi]['j'].append(js)
                lists[pi]['w'].append(ws)
            lists[pi]['i'].append(table[key])
    bm = bmesh.new()
    bm.from_mesh(out)
    bvh = BVHTree.FromBMesh(bm)
    worst = 0.0
    for v in verts:
        found = bvh.find_nearest(v)
        if found and found[3] is not None:
            worst = max(worst, found[3])
    bm.free()
    ev.to_mesh_clear()
    bpy.data.objects.remove(obj)
    bpy.data.meshes.remove(mesh)
    for material in list(bpy.data.materials):
        if material.name.startswith('part'):
            bpy.data.materials.remove(material)
    results = []
    for entry in lists:
        if not entry['i']:
            results.append(None)
            continue
        results.append(dict(positions=np.array(entry['p'], dtype=np.float32), uvs=np.array(entry['uv'], dtype=np.float32),
                            joints=np.array(entry['j'], dtype=np.uint16), weights=np.array(entry['w'], dtype=np.float32),
                            indices=np.array(entry['i'], dtype=np.uint16)))
    return results, worst


def build_lod(source, target, ratios, max_error):
    document, binary = glb.read_glb(source)
    mesh = document['meshes'][0]
    primitives = mesh['primitives']
    parts, part_to_prim = [], []
    for pi, primitive in enumerate(primitives):
        attributes = primitive['attributes']
        indices = glb.read_accessor(document, binary, primitive['indices']).reshape(-1)
        if len(indices) < MIN_INDICES or 'JOINTS_0' not in attributes:
            continue
        parts.append(dict(positions=glb.read_accessor(document, binary, attributes['POSITION']),
                          uvs=glb.read_accessor(document, binary, attributes['TEXCOORD_0']),
                          joints=glb.read_accessor(document, binary, attributes['JOINTS_0']),
                          weights=glb.read_weights(document, binary, attributes['WEIGHTS_0']),
                          indices=indices))
        part_to_prim.append(pi)
    before = sum(len(p['indices']) for p in parts)
    chosen = None
    for ratio in sorted(ratios):
        results, worst = decimate_body(parts, ratio)
        complete = all(r is not None for r in results)
        chosen = (ratio, results, worst, complete)
        if complete and worst <= max_error:
            break
    ratio, results, worst, complete = chosen
    for part_index, result in enumerate(results):
        if result is None:
            continue  # a part that vanished keeps its original data
        glb.write_primitive(document, binary, primitives[part_to_prim[part_index]], result['positions'], result['uvs'],
                            result['joints'], result['weights'], result['indices'])
    after = sum(len(r['indices']) if r is not None else len(parts[i]['indices']) for i, r in enumerate(results))
    glb.write_glb(target, document, binary)
    return {'source': str(source), 'target': str(target), 'ratio': ratio, 'indices_before': int(before),
            'indices_after': int(after), 'worst_error_m': float(worst), 'all_parts_kept': bool(complete)}


def main():
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    max_error = float(args[args.index('--max-error') + 1]) if '--max-error' in args else 0.03
    ratios = [float(v) for v in args[args.index('--ratios') + 1].split(',')] if '--ratios' in args else [0.2, 0.25, 0.3, 0.4, 0.5]
    only = args[args.index('--only') + 1].split(',') if '--only' in args else None
    reports = []
    for source in sorted((ROOT / 'assets/characters/models').glob('*.glb')):
        if source.stem.endswith('_lod') or (only and source.stem not in only):
            continue
        document, _binary = glb.read_glb(source)
        if len(document['meshes']) != 1:
            print('SKIP (has its own LODs)', source.stem, flush=True)
            continue
        target = source.with_name(source.stem + '_lod.glb')
        report = build_lod(source, target, ratios, max_error)
        reports.append(report)
        print('LOD', source.stem, report['indices_before'], '->', report['indices_after'], 'ratio', report['ratio'],
              'worst_cm %.1f' % (report['worst_error_m'] * 100.0), flush=True)
    (ROOT / 'logs/character_lod_report.json').write_text(json.dumps(reports, indent=1))
    print('DONE', len(reports))


main()
