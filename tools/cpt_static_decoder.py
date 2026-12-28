"""Decode a selected CPT geometry group, including groups omitted by the old exporter.

Adapted from the project research recover_cpt decoder; source dumps stay read-only.
The caller must validate the group table before selecting an origin.
"""
from pathlib import Path
import sys
import struct
import re
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "moh-heroes-research"))
from recover_cpt import u32, attributes, f24, IDENTITY, transform, texture_for_program

def decode_group(cpt, origin=0x80, stream_index=0):
    b = cpt.read_bytes()
    if u32(b, 0) != 38 or u32(b, 4) != len(b):
        raise ValueError('Unexpected CPT version/size')
    elf_starts = [m.start() for m in re.finditer(b'\x7fELF\x01\x01\x01', b)]
    # All original baked stream entry points precede the embedded model resources.
    starts = [origin+u32(b, origin+o) for o in (0x10,0x24)]
    starts = sorted(set(o for o in starts if origin+0x48 <= o < next(e for e in elf_starts if e > origin) and u32(b,o) >> 24 >= 0x10))
    if not starts:
        raise ValueError('No baked draw stream')
    # The two streams draw the same geometry with different render state. Use
    # one pass in glTF; applying both causes duplicate coplanar faces.
    starts = starts[stream_index:stream_index+1]
    programs, draws = {}, []
    for start in starts:
        bone, world = IDENTITY[:], IDENTITY[:]
        alpha_test = None
        render_state = {}
        bone_index, world_index = 0, 0
        for o in range(start, next(e for e in elf_starts if e > origin), 4):
            word = u32(b,o); command, value = word >> 24, word & 0xffffff
            if command == 0x0b:
                break
            if command in (0x21, 0x22, 0x27, 0xc9, 0xd8, 0xd9, 0xda, 0xdb, 0xdf, 0xe0, 0xe1, 0xe7):
                render_state[hex(command)] = value
            if command == 0xdb:
                alpha_test = value
            elif command == 0x2a:
                bone_index = value
            elif command == 0x2b:
                if bone_index >= 12:
                    raise ValueError('Multiple bones need an expanded decoder')
                bone[bone_index] = f24(value); bone_index += 1
            elif command == 0x3a:
                world_index = value
            elif command == 0x3b:
                if world_index >= 12:
                    raise ValueError('Invalid world matrix')
                world[world_index] = f24(value); world_index += 1
            elif command == 0x0a:
                target = origin+value
                if target not in programs:
                    stride, vtype, size = struct.unpack_from('<3I', b, target-12)
                    if not 4<=size<=65536 or size%4 or target+size>len(b):
                        raise ValueError(f'Unexpected draw target {target:x}')
                    attrs, expected_stride = attributes(vtype)
                    if stride != expected_stride or u32(b,target+size-4) != 0x0b000000:
                        raise ValueError('Invalid vertex program')
                    if vtype & 0x1800:
                        raise ValueError('Indexed geometry needs decoding')
                    cmds = struct.unpack_from('<'+str(size//4)+'I', b, target)
                    if not any(w>>24==0x12 and w&0xffffff==vtype for w in cmds):
                        raise ValueError('Geometry program has no matching VTYPE')
                    # GE BBOX commands consume eight vertex records from the
                    # same buffer. They are culling inputs, not visible faces.
                    primitives = [((w>>16&7) if w>>24 == 4 else -1, w&65535) for w in cmds if w>>24 in (4,7)]
                    count = sum(n for _,n in primitives)
                    vertices = []
                    for index in range(count):
                        at = target+size+stride*index
                        vertex = {}
                        for name, (offset, fmt, n, kind) in attrs.items():
                            values = struct.unpack_from('<'+str(n)+fmt,b,at+offset)
                            if name == 'position':
                                values = [x/(128 if kind == 1 else 32768) for x in values] if kind != 3 else list(values)
                            elif name == 'weights':
                                values = [x/(128 if kind == 1 else 32768) for x in values] if kind != 3 else list(values)
                                if len(values) != 1 or abs(values[0]-1)>0.01:
                                    raise ValueError('Unexpected static map weights')
                            elif name == 'uv' and kind != 3:
                                values = [x/(128 if kind == 1 else 32768)*64-32 for x in values]
                            elif name == 'color':
                                v = values[0]
                                if kind == 7: values = [(v>>(8*i)&255)/255 for i in range(4)]
                                elif kind == 5: values = [(v>>(5*i)&31)/31 for i in range(3)] + [(v>>15)&1]
                                elif kind == 6: values = [(v>>(4*i)&15)/15 for i in range(4)]
                                elif kind == 4: values = [(v&31)/31, ((v>>5)&63)/63, ((v>>11)&31)/31, 1.0]
                                else: raise ValueError('Unhandled packed color')
                            vertex[name] = values
                        vertices.append(vertex)
                    faces, first = [], 0
                    for mode,n in primitives:
                        if mode == -1:
                            pass
                        elif mode == 4:
                            faces.extend(([first+i+1,first+i,first+i+2] if i&1 else [first+i,first+i+1,first+i+2]) for i in range(n-2))
                        elif mode == 3 and n%3 == 0:
                            faces.extend([first+i,first+i+1,first+i+2] for i in range(0,n,3))
                        else: raise ValueError(f'Unsupported primitive {mode}')
                        first += n
                    owner = max(e for e in elf_starts if e < target)
                    next_owner = next((e for e in elf_starts if e > owner),len(b))
                    data = b[owner+64:next_owner]
                    tag = texture_for_program(data, target-owner-64)
                    programs[target] = {'vertices':vertices,'faces':faces,'texture':tag}
                program = programs[target]
                vertices = []
                for source in program['vertices']:
                    vertex = dict(source)
                    p = transform(transform(source['position'], bone) if 'weights' in source else source['position'], world)
                    vertex['position'] = [p[0],p[2],-p[1]]
                    vertices.append(vertex)
                state = dict(render_state)
                size = u32(b, target - 4)
                for at in range(target, target + size, 4):
                    word = u32(b, at)
                    if word >> 24 in (0x21, 0x22, 0x27, 0xc9, 0xd8, 0xd9, 0xda, 0xdb, 0xdf, 0xe0, 0xe1, 0xe7):
                        state[hex(word >> 24)] = word & 0xffffff
                draws.append({'vertices':vertices,'faces':program['faces'],'texture':program['texture'], 'bone':bone[:], 'world':world[:], 'target':target, 'alpha_test':alpha_test, 'render_state':state})
    return draws
