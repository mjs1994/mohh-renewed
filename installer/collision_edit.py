"""The author's changes to Holland Bridge's collision, kept as changes only.
  python installer/collision_edit.py make COLLISION.bin EDITED.glb CHANGES.json     (author)
  python installer/collision_edit.py apply COLLISION.bin CHANGES.json EDITED.glb    (player)
CHANGES.json names removed triangles by their number on the player's own disc. An added one gives, for each corner, the number of an original
point or the place of a new one."""
import collections, hashlib, json, math, struct, sys
from pathlib import Path

NEAR = 0.006   # Blender's rounding on the way out and in


def original(path):
    data = Path(path).read_bytes()
    magic, _, points, faces = struct.unpack_from("<4s3I", data)
    if magic != b"MHCM": raise ValueError("Not a collision file")
    return ([struct.unpack_from("<3f", data, 16 + i * 12) for i in range(points)], [struct.unpack_from("<4H", data, 16 + points * 12 + i * 8) for i in range(faces)])


def edited(path):
    data = Path(path).read_bytes()
    size = struct.unpack_from("<I", data, 12)[0]
    doc, blob = json.loads(data[20:20 + size]), data[28 + size:]
    def read(number):
        a = doc["accessors"][number]; view = doc["bufferViews"][a["bufferView"]]
        form = "<%d%s" % ({"SCALAR": 1, "VEC3": 3}[a["type"]], {5126: "f", 5125: "I", 5123: "H", 5121: "B"}[a["componentType"]])
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0); step = view.get("byteStride") or struct.calcsize(form)
        return [struct.unpack_from(form, blob, start + i * step) for i in range(a["count"])]
    faces = []
    for mesh in doc["meshes"]:
        for part in mesh["primitives"]:
            kind = int(doc["materials"][part["material"]]["name"].split("_")[2].split(".")[0])
            places = read(part["attributes"]["POSITION"]); order = [i[0] for i in read(part["indices"])]
            faces += [(kind, [places[j] for j in order[i:i + 3]]) for i in range(0, len(order), 3)]
    return faces


def make(source, wanted, target):
    points, faces = original(source)
    kinds = sorted({face[3] for face in faces})   # the editing copy numbers the surfaces in order
    cells = collections.defaultdict(list)
    def cell(p): return tuple(math.floor(c / 0.05) for c in p)
    for i, p in enumerate(points): cells[cell(p)].append(i)
    def nearest(p):
        x, y, z = cell(p); best = None
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for dz in (-1, 0, 1):
                    for i in cells.get((x + dx, y + dy, z + dz), ()):
                        d = math.dist(points[i], p)
                        if d <= NEAR and (best is None or (d, i) < best): best = (d, i)
        return None if best is None else best[1]
    one = [nearest(p) for p in points]   # points lying on one another count as one
    left = collections.defaultdict(list)
    for number, face in enumerate(faces): left[(face[3], tuple(sorted(one[i] for i in face[:3])))].append(number)
    added = []
    for place, corners in edited(wanted):
        kind = kinds[place]
        found = [nearest(p) for p in corners]
        key = (kind, tuple(sorted(found))) if None not in found else None
        if key in left and left[key]: left[key].pop()
        else: added.append([kind] + [i if i is not None else [round(c, 4) for c in p] for i, p in zip(found, corners)])
    removed = sorted(n for numbers in left.values() for n in numbers)
    Path(target).write_text(json.dumps({"source_sha256": hashlib.sha256(Path(source).read_bytes()).hexdigest(), "removed": removed, "added": added}, separators=(",", ":")))
    print("removed", len(removed), "added", len(added), "new corners", sum(isinstance(c, list) for face in added for c in face[1:]))


def apply(source, changes, target):
    points, faces = original(source)
    changes = json.loads(Path(changes).read_text())
    if hashlib.sha256(Path(source).read_bytes()).hexdigest() != changes["source_sha256"]: raise ValueError("The changes belong to another collision")
    gone, groups = set(changes["removed"]), collections.defaultdict(list)
    for number, face in enumerate(faces):
        if number not in gone: groups[face[3]].append([points[i] for i in face[:3]])
    for kind, *corners in changes["added"]: groups[kind].append([points[c] if isinstance(c, int) else tuple(c) for c in corners])
    blob, views, accessors, parts, materials = b"", [], [], [], []
    for place, (kind, group) in enumerate(sorted(groups.items())):
        numbers, order = {}, []
        for face in group: order += [numbers.setdefault(p, len(numbers)) for p in face]
        places = list(numbers)
        for payload, extra in ((b"".join(struct.pack("<3f", *p) for p in places), {"componentType": 5126, "count": len(places), "type": "VEC3", "min": [min(p[i] for p in places) for i in range(3)], "max": [max(p[i] for p in places) for i in range(3)]}),
                               (struct.pack("<%dI" % len(order), *order), {"componentType": 5125, "count": len(order), "type": "SCALAR"})):
            views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(payload)}); accessors.append({"bufferView": len(views) - 1, **extra}); blob += payload
        parts.append({"attributes": {"POSITION": len(accessors) - 2}, "indices": len(accessors) - 1, "material": len(materials), "mode": 4})
        materials.append({"name": "Opaque_Collision_%02d" % place, "doubleSided": True})
    doc = {"asset": {"version": "2.0", "generator": "MOH Heroes collision changes"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0, "name": "collision_editable"}],
           "meshes": [{"name": "collision_editable", "primitives": parts}], "materials": materials, "buffers": [{"byteLength": len(blob)}], "bufferViews": views, "accessors": accessors}
    text = json.dumps(doc, separators=(",", ":")).encode(); text += b" " * (-len(text) % 4)
    data = struct.pack("<3I", 0x46546C67, 2, 28 + len(text) + len(blob)) + struct.pack("<2I", len(text), 0x4E4F534A) + text + struct.pack("<2I", len(blob), 0x004E4942) + blob
    target = Path(target); target.write_bytes(data)
    count = sum(map(len, groups.values()))
    target.with_suffix(".json").write_text(json.dumps({"triangles": count, "sha256": hashlib.sha256(data).hexdigest(), "source": "The disc's collision with the author's changes"}, indent=2))
    print(count, "triangles")


if __name__ == "__main__": {"make": make, "apply": apply}[sys.argv[1]](*sys.argv[2:])
