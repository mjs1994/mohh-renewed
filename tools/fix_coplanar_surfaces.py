"""Find and remove depth fighting in the drawn map models (never collision).

    python tools/fix_coplanar_surfaces.py [--check] [map ...]

Two surfaces in exactly the same plane flicker as the camera moves. The PSP drew the later one on top; a depth buffer cannot tell.
Only overlaps whose colours differ are touched:
  * solid over solid: the hidden part of the lower surface is cut away. The smaller patch counts as the one on top (a detail on a
    wall), and within one material the later triangle, as the original drew it, unless it lacks the baked light;
  * a texture with soft transparency (stains, dirt): becomes a blended layer, which the game draws with a depth offset;
  * other cut-out textures (doubled leaves, bars): one of the two is moved by 2 cm.
--check only reports. Originals are kept once in scratch/coplanar_backup/. Rebake afterwards: bake_map_visibility.py, bake_map_runtime.py.
"""
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import collections
import io
import json
import struct
import sys

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
MAPS = ROOT / 'assets/maps'
BACKUP = ROOT / 'scratch/coplanar_backup'
TYPES = {5126: '<f4', 5125: '<u4', 5123: '<u2', 5121: 'u1', 5122: '<i2', 5120: 'i1'}
WIDTH = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}
FULL = {5126: 1.0, 5123: 65535.0, 5121: 255.0}
GAP = 0.003      # metres apart that still count as one plane
SHOWS = 0.03     # mean colour difference that can be seen flickering
MARGIN = 0.001   # the cut stops this far inside the outline of what covers it, so no crack opens
BEYOND = 0.002   # and goes this far past edges inside the cover, and past every edge of a copy without baked light
NUDGE = 0.02


class Glb:
    def __init__(self, path):
        self.path = path
        raw = path.read_bytes()
        size = struct.unpack_from('<I', raw, 12)[0]
        self.doc = json.loads(raw[20:20 + size])
        self.bin = raw[28 + size:]
        self.images = []
        for image in self.doc.get('images', []):
            view = self.doc['bufferViews'][image['bufferView']]
            start = view.get('byteOffset', 0)
            with Image.open(io.BytesIO(self.bin[start:start + view['byteLength']])) as picture:
                self.images.append(np.asarray(picture.convert('RGBA')).astype(np.float32) / 255)
        self.new = {}

    def read(self, index):
        accessor = self.doc['accessors'][index]
        view = self.doc['bufferViews'][accessor['bufferView']]
        kind = np.dtype(TYPES[accessor['componentType']])
        width = WIDTH[accessor['type']]
        start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
        stride = view.get('byteStride', kind.itemsize * width)
        rows = np.frombuffer(self.bin, 'u1', stride * (accessor['count'] - 1) + kind.itemsize * width, start)
        pick = np.arange(accessor['count'])[:, None] * stride + np.arange(kind.itemsize * width)
        return rows[pick].copy().view(kind).reshape(-1, width)

    def world(self):
        """(mesh index, matrix) for every drawn mesh."""
        found = []

        def matrix(node):
            if 'matrix' in node:
                return np.array(node['matrix'], float).reshape(4, 4).T
            result = np.eye(4)
            if 'rotation' in node:
                x, y, z, w = node['rotation']
                result[:3, :3] = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                                  [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                                  [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
            if 'scale' in node:
                result[:3, :3] = result[:3, :3] * np.array(node['scale'])
            if 'translation' in node:
                result[:3, 3] = node['translation']
            return result

        def walk(index, parent):
            node = self.doc['nodes'][index]
            here = parent @ matrix(node)
            if 'mesh' in node:
                found.append((node['mesh'], here))
            for child in node.get('children', []):
                walk(child, here)

        for root in self.doc['scenes'][self.doc.get('scene', 0)]['nodes']:
            walk(root, np.eye(4))
        return found

    def texture(self, material):
        info = self.doc['materials'][material] if material is not None else {}
        slot = info.get('pbrMetallicRoughness', {}).get('baseColorTexture')
        return self.doc['textures'][slot['index']]['source'] if slot else None

    def save(self, meshes):
        """meshes: {(mesh, primitive): {attribute: rows, 'indices': rows}} replaces those primitives; unused data is dropped."""
        views, chunks, offset = [], [], 0

        def store(data, view):
            nonlocal offset
            data = bytes(data) + b'\0' * (-len(data) % 4)
            view = {k: v for k, v in view.items() if k in ('target', 'byteStride')}
            view.update(buffer=0, byteOffset=offset, byteLength=len(data))
            views.append(view)
            chunks.append(data)
            offset += len(data)
            return len(views) - 1

        replaced = {}
        accessors = []
        for (mesh, number), arrays in meshes.items():
            primitive = self.doc['meshes'][mesh]['primitives'][number]
            for name, rows in arrays.items():
                if name == 'indices':
                    entry = {'componentType': 5125, 'type': 'SCALAR', 'count': len(rows)}
                    data = rows.astype('<u4').tobytes()
                else:
                    old = self.doc['accessors'][primitive['attributes'][name]]
                    entry = {k: v for k, v in old.items() if k in ('componentType', 'type', 'normalized')}
                    entry['count'] = len(rows)
                    if name == 'POSITION':
                        entry['min'] = [float(x) for x in rows.min(0)]
                        entry['max'] = [float(x) for x in rows.max(0)]
                    data = rows.astype(TYPES[old['componentType']]).tobytes()
                    if rows.shape[1] * np.dtype(TYPES[old['componentType']]).itemsize % 4:
                        raise ValueError('Unaligned attribute ' + name)
                replaced[mesh, number, name] = (entry, data)
        accessor_map, view_map = {}, {}

        def keep(index):
            if index not in accessor_map:
                entry = dict(self.doc['accessors'][index])
                source = entry['bufferView']
                if source not in view_map:
                    view = self.doc['bufferViews'][source]
                    start = view.get('byteOffset', 0)
                    view_map[source] = store(self.bin[start:start + view['byteLength']], view)
                entry['bufferView'] = view_map[source]
                accessors.append(entry)
                accessor_map[index] = len(accessors) - 1
            return accessor_map[index]

        def add(entry, data, target):
            entry = dict(entry, bufferView=store(data, {'target': target}))
            accessors.append(entry)
            return len(accessors) - 1

        for m, mesh in enumerate(self.doc['meshes']):
            for n, primitive in enumerate(mesh['primitives']):
                for name, index in list(primitive['attributes'].items()):
                    made = replaced.get((m, n, name))
                    primitive['attributes'][name] = add(*made, 34962) if made else keep(index)
                made = replaced.get((m, n, 'indices'))
                if made:
                    primitive['indices'] = add(*made, 34963)
                elif 'indices' in primitive:
                    primitive['indices'] = keep(primitive['indices'])
        for image in self.doc.get('images', []):
            view = self.doc['bufferViews'][image['bufferView']]
            start = view.get('byteOffset', 0)
            image['bufferView'] = store(self.bin[start:start + view['byteLength']], view)
        self.doc['accessors'], self.doc['bufferViews'] = accessors, views
        self.doc['buffers'] = [{'byteLength': offset}]
        header = json.dumps(self.doc, separators=(',', ':')).encode()
        header += b' ' * (-len(header) % 4)
        self.path.write_bytes(struct.pack('<III', 0x46546C67, 2, 28 + len(header) + offset)
                              + struct.pack('<II', len(header), 0x4E4F534A) + header
                              + struct.pack('<II', offset, 0x004E4942) + b''.join(chunks))


def area(polygon):
    x, y = polygon[:, 0], polygon[:, 1]
    return 0.5 * float(np.dot(x, np.roll(y, -1)) - np.dot(y, np.roll(x, -1)))


def split(polygon, a, b):
    """The parts of a convex polygon left and right of the line a-b."""
    side = (b[0] - a[0]) * (polygon[:, 1] - a[1]) - (b[1] - a[1]) * (polygon[:, 0] - a[0])
    left, right = [], []
    for i in range(len(polygon)):
        j = (i + 1) % len(polygon)
        if side[i] >= 0:
            left.append(polygon[i])
        if side[i] <= 0:
            right.append(polygon[i])
        if side[i] * side[j] < 0:
            cut = polygon[i] + side[i] / (side[i] - side[j]) * (polygon[j] - polygon[i])
            left.append(cut)
            right.append(cut)
    return np.array(left), np.array(right)


def inside(polygon, triangle):
    if area(triangle) < 0:
        triangle = triangle[::-1]
    for i in range(3):
        polygon, _ = split(polygon, triangle[i], triangle[(i + 1) % 3])
        if len(polygon) < 3:
            return None
    return polygon


def shrunk(triangle, margins):
    """margins[k] belongs to the edge from corner k to the next."""
    if area(triangle) < 0:
        triangle, margins = triangle[::-1], [margins[1], margins[0], margins[2]]
    lines = []
    for i in range(3):
        a, b = triangle[i], triangle[(i + 1) % 3]
        along = (b - a) / max(1e-9, np.linalg.norm(b - a))
        lines.append((a + np.array([-along[1], along[0]]) * margins[i], along))
    result = []
    for i in range(3):
        (p, r), (q, s) = lines[i - 1], lines[i]
        det = r[0] * s[1] - r[1] * s[0]
        if abs(det) < 1e-6:
            return None
        t = ((q[0] - p[0]) * s[1] - (q[1] - p[1]) * s[0]) / det
        result.append(p + t * r)
    result = np.array(result)
    return result if area(result) > 1e-6 else None


def subtract(polygons, triangle):
    if area(triangle) < 0:
        triangle = triangle[::-1]
    result = []
    for polygon in polygons:
        if inside(polygon, triangle) is None:
            result.append(polygon)
            continue
        rest = polygon
        for i in range(3):
            rest, outside = split(rest, triangle[i], triangle[(i + 1) % 3])
            if len(outside) >= 3 and abs(area(outside)) > 1e-5:
                result.append(outside)
            if len(rest) < 3:
                break
    return result


def weights(triangle, points):
    a, b, c = triangle
    solved = np.linalg.solve(np.array([b - a, c - a]).T, (points - a).T).T
    return np.hstack([1 - solved.sum(1, keepdims=True), solved])


class Scene:
    """All drawn triangles of a map, with what is needed to compare two of them."""

    def __init__(self, folder):
        self.files = [Glb(p) for p in (folder / (n + '.glb') for n in
                      ('scenery', 'recovered_foliage', 'recovered_wire', 'recovered_gate')) if p.exists()]
        position, uv, colour, self.owner, self.soft, self.solid = [], [], [], [], {}, {}
        self.matrix = {}
        self.shared = set()
        for f, glb in enumerate(self.files):
            drawn = glb.world()
            times = collections.Counter(m for m, _ in drawn)
            for mesh, matrix in drawn:
                if times[mesh] > 1:
                    self.shared.add((f, mesh))
                self.matrix[f, mesh] = matrix
                for n, primitive in enumerate(glb.doc['meshes'][mesh]['primitives']):
                    if primitive.get('mode', 4) != 4:
                        continue
                    points = glb.read(primitive['attributes']['POSITION']).astype(float)
                    index = (glb.read(primitive['indices']).ravel().astype(int) if 'indices' in primitive
                             else np.arange(len(points)))
                    points = points @ matrix[:3, :3].T + matrix[:3, 3]
                    attributes = primitive['attributes']
                    tex = glb.read(attributes['TEXCOORD_0']).astype(float) if 'TEXCOORD_0' in attributes else np.zeros((len(points), 2))
                    col = np.ones((len(points), 4))
                    if 'COLOR_0' in attributes:
                        raw = glb.read(attributes['COLOR_0'])
                        col[:, :raw.shape[1]] = raw / FULL[glb.doc['accessors'][attributes['COLOR_0']]['componentType']]
                    position.append(points[index].reshape(-1, 3, 3))
                    uv.append(tex[index].reshape(-1, 3, 2))
                    colour.append(col[index].reshape(-1, 3, 4))
                    self.owner += [(f, mesh, n, t) for t in range(len(index) // 3)]
                    self._describe((f, mesh, n), glb, primitive.get('material'), col)
        self.p, self.uv, self.colour = np.concatenate(position), np.concatenate(uv), np.concatenate(colour)

    def _describe(self, key, glb, material, colour):
        image = glb.texture(material)
        alpha = glb.images[image][:, :, 3] if image is not None else np.ones((1, 1))
        self.solid[key] = bool(alpha.min() > 0.5 and colour[:, 3].min() > 0.98)
        middle = float(((alpha > 0.07) & (alpha < 0.8)).mean())
        drawn = float((alpha > 0.07).mean())
        self.soft[key] = middle > 0.4 * max(drawn, 0.01) and drawn > 0.05

    def material(self, triangle):
        f, mesh, n, _ = self.owner[triangle]
        glb = self.files[f]
        index = glb.doc['meshes'][mesh]['primitives'][n].get('material')
        return glb.doc['materials'][index]['name'] if index is not None else '?'

    def sample(self, triangle, axes, points):
        w = weights(self.p[triangle][:, axes], points)
        result = w @ self.colour[triangle]
        f, mesh, n, _ = self.owner[triangle]
        glb = self.files[f]
        image = glb.texture(glb.doc['meshes'][mesh]['primitives'][n].get('material'))
        if image is not None:
            picture = glb.images[image]
            at = w @ self.uv[triangle]
            h, width = picture.shape[:2]
            result = result * picture[np.floor(at[:, 1] * h).astype(int) % h, np.floor(at[:, 0] * width).astype(int) % width]
        return result

    def overlaps(self):
        """[(i, j, area, axes)] of coplanar pairs whose colours differ; i < j."""
        p = self.p
        normal = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
        size = np.linalg.norm(normal, axis=1)
        normal /= np.maximum(size, 1e-12)[:, None]
        axis = np.abs(normal).argmax(1)
        self.normal, self.size, self.axis = normal * np.sign(normal[np.arange(len(p)), axis])[:, None], size / 2, axis
        normal = self.normal
        centre, low, high = p.mean(1), p.min(1), p.max(1)
        cells = collections.defaultdict(list)
        for i in np.nonzero(size > 1e-5)[0]:
            a, b = (low[i] // 4).astype(int), (high[i] // 4).astype(int)
            for x in range(a[0], b[0] + 1):
                for y in range(a[1], b[1] + 1):
                    for z in range(a[2], b[2] + 1):
                        cells[x, y, z, axis[i]].append(i)
        seen, found = set(), []
        for cell in cells.values():
            cell = np.array(cell)
            for u in range(len(cell) - 1):
                i, rest = cell[u], cell[u + 1:]
                close = ((normal[rest] @ normal[i] > 0.9995) & (np.abs((centre[rest] - centre[i]) @ normal[i]) < GAP)
                         & (low[rest] < high[i] + .001).all(1) & (high[rest] > low[i] - .001).all(1))
                for j in rest[close]:
                    if (i, j) in seen:
                        continue
                    seen.add((i, j))
                    if np.abs((p[j] - centre[i]) @ normal[i]).max() > GAP * 2:
                        continue
                    axes = [k for k in range(3) if k != axis[i]]
                    common = inside(p[i][:, axes], p[j][:, axes])
                    if common is None or abs(area(common)) < 0.002:
                        continue
                    middle = common.mean(0)
                    points = np.vstack([middle[None]] + [middle + (common - middle) * k for k in (.3, .6, .85)])
                    try:
                        one, two = self.sample(i, axes, points), self.sample(j, axes, points)
                    except np.linalg.LinAlgError:
                        continue
                    both = (one[:, 3] > .07) & (two[:, 3] > .07)
                    if np.where(both, np.abs(one[:, :3] - two[:, :3]).max(1), 0).mean() < SHOWS:
                        continue
                    found.append((int(i), int(j), abs(area(common)) / max(.1, abs(normal[i][axis[i]])), axes))
        return found

    def patches(self, wanted):
        """Area of the flat same-material patch each wanted triangle belongs to."""
        groups = collections.defaultdict(list)
        for t in range(len(self.p)):
            groups[self.owner[t][:3], tuple(np.round(self.normal[t], 2) + 0.0), round(float(self.p[t][0] @ self.normal[t]), 1)].append(t)
        result = {}
        need = set(wanted)
        for members in groups.values():
            if not need.intersection(members):
                continue
            parent = {t: t for t in members}

            def top(t):
                while parent[t] != t:
                    parent[t] = parent[parent[t]]
                    t = parent[t]
                return t
            corner = {}
            for t in members:
                for point in self.p[t]:
                    key = tuple(np.round(point, 2))
                    parent[top(t)] = top(corner.setdefault(key, t))
            total = collections.Counter()
            for t in members:
                total[top(t)] += float(self.size[t])
            for t in need.intersection(members):
                result[t] = total[top(t)]
        return result


# Laid over each other in a fixed order by recovered_map.gd (_stabilize_monastery_paths).
ORDERED_AT_RUNTIME = {'h2_2_581': ('Mat_prk4', 'Mat_Ix7Y', 'Mat_LKIx')}


def handled(name, map_id=''):
    if name in ORDERED_AT_RUNTIME.get(map_id, ()):
        return True
    return '__GE_BLEND_' in name or '__GE_CUTOUT_' in name


def repair(map_id, check):
    folder = MAPS / map_id
    scene = Scene(folder)
    pairs = scene.overlaps()
    fight = [x for x in pairs if not (handled(scene.material(x[0]), map_id) or handled(scene.material(x[1]), map_id))]
    report = {'map': map_id, 'triangles': len(scene.p), 'fighting_m2': round(sum(x[2] for x in fight), 1), 'pairs': len(fight),
              'layered_m2': round(sum(x[2] for x in pairs) - sum(x[2] for x in fight), 1)}
    if check or not fight:
        return report
    patch = scene.patches([t for x in fight for t in x[:2]])
    cuts, moved = collections.defaultdict(list), {}
    # A stain lies on solid walls with a good part of its surface; leaves only touch something here and there and must keep
    # writing depth.
    stained, whole = collections.Counter(), collections.Counter()
    for t in range(len(scene.p)):
        whole[scene.owner[t][:3]] += float(scene.size[t])
    for i, j, size, _ in fight:
        a, b = scene.owner[i][:3], scene.owner[j][:3]
        for one, other in ((a, b), (b, a)):
            if one != other and scene.soft[one] and scene.solid[other] and scene.files[one[0]].path.stem == 'scenery':
                stained[one] += size
    blended = {k for k, size in stained.items() if size > 0.15 * whole[k]}
    unlit_copies = set()
    for i, j, _, axes in fight:
        a, b = scene.owner[i][:3], scene.owner[j][:3]
        if a in blended or b in blended:
            continue
        on_top, below = (j, i) if a == b or patch[j] <= patch[i] else (i, j)
        # A copy drawn without vertex colours carries no baked light and would show as a bright panel; the baked copy wins.
        if scene.material(i) == scene.material(j):
            unlit = [float(scene.colour[t][:, :3].min()) > 0.999 for t in (i, j)]
            if unlit[0] != unlit[1]:
                on_top, below = (j, i) if unlit[0] else (i, j)
                unlit_copies.add((below, on_top))
        if scene.solid[scene.owner[on_top][:3]]:
            cuts[below].append((on_top, axes))
        else:
            moved.setdefault(on_top, 1)
    skipped = 0
    edits = collections.defaultdict(lambda: {'drop': set(), 'add': []})
    for t in moved:
        if t in cuts:
            continue
        f, mesh, n, number = scene.owner[t]
        if (f, mesh) in scene.shared:
            skipped += 1
            continue
        edits[f, mesh, n]['drop'].add(number)
        edits[f, mesh, n]['add'].append((number, np.eye(3), scene.normal[t] * NUDGE))
    # A solid triangle that is itself cut must not cut the one that covers it.
    for t, covers in cuts.items():
        f, mesh, n, number = scene.owner[t]
        if (f, mesh) in scene.shared:
            skipped += 1
            continue
        axes = covers[0][1]
        flat = scene.p[t][:, axes]
        pieces = [flat if area(flat) > 0 else flat[::-1]]
        edges = [[tuple(sorted((tuple(np.round(scene.p[c][k], 3)), tuple(np.round(scene.p[c][(k + 1) % 3], 3))))) for k in range(3)]
                 for c in dict.fromkeys(c for c, _ in covers)]
        shared = collections.Counter(e for own in edges for e in own)
        for cover, own in zip(dict.fromkeys(c for c, _ in covers), edges):
            margins = [-BEYOND if (t, cover) in unlit_copies or shared[e] > 1 else MARGIN for e in own]
            smaller = shrunk(scene.p[cover][:, axes], margins)
            if smaller is not None:
                pieces = subtract(pieces, smaller)
        slot = edits[f, mesh, n]
        slot['drop'].add(number)
        for piece in pieces:
            if area(piece) < 0:
                piece = piece[::-1]
            w = weights(flat, piece)
            for k in range(1, len(piece) - 1):
                corner = w[[0, k, k + 1]]
                if area(flat) < 0:
                    corner = corner[::-1]
                if abs(area(piece[[0, k, k + 1]])) > 1e-6:
                    slot['add'].append((number, corner, None))
    for f, glb in enumerate(scene.files):
        changes = {}
        for (file, mesh, n), edit in edits.items():
            if file != f:
                continue
            primitive = glb.doc['meshes'][mesh]['primitives'][n]
            data = {name: glb.read(index) for name, index in primitive['attributes'].items()}
            count = len(data['POSITION'])
            index = (glb.read(primitive['indices']).ravel().astype(int) if 'indices' in primitive else np.arange(count)).reshape(-1, 3)
            fresh = {name: [] for name in data}
            extra = []
            back = np.linalg.inv(scene.matrix[f, mesh][:3, :3])
            for number, corner, shift in edit['add']:
                for name, rows in data.items():
                    made = corner @ rows[index[number]].astype(float)
                    if name == 'POSITION' and shift is not None:
                        made = made + back @ shift
                    if rows.dtype.kind != 'f':
                        made = np.round(made)
                    fresh[name].append(made)
                extra.append([count, count + 1, count + 2])
                count += 3
            keep = np.array([k for k in range(len(index)) if k not in edit['drop']], int)
            order = np.vstack([index[keep], np.array(extra, int).reshape(-1, 3)])
            if not len(order):
                order = index[:1] * 0
            merged = {name: np.vstack([rows] + [m.astype(rows.dtype) for m in fresh[name]]) for name, rows in data.items()}
            used, inverse = np.unique(order.ravel(), return_inverse=True)
            changes[mesh, n] = dict({name: rows[used] for name, rows in merged.items()}, indices=inverse.reshape(-1))
        layer = 40
        for file, mesh, n in sorted(blended):
            if file != f:
                continue
            material = glb.doc['materials'][glb.doc['meshes'][mesh]['primitives'][n]['material']]
            if not handled(material['name']):
                material['name'] += '__GE_BLEND_16__LAYER_%d' % layer
                material['alphaMode'] = 'BLEND'
                material.pop('alphaCutoff', None)
                layer += 1
        if changes or any(b[0] == f for b in blended):
            keep_path = BACKUP / map_id / glb.path.name
            if not keep_path.exists():
                keep_path.parent.mkdir(parents=True, exist_ok=True)
                keep_path.write_bytes(glb.path.read_bytes())
            glb.save(changes)
    report.update(cut=len(cuts), moved=len(moved), blended=sorted(
        scene.files[b[0]].doc['materials'][scene.files[b[0]].doc['meshes'][b[1]]['primitives'][b[2]]['material']]['name'] for b in blended),
        skipped_shared=skipped)
    after = Scene(folder)
    left = [x for x in after.overlaps() if not (handled(after.material(x[0]), map_id) or handled(after.material(x[1]), map_id))]
    report.update(left_m2=round(sum(x[2] for x in left), 1), triangles_after=len(after.p))
    return report


def job(arguments):
    return repair(*arguments)


def main():
    check = '--check' in sys.argv
    maps = [a for a in sys.argv[1:] if not a.startswith('--')] or sorted(p.name for p in MAPS.iterdir() if (p / 'scenery.glb').exists())
    with ProcessPoolExecutor(8) as pool:
        for report in pool.map(job, [(m, check) for m in maps]):
            print(json.dumps(report), flush=True)


if __name__ == '__main__':
    main()
