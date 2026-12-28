"""Shared GLB read/write helpers for the LOD tools (make_gun_lods.py, make_character_lods.py).

Only mesh primitive data is ever rewritten: new accessors/bufferViews are appended to the
binary chunk and the primitives are repointed at them. Skeleton, skin, animations, materials
and textures stay byte-for-byte as they were.
"""
import json
import struct
from pathlib import Path

import numpy as np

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


def read_weights(document, binary, accessor_index):
    """WEIGHTS_0 as float32 in 0..1 whatever the stored component type."""
    accessor = document['accessors'][accessor_index]
    weights = read_accessor(document, binary, accessor_index).astype(np.float32)
    if accessor.get('normalized'):
        weights /= float(np.iinfo(COMPONENT[accessor['componentType']]).max)
    return weights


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


def vertex_normals(positions, indices):
    normals = np.zeros_like(positions)
    for t in range(0, len(indices), 3):
        a, b, c = positions[indices[t]], positions[indices[t + 1]], positions[indices[t + 2]]
        n = np.cross(b - a, c - a)
        for k in range(3):
            normals[indices[t + k]] += n
    lengths = np.linalg.norm(normals, axis=1, keepdims=True)
    lengths[lengths == 0] = 1
    return (normals / lengths).astype(np.float32)


def write_primitive(document, binary, primitive, positions, uvs, joints, weights, indices):
    """Repoint one primitive at freshly appended attribute/index data."""
    attributes = primitive['attributes']
    attributes['POSITION'] = add_accessor(document, binary, positions, 5126, 'VEC3', 34962, True)
    attributes['NORMAL'] = add_accessor(document, binary, vertex_normals(positions, indices), 5126, 'VEC3', 34962)
    attributes['TEXCOORD_0'] = add_accessor(document, binary, uvs, 5126, 'VEC2', 34962)
    attributes['JOINTS_0'] = add_accessor(document, binary, joints, 5123, 'VEC4', 34962)
    attributes['WEIGHTS_0'] = add_accessor(document, binary, weights, 5126, 'VEC4', 34962)
    primitive['indices'] = add_accessor(document, binary, indices.reshape(-1, 1), 5123, 'SCALAR', 34963)
