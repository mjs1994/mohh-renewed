"""Bring back soft edges the first Heroes 1 map export lost: python tools/restore_fades.py [--check] [map ...]

The original lays dirt, puddles and stains over the ground and lets them fade out through the transparency of their corners. The
export kept those values but marked the materials as cut-outs, so they ended in a hard edge at half strength. Faces with such
corners go into a blended layer of their own, as tools/mohh2/export_cpt_scenery.py already does for Heroes 2. Every one of them
lies on a solid face. The Heroes 2 exporter kept a texture with holes as a cut-out even where its corners fade (burn marks,
shadows, rubble): there only faces with a solid one behind them are blended, fences and plants stay cut out. Run tools/bake_maps.py for the changed maps afterwards. Originals are kept once in scratch/fade_backup/.
"""
import copy
import sys

import numpy as np

from fix_coplanar_surfaces import MAPS, ROOT, Glb, handled

BACKUP = ROOT / 'scratch/fade_backup'
FULL = 0.97


def faces(glb, primitive):
    count = glb.doc['accessors'][primitive['attributes']['POSITION']]['count']
    return (glb.read(primitive['indices']).ravel().astype(int) if 'indices' in primitive else np.arange(count)).reshape(-1, 3)


def faded(glb, primitive):
    if 'COLOR_0' not in primitive['attributes']:
        return None
    colour = glb.read(primitive['attributes']['COLOR_0'])
    if colour.shape[1] < 4:
        return None
    alpha = colour[:, 3] / (1.0 if colour.dtype.kind == 'f' else np.iinfo(colour.dtype).max)
    return alpha[faces(glb, primitive)].min(1) < FULL


def solid_faces(glb):
    """Corners of every face that neither fades nor blends, in the map's own space."""
    out = []
    for m, matrix in glb.world():
        matrix = np.array(matrix)
        for primitive in glb.doc['meshes'][m]['primitives']:
            if glb.doc['materials'][primitive['material']].get('alphaMode') == 'BLEND':
                continue
            soft = faded(glb, primitive)
            place = glb.read(primitive['attributes']['POSITION']).astype(float) @ matrix[:3, :3].T + matrix[:3, 3]
            index = faces(glb, primitive)
            out.append(place[index if soft is None else index[~soft]])
    return np.concatenate(out)


def lying(triangles, solid, reach=0.5):
    """Which of the triangles have a solid face within reach behind or before their middle."""
    first, second = solid[:, 1] - solid[:, 0], solid[:, 2] - solid[:, 0]
    low, high = solid.min(1) - reach, solid.max(1) + reach
    found = np.zeros(len(triangles), bool)
    for i, corners in enumerate(triangles):
        middle, normal = corners.mean(0), np.cross(corners[1] - corners[0], corners[2] - corners[0])
        size = np.linalg.norm(normal)
        near = ((low <= middle) & (high >= middle)).all(1)
        if size < 1e-9 or not near.any():
            continue
        normal /= size
        a, b = first[near], second[near]
        h = np.cross(normal, b)
        det = (a * h).sum(1)
        ok = np.abs(det) > 1e-9
        f = 1 / np.where(ok, det, 1)
        s = middle - solid[near, 0]
        u, q = f * (s * h).sum(1), np.cross(s, a)
        v, t = f * (q @ normal), f * (b * q).sum(1)
        found[i] = (ok & (u >= -1e-4) & (v >= -1e-4) & (u + v <= 1.0001) & (np.abs(t) < reach)).any()
    return found


def restore(map_id, check=False):
    path = MAPS / map_id / 'scenery.glb'
    glb = Glb(path)
    changes, made, total = {}, {}, 0
    second = map_id.startswith('h2_')
    solid = solid_faces(glb) if second else None
    places = {m: np.array(matrix) for m, matrix in glb.world()}
    for m, mesh in enumerate(glb.doc['meshes']):
        for n in range(len(mesh['primitives'])):
            primitive = mesh['primitives'][n]
            old = primitive.get('material')
            if old is None or handled(glb.doc['materials'][old]['name'], map_id):
                continue
            soft = faded(glb, primitive)
            if soft is None or not soft.any():
                continue
            if second:
                if glb.doc['materials'][old].get('alphaMode') != 'MASK' or m not in places:
                    continue
                place = glb.read(primitive['attributes']['POSITION']).astype(float) @ places[m][:3, :3].T + places[m][:3, 3]
                where = np.where(soft)[0]
                soft[where] = lying(place[faces(glb, primitive)[where]], solid)
                if not soft.any():
                    continue
            total += int(soft.sum())
            if check:
                continue
            if old not in made:
                material = copy.deepcopy(glb.doc['materials'][old])
                material['name'] += '__GE_BLEND_0__LAYER_%d' % (60 + len(made))
                material['alphaMode'] = 'BLEND'
                material.pop('alphaCutoff', None)
                glb.doc['materials'].append(material)
                made[old] = len(glb.doc['materials']) - 1
            index = faces(glb, primitive)
            data = {name: glb.read(accessor) for name, accessor in primitive['attributes'].items()}

            def part(pick):
                used, inverse = np.unique(index[pick].ravel(), return_inverse=True)
                return dict({name: rows[used] for name, rows in data.items()}, indices=inverse.reshape(-1))

            if soft.all():
                primitive['material'] = made[old]
                continue
            changes[m, n] = part(~soft)
            fresh = copy.deepcopy(primitive)
            fresh['material'] = made[old]
            mesh['primitives'].append(fresh)
            changes[m, len(mesh['primitives']) - 1] = part(soft)
    if made:
        keep = BACKUP / map_id / path.name
        if not keep.exists():
            keep.parent.mkdir(parents=True, exist_ok=True)
            keep.write_bytes(path.read_bytes())
        glb.save(changes)
    return total


def main():
    check = '--check' in sys.argv
    maps = [a for a in sys.argv[1:] if not a.startswith('--')] or sorted(p.name for p in MAPS.glob('*2_*') if (p / 'scenery.glb').exists())
    left = 0
    for map_id in maps:
        count = restore(map_id, check)
        left += count
        print(map_id, count, 'faces', 'still without their fade' if check else 'blended')
    return int(check and left > 0)


if __name__ == '__main__':
    sys.exit(main())
