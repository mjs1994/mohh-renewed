"""Takes out the panes of the two Holland Bridge windows the author opened. The collision there is already open
(collision_edit.py); this opens what one sees, in the rain and the dusk map alike.
  python installer/window_panes.py SCENERY.glb ..."""
import json, math, struct, sys
from pathlib import Path

# The corners of each pane, in the map's own measures.
PANES = [[(-38.77, 11.12, -41.09), (-38.78, 9.62, -41.09), (-39.55, 11.12, -40.38), (-39.58, 9.62, -40.38)],
         [(-35.95, 11.12, -43.64), (-35.98, 9.62, -43.64), (-36.75, 11.12, -42.92), (-36.77, 9.62, -42.92)]]
NEAR = 0.04


def open_windows(path):
    """Returns how many triangles went: four the first time, none after that."""
    path = Path(path); data = path.read_bytes()
    size = struct.unpack_from("<I", data, 12)[0]
    doc, blob = json.loads(data[20:20 + size]), bytearray(data[28 + size:])
    def place(number):   # where an accessor's numbers start, their form and how far apart they lie
        a = doc["accessors"][number]; view = doc["bufferViews"][a["bufferView"]]
        form = "<%d%s" % ({"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]], {5126: "f", 5125: "I", 5123: "H", 5121: "B"}[a["componentType"]])
        return view.get("byteOffset", 0) + a.get("byteOffset", 0), form, view.get("byteStride") or struct.calcsize(form)
    def read(number):
        start, form, step = place(number)
        return [struct.unpack_from(form, blob, start + i * step) for i in range(doc["accessors"][number]["count"])]
    def write(number, values):   # over the start of the accessor's own bytes
        start, form, step = place(number)
        for i, value in enumerate(values): struct.pack_into(form, blob, start + i * step, *value)
        doc["accessors"][number]["count"] = len(values)
    gone = 0
    for mesh in doc["meshes"]:
        for part in mesh["primitives"]:
            points = read(part["attributes"]["POSITION"])
            order = [i[0] for i in read(part["indices"])] if "indices" in part else list(range(len(points)))
            kept = []
            for i in range(0, len(order), 3):
                face = order[i:i + 3]
                if any(all(any(math.dist(points[j], corner) <= NEAR for corner in pane) for j in face) for pane in PANES): gone += 1
                else: kept += face
            if len(kept) == len(order): continue
            if not kept: kept = [order[0]] * 3   # a surface may not be empty: one triangle without any area
            if "indices" in part: write(part["indices"], [(i,) for i in kept])
            else:
                for number in part["attributes"].values():
                    values = read(number); write(number, [values[i] for i in kept])
    if gone:
        text = json.dumps(doc, separators=(",", ":")).encode(); text += b" " * (-len(text) % 4)
        path.write_bytes(struct.pack("<3I", 0x46546C67, 2, 28 + len(text) + len(blob)) + struct.pack("<2I", len(text), 0x4E4F534A) + text
                         + struct.pack("<2I", len(blob), 0x004E4942) + bytes(blob))
    return gone


if __name__ == "__main__":
    for name in sys.argv[1:]: print(name, open_windows(name), "triangles taken out")
