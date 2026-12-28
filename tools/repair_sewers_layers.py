"""Repair verified Sewers render layers in-place without re-exporting collision.

Standard-library equivalent of the Sewers rules in export_cpt_scenery.py, for
an existing GLB when Pillow is unavailable. Keeps original textures/vertices.
"""
from pathlib import Path
import json
import struct

ROOT = Path(__file__).resolve().parents[1]


def main():
    path = ROOT / 'assets/maps/h2_2_381/scenery.glb'
    raw = path.read_bytes()
    size = struct.unpack_from('<I', raw, 12)[0]
    document = json.loads(raw[20:20 + size])
    binary = bytearray(raw[28 + size:])

    def values(index):
        accessor = document['accessors'][index]
        view = document['bufferViews'][accessor['bufferView']]
        width = {'VEC3': 3, 'VEC4': 4, 'SCALAR': 1}[accessor['type']]
        fmt = {5126: 'f', 5125: 'I', 5123: 'H'}[accessor['componentType']]
        stride = view.get('byteStride', struct.calcsize('<' + fmt * width))
        start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
        return [struct.unpack_from('<' + fmt * width, binary, start + i * stride)
                for i in range(accessor['count'])]

    removed = 0
    layers = []
    for mesh in document['meshes']:
        for primitive in mesh['primitives']:
            material = document['materials'][primitive['material']]
            if material['name'] == 'Mat_suAj':
                positions = values(primitive['attributes']['POSITION'])
                indices = ([int(v[0]) for v in values(primitive['indices'])]
                           if 'indices' in primitive else list(range(len(positions))))
                seen, kept = set(), []
                for i in range(0, len(indices), 3):
                    face = indices[i:i + 3]
                    key = tuple(sorted(tuple(round(v, 6) for v in positions[j]) for j in face))
                    if key in seen:
                        removed += 1
                        continue
                    seen.add(key)
                    kept.extend(face)
                if len(kept) != len(indices):
                    while len(binary) % 4:
                        binary.append(0)
                    document['bufferViews'].append({'buffer': 0, 'byteOffset': len(binary),
                                                    'byteLength': len(kept) * 4, 'target': 34963})
                    binary.extend(struct.pack('<' + 'I' * len(kept), *kept))
                    document['accessors'].append({'bufferView': len(document['bufferViews']) - 1,
                                                 'componentType': 5125, 'count': len(kept), 'type': 'SCALAR'})
                    primitive['indices'] = len(document['accessors']) - 1
            if material['name'] == 'Mat_yKN7' and material.get('alphaMode') != 'BLEND':
                # Both opaque and faded yKN7 groups contain an authored
                # overlay; 26 faces coincide with 1MGG base geometry. Give
                # all groups the existing overlay shader's render-only bias.
                material['alphaMode'] = 'BLEND'
                material['name'] = 'Mat_yKN7__GE_BLEND_16__LAYER_' + str(3 + len(layers))
                material.pop('alphaCutoff', None)
                layers.append(material['name'])
    if removed or layers:
        backup = ROOT / 'scratch/sewers_before_layer_repair.glb'
        if not backup.exists():
            backup.write_bytes(raw)
        document['buffers'][0]['byteLength'] = len(binary)
        header = json.dumps(document, separators=(',', ':')).encode()
        header += b' ' * (-len(header) % 4)
        binary += b'\0' * (-len(binary) % 4)
        output = (struct.pack('<III', 0x46546c67, 2, 28 + len(header) + len(binary))
                  + struct.pack('<II', len(header), 0x4e4f534a) + header
                  + struct.pack('<II', len(binary), 0x004e4942) + binary)
        path.write_bytes(output)
    receipt = {'removed_coplanar_metal_triangles': removed, 'faded_layers_repaired': layers,
               'collision_modified': False}
    (ROOT / 'logs/sewers_layer_repair.json').write_text(json.dumps(receipt, indent=2))
    print(json.dumps(receipt))


if __name__ == '__main__':
    main()
