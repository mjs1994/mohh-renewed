"""Experimental MOH Heroes PSP model/texture recovery from original asset data.

Exports static rest-pose OBJ geometry, UVs, normals, material references, and
separate skin-weight metadata. Does not claim to export a working skeleton.
PSP vertex declarations: https://github.com/pspdev/pspsdk/blob/master/src/gu/pspgu.h
"""
from pathlib import Path
import collections
import json
import math
import re
import struct
import zlib
from moh_assets import u32


class Elf:
    def __init__(self, data):
        if data[:7] != b'\x7fELF\x01\x01\x01':
            raise ValueError('Not ELF32 little endian')
        self.bytes = data
        h = struct.unpack_from('<16sHHIIIIIHHHHHH', data)
        if h[11] != 40 or not 0 < h[12] < 1024 or h[6] + h[12] * 40 > len(data):
            raise ValueError('Invalid ELF section table')
        self.sections = [struct.unpack_from('<10I', data, h[6] + i * 40) for i in range(h[12])]
        if any(s[1] != 8 and s[4] + s[5] > len(data) for s in self.sections):
            raise ValueError('ELF section exceeds input')
        ns = self.sections[h[13]]
        names = data[ns[4]:ns[4] + ns[5]]
        self.section_names = [names[s[0]:].split(b'\0', 1)[0].decode('ascii', 'replace') for s in self.sections]
        self.size = max([52, h[6] + h[12] * 40] + [s[4] + s[5] for s in self.sections if s[1] != 8])
        self.symbols = []
        for section in self.sections:
            if section[1] != 2:
                continue
            st = self.sections[section[6]]
            strings = data[st[4]:st[4] + st[5]]
            for i in range(section[5] // 16):
                a, value, size, info, other, index = struct.unpack_from('<IIIBBH', data, section[4] + i * 16)
                name = strings[a:].split(b'\0', 1)[0].decode('ascii', 'replace')
                self.symbols.append({'name': name, 'value': value, 'size': size, 'section': index})
        self.data_index = self.section_names.index('.data')
        s = self.sections[self.data_index]
        self.data = data[s[4]:s[4] + s[5]]
        self.relocations = {}
        for section in self.sections:
            if section[1] == 9 and section[7] == self.data_index:
                for i in range(section[5] // 8):
                    offset, info = struct.unpack_from('<II', data, section[4] + i * 8)
                    self.relocations[offset] = {'type': info & 255, 'symbol': self.symbols[info >> 8]}

    def symbols_with(self, prefix):
        return [s for s in self.symbols if s['name'].startswith(prefix)]


def carve_level(source, output):
    data = source.read_bytes()
    output.mkdir(parents=True, exist_ok=True)
    manifest = []
    for match in re.finditer(b'\x7fELF\x01\x01\x01', data):
        offset = match.start()
        try:
            elf = Elf(data[offset:])
            names = [s['name'] for s in elf.symbols_with('__Model:::')]
            label = names[0].split(':::')[-1] if names else 'unnamed'
            label = re.sub(r'[^A-Za-z0-9_.-]', '_', label)
            name = f'{offset:08x}_{label}.o'
            (output / name).write_bytes(data[offset:offset + elf.size])
            manifest.append({'offset': offset, 'size': elf.size, 'file': name, 'model_symbols': names})
        except (ValueError, IndexError, struct.error):
            continue
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2), encoding='utf8')
    return manifest


def png(path, width, height, rgba):
    def chunk(tag, payload):
        return struct.pack('>I', len(payload)) + tag + payload + struct.pack('>I', zlib.crc32(tag + payload) & 0xFFFFFFFF)
    rows = b''.join(b'\0' + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>2I5B', width, height, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


def decode_texture(data, target, palette_format=None):
    if data[:4] != b'SHPM' or u32(data, 8) != 1:
        raise ValueError('Unsupported texture container')
    image_offset = u32(data, 20)
    word = u32(data, image_offset)
    kind, image_size = word & 255, word >> 8
    width, height = struct.unpack_from('<2H', data, image_offset + 4)
    if kind not in (0x5B, 0x5C, 0x5D) or not 0 < width <= 4096 or not 0 < height <= 4096:
        raise ValueError(f'Unsupported SHPM pixel type {kind:02x}')
    bits = 32 if kind==0x5B else (4 if kind == 0x5C else 8)
    pixels = data[image_offset + 16:image_offset + image_size]
    if bits==32:
        if len(pixels)<width*height*4:raise ValueError('Truncated RGBA texture')
        swizzled = bool(u32(data, image_offset + 12) & 0x2000)
        if swizzled:
            storage_width = (width * 32 + 127) // 128 * 128 // 32
            storage_height = max(8, (height + 7) // 8 * 8)
            row_bytes = max(16, storage_width * 4)
            rgba = bytearray()
            for y in range(height):
                for x in range(width):
                    byte_x = x * 4
                    address = ((y // 8) * (row_bytes // 16) + byte_x // 16) * 128 + (y % 8) * 16 + byte_x % 16
                    if address + 4 > len(pixels):
                        raise ValueError('Swizzled texture address out of bounds')
                    rgba.extend(pixels[address:address + 4])
            png(target, width, height, rgba)
        else:
            png(target, width, height, pixels[:width * height * 4])
        return {'width':width,'height':height,'bits':bits,'tag':data[16:20].decode('ascii','replace')}
    palette_offset = image_offset + image_size
    palette_type = u32(data, palette_offset) & 255
    if palette_type not in (0x39, 0x3A, 0x3B):
        raise ValueError(f'Unsupported palette type {palette_type:02x}')
    palette_count = struct.unpack_from('<H', data, palette_offset + 4)[0]
    if not 0 < palette_count <= 1 << bits:
        raise ValueError('Invalid palette entry count')
    if palette_type == 0x3B:
        palette = data[palette_offset + 16:palette_offset + 16 + palette_count * 4]
        if len(palette) != palette_count * 4:
            raise ValueError('Truncated palette')
    else: # 0x3A: 16-bit color (RGBA 4444 / 5551)
        raw_pal = data[palette_offset + 16:palette_offset + 16 + palette_count * 2]
        if len(raw_pal) != palette_count * 2:
            raise ValueError('Truncated 16-bit palette')
        pal_format = struct.unpack_from('<H', data, palette_offset + 6)[0] if palette_format is None else palette_format
        palette = bytearray()
        for idx in range(palette_count):
            c = struct.unpack_from('<H', raw_pal, idx * 2)[0]
            if pal_format == 1: # RGBA 5551
                r = (c & 0x1F) << 3
                g = ((c >> 5) & 0x1F) << 3
                b = ((c >> 10) & 0x1F) << 3
                a = 255 if (c >> 15) else 0
            elif pal_format == 0 and palette_format is not None: # GE RGB565
                r = (c & 31) * 255 // 31
                g = ((c >> 5) & 63) * 255 // 63
                b = ((c >> 11) & 31) * 255 // 31
                a = 255
            else: # GE RGBA4444 (2); retained legacy header fallback
                r = (c & 0xF) * 17
                g = ((c >> 4) & 0xF) * 17
                b = ((c >> 8) & 0xF) * 17
                a = ((c >> 12) & 0xF) * 17
            palette.extend([r, g, b, a])
    # PSP swizzling operates on 16-byte by 8-row blocks. Storage dimensions
    # can be padded beyond the visible width and height.
    swizzled = bool(u32(data, image_offset + 12) & 0x2000)
    storage_width = ((width*bits+127)//128*128//bits) if swizzled else width
    storage_height = max(8, (height + 7) // 8 * 8) if swizzled else height
    row_bytes = max(16, storage_width * bits // 8) if swizzled else (width * bits + 7) // 8
    if row_bytes * storage_height > len(pixels):
        raise ValueError('Pixel storage dimensions exceed payload')
    rgba = bytearray()
    for y in range(height):
        for x in range(width):
            byte_x = x * bits // 8
            address = ((y // 8) * (row_bytes // 16) + byte_x // 16) * 128 + (y % 8) * 16 + byte_x % 16 if swizzled else y * row_bytes + byte_x
            if address >= len(pixels):
                raise ValueError('Swizzled texture address out of bounds')
            index = pixels[address]
            if bits == 4:
                index = (index >> ((x & 1) * 4)) & 15
            if index >= palette_count:
                raise ValueError('Pixel references missing palette entry')
            rgba.extend(palette[index * 4:index * 4 + 4])
    png(target, width, height, rgba)
    return {'width': width, 'height': height, 'bits': bits, 'tag': data[16:20].decode('ascii', 'replace')}


def carve_textures(source, output):
    data = source.read_bytes()
    output.mkdir(parents=True, exist_ok=True)
    manifest = []
    for match in re.finditer(b'SHPM', data):
        offset = match.start()
        if offset + 32 > len(data):
            continue
        size = u32(data, offset + 4)
        if not 32 <= size <= 8 * 1024 * 1024 or offset + size > len(data):
            continue
        payload = data[offset:offset + size]
        tag = re.sub(r'[^A-Za-z0-9_-]', '_', payload[16:20].decode('ascii', 'replace'))
        base = f'{offset:08x}_{tag}'
        (output / (base + '.csf')).write_bytes(payload)
        entry = {'offset': offset, 'size': size, 'tag': tag, 'raw': base + '.csf'}
        try:
            entry.update(decode_texture(payload, output / (base + '.png')))
            entry['png'] = base + '.png'
        except (ValueError, IndexError, struct.error) as error:
            entry['error'] = str(error)
        manifest.append(entry)
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2), encoding='utf8')
    return manifest


def mesh_parts(elf, model):
    data = elf.data
    # Model identity matrix followed by quantization scale and offset vectors.
    model_offset = model['value']
    scale = struct.unpack_from('<3f', data, model_offset + 0x4C)
    translation = struct.unpack_from('<3f', data, model_offset + 0x5C)
    bounds = next((s for s in elf.symbols_with('__BBOX:::') if s['name'].split(':::')[-1] == model['name'].split(':::')[-1]), None)
    bbox = list(struct.unpack_from('<6f', data, bounds['value'])) if bounds else None
    parts = []
    # Geometry program blocks are reached by explicit ELF relocations from
    # shader calls; validating the mirrored VTYPE word avoids matching vertices.
    candidates = set()
    for offset, reloc in elf.relocations.items():
        if reloc['symbol']['section'] == elf.data_index:
            candidates.add(u32(data, offset) + reloc['symbol']['value'])
    for start in sorted(candidates):
        if not 12 <= start <= len(data) - 16:
            continue
        command = u32(data, start)
        if command >> 24 != 0x12 or u32(data, start - 8) != command & 0xFFFFFF:
            continue
        stride, vtype, command_size = struct.unpack_from('<3I', data, start - 12)
        count_weights = ((vtype >> 14) & 7) + 1
        if vtype & ~0x1C000 != 0x342:
            raise ValueError(f'Unsupported vertex type {vtype:x}')
        expected_stride = ((count_weights + 1) & ~1) + 16
        if stride != expected_stride or command_size % 4 or start + command_size > len(data):
            raise ValueError('Invalid geometry program header')
        palette = struct.unpack_from('<' + str(count_weights) + 'I', data, start - 12 - count_weights * 4)
        commands = struct.unpack_from('<' + str(command_size // 4) + 'I', data, start)
        if commands[-1] != 0x0B000000:
            raise ValueError('Geometry list missing return')
        primitives = [(word >> 16 & 7, word & 65535) for word in commands if word >> 24 == 4]
        num_vertices = sum(count for _, count in primitives)
        vertex_start = start + command_size
        if vertex_start + num_vertices * stride > len(data):
            raise ValueError('Vertex data exceeds model')
        vertices, faces = [], []
        attr_offset = (count_weights + 1) & ~1
        for i in range(num_vertices):
            base = vertex_start + i * stride
            weights = [value / 128 for value in data[base:base + count_weights]]
            if abs(sum(weights) - 1.0) > 0.025:
                raise ValueError('Invalid skin-weight total')
            uv = struct.unpack_from('<2H', data, base + attr_offset)
            normal = struct.unpack_from('<3h', data, base + attr_offset + 4)
            position = struct.unpack_from('<3h', data, base + attr_offset + 10)
            vertices.append({'position': [position[k] / 32768 * scale[k] + translation[k] for k in range(3)], 'normal': [v / 32768 for v in normal], 'uv': [uv[0] / 32768 * 64 - 32, 1 - (uv[1] / 32768 * 64 - 32)], 'joints': list(palette), 'weights': weights})
        first = 0
        for mode, count in primitives:
            if mode == 4:
                for i in range(count - 2):
                    tri = [first + i, first + i + 1, first + i + 2]
                    if i & 1:
                        tri[0], tri[1] = tri[1], tri[0]
                    faces.append(tri)
            elif mode == 3 and count % 3 == 0:
                faces.extend([[first + i, first + i + 1, first + i + 2] for i in range(0, count, 3)])
            else:
                raise ValueError(f'Unsupported primitive mode {mode}')
            first += count
        shader = next((offset for offset, r in elf.relocations.items() if r['symbol']['section'] == elf.data_index and u32(data, offset) == start), None)
        texture = None
        if shader is not None:
            # Shader-call operand sequence: scale, model matrix, animation
            # matrices, texture, geometry state, draw data.
            r = elf.relocations.get(shader + 0x24)
            if r and 'TAR:::' in r['symbol']['name']:
                match = re.search(r';1=([^,;]+)', r['symbol']['name'])
                texture = match.group(1) if match else None
        parts.append({'program_offset': start, 'stride': stride, 'palette': list(palette), 'texture_tag': texture, 'vertices': vertices, 'faces': faces})
    if not parts:
        raise ValueError('No supported geometry programs')
    points = [v['position'] for p in parts for v in p['vertices']]
    actual_bbox = [min(p[k] for p in points) for k in range(3)] + [max(p[k] for p in points) for k in range(3)]
    error = max(abs(a - b) for a, b in zip(actual_bbox, bbox)) if bbox else None
    return parts, {'source_bbox': bbox, 'decoded_bbox': actual_bbox, 'bbox_max_error': error, 'scale': scale, 'translation': translation}


def export_model(source, output, textures=None):
    elf = Elf(source.read_bytes())
    models = elf.symbols_with('__Model:::')
    if len(models) != 1:
        raise ValueError('Expected exactly one named model')
    model = models[0]
    parts, metadata = mesh_parts(elf, model)
    label = re.sub(r'[^A-Za-z0-9_.-]', '_', model['name'].split(':::')[-1])
    output.mkdir(parents=True, exist_ok=True)
    lines = [f'# Recovered from {source.name}', '# Static rest pose. Skeleton/animation not exported.', f'mtllib {label}.mtl', f'o {label}']
    materials = []
    vertex_offset = 1
    for i, part in enumerate(parts):
        tag = part['texture_tag'] or f'part_{i}'
        material = f'{tag}_{i}'
        materials.extend([f'newmtl {material}', 'Kd 0.7 0.7 0.7', 'Ks 0 0 0', 'illum 1'])
        if textures and tag in textures:
            import shutil
            texture_name = tag + '.png'
            shutil.copyfile(textures[tag], output / texture_name)
            materials.append(f'map_Kd {texture_name}')
        lines.extend([f'g part_{i}_{tag}', f'usemtl {material}'])
        for vertex in part['vertices']:
            lines.append('v ' + ' '.join(f'{value:.9g}' for value in vertex['position']))
        for vertex in part['vertices']:
            lines.append('vt ' + ' '.join(f'{value:.9g}' for value in vertex['uv']))
        for vertex in part['vertices']:
            lines.append('vn ' + ' '.join(f'{value:.9g}' for value in vertex['normal']))
        for face in part['faces']:
            ids = [index + vertex_offset for index in face]
            lines.append('f ' + ' '.join(f'{index}/{index}/{index}' for index in ids))
        vertex_offset += len(part['vertices'])
    (output / (label + '.obj')).write_text('\n'.join(lines) + '\n', encoding='utf8')
    (output / (label + '.mtl')).write_text('\n'.join(materials) + '\n', encoding='utf8')
    metadata.update({'source': str(source), 'model': label, 'status': 'static rest-pose geometry; original joint indices and weights preserved separately; no skeleton', 'parts': parts})
    (output / (label + '.skin.json')).write_text(json.dumps(metadata), encoding='utf8')
    return {'model': label, 'parts': len(parts), 'vertices': sum(len(p['vertices']) for p in parts), 'triangles': sum(len(p['faces']) for p in parts), 'bbox_max_error': metadata['bbox_max_error'], 'textures': [p['texture_tag'] for p in parts]}


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    print(json.dumps(export_model(args.source, args.output), indent=2))
