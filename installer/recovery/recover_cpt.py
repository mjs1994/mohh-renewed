"""Decode baked PSP GE draws and transforms from MOH Heroes CPT files.

Uses the original draw lists, not guessed transforms from stripped model names.
Writes a self-contained diagnostic glTF; unresolved textures remain explicit.
"""
from pathlib import Path
import argparse
import collections
import json
import math
import re
import struct
from functools import lru_cache
from eagl_models import png


def u32(b, o):
    return struct.unpack_from('<I', b, o)[0]


def f24(v):
    return struct.unpack('<f', struct.pack('<I', v << 8))[0]


def transform(p, matrix):
    return [sum(p[j] * matrix[j*3+i] for j in range(3)) + matrix[9+i] for i in range(3)]


IDENTITY = [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]


def attributes(vtype):
    definitions = [('weights', (vtype >> 9) & 3, ((vtype >> 14) & 7)+1),
                   ('uv', vtype & 3, 2), ('color', (vtype >> 2) & 7, 1),
                   ('normal', (vtype >> 5) & 3, 3), ('position', (vtype >> 7) & 3, 3)]
    offset, alignment, result = 0, 1, {}
    for name, kind, count in definitions:
        if not kind:
            continue
        if name == 'color':
            if kind not in (4, 5, 6, 7):
                raise ValueError('Invalid vertex color type')
            size = 4 if kind == 7 else 2
            fmt = 'I' if kind == 7 else 'H'
        else:
            size = (0, 1, 2, 4)[kind]
            fmt = ('', 'B', 'H', 'f')[kind] if name in ('weights', 'uv') else ('', 'b', 'h', 'f')[kind]
        offset = (offset+size-1)//size*size
        result[name] = (offset, fmt, count, kind)
        offset += size*count
        alignment = max(alignment, size)
    return result, (offset+alignment-1)//alignment*alignment


@lru_cache(maxsize=256)
def texture_tables(data):
    # Shader GE pointers and texture handles are already relocated. Resolve them
    # using the model's retained name pointer and material-tag records.
    identity = struct.pack('<16f', 1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1)
    names = list(re.finditer(rb'[12]_[0-9]{3}_(?:Skybox_)?Art_[A-Za-z0-9_]+\0', data))
    for m in re.finditer(re.escape(identity), data):
        model = m.start()-12
        if model < 0 or model+0xd0 > len(data):
            continue
        for name in names:
            base = u32(data, model+0xb4)-name.start()
            if base != 0 and not 0x08000000 < base < 0x20000000:
                continue
            table = {}
            for o in range(0, len(data)-16, 4):
                ptr, one, texture, flags = struct.unpack_from('<4I', data, o)
                tag_offset = ptr-base
                if one == 1 and 0 <= tag_offset < len(data)-4 and data[tag_offset+4] == 0:
                    tag = data[tag_offset:tag_offset+4]
                    if all(32 <= c < 127 for c in tag):
                        table[texture] = tag.decode('ascii')
            if table:
                return base, table
    return 0, {}


def texture_for_program(data, program):
    base, table = texture_tables(data)
    pointer = struct.pack('<I',base+program)
    for match in re.finditer(re.escape(pointer), data):
        ref = match.start()
        if ref%4: continue
        for i in range(ref+4, min(ref+0x48,len(data)-4),4):
            if u32(data,i) in table:
                return table[u32(data,i)]
    return None


def decode(cpt, stream_index=0):
    b = cpt.read_bytes()
    if u32(b, 0) != 38 or u32(b, 4) != len(b):
        raise ValueError('Unexpected CPT version/size')
    origin = 0x80
    elf_starts = [m.start() for m in re.finditer(b'\x7fELF\x01\x01\x01', b)]
    # All original baked stream entry points precede the embedded model resources.
    starts = [origin+u32(b, origin+o) for o in (0x10,0x24)]
    starts = sorted(set(o for o in starts if origin+0x48 <= o < elf_starts[0] and u32(b,o) >> 24 >= 0x10))
    if not starts:
        raise ValueError('No baked draw stream')
    # The two streams draw the same geometry with different render state. Use
    # one pass in glTF; applying both causes duplicate coplanar faces.
    starts = starts[stream_index:stream_index+1]
    programs, draws = {}, []
    for start in starts:
        bone, world = IDENTITY[:], IDENTITY[:]
        bone_index, world_index = 0, 0
        for o in range(start, elf_starts[0], 4):
            word = u32(b,o); command, value = word >> 24, word & 0xffffff
            if command == 0x0b:
                break
            if command == 0x2a:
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
                draws.append({'vertices':vertices,'faces':program['faces'],'texture':program['texture'], 'bone':bone[:], 'world':world[:], 'target':target})
    return draws


def write_glb(draws, texture_dir, output):
    blob, views, accessors, images, textures, materials = bytearray(), [], [], [], [], []
    def store(data):
        while len(blob)%4: blob.append(0)
        offset=len(blob); blob.extend(data)
        views.append({'buffer':0,'byteOffset':offset,'byteLength':len(data)})
        return len(views)-1
    def accessor(values, fmt, component, kind):
        view = store(b''.join(struct.pack('<'+fmt,*v) for v in values))
        entry={'bufferView':view,'componentType':component,'count':len(values),'type':kind}
        if kind == 'VEC3':
            entry['min']=[min(p[i] for p in values) for i in range(3)]
            entry['max']=[max(p[i] for p in values) for i in range(3)]
        accessors.append(entry);return len(accessors)-1
    catalog=json.loads((texture_dir/'manifest.json').read_text())
    bytag={e['tag']:texture_dir/e['png'] for e in catalog if 'png' in e}
    groups=collections.defaultdict(list)
    for draw in draws:groups[draw.get('material',draw['texture'])].append(draw)
    primitives=[]
    for material_name, group in groups.items():
        tag=group[0]['texture']
        mat={'name':material_name or 'VertexColor','doubleSided':True,'pbrMetallicRoughness':{'metallicFactor':0,'roughnessFactor':1},'extensions':{'KHR_materials_unlit':{}}}
        if tag in bytag:
            images.append({'bufferView':store(bytag[tag].read_bytes()),'mimeType':'image/png'})
            textures.append({'source':len(images)-1,'sampler':0})
            mat['pbrMetallicRoughness']['baseColorTexture']={'index':len(textures)-1}
            mat['alphaMode']='MASK';mat['alphaCutoff']=0.4
        elif tag is not None:mat['pbrMetallicRoughness']['baseColorFactor']=[0.7,0.3,0.7,1]
        materials.append(mat)
        vs,uvs,colors=[],[],[]
        for draw in group:
            for face in draw['faces']:
                points=[draw['vertices'][i] for i in face]
                # Discard only zero-area strip connector triangles.
                a,b,c=[p['position'] for p in points]
                d=[b[i]-a[i] for i in range(3)];e=[c[i]-a[i] for i in range(3)]
                area=[d[1]*e[2]-d[2]*e[1],d[2]*e[0]-d[0]*e[2],d[0]*e[1]-d[1]*e[0]]
                if sum(v*v for v in area)<1e-14:continue
                for p in points:
                    vs.append(p['position']);uvs.append(p.get('uv',[0,0]));colors.append(p.get('color',[1,1,1,1]))
        if vs:
            primitives.append({'attributes':{'POSITION':accessor(vs,'3f',5126,'VEC3'),'TEXCOORD_0':accessor(uvs,'2f',5126,'VEC2'),'COLOR_0':accessor(colors,'4f',5126,'VEC4')},'material':len(materials)-1,'mode':4})
    doc={'asset':{'version':'2.0','generator':'MOH Heroes original CPT recovery'},'extensionsUsed':['KHR_materials_unlit'],'buffers':[{'byteLength':len(blob)}],'bufferViews':views,'accessors':accessors,'images':images,'textures':textures,'samplers':[{'magFilter':9728,'minFilter':9728,'wrapS':10497,'wrapT':10497}],'materials':materials,'meshes':[{'primitives':primitives}],'nodes':[{'mesh':0,'name':output.stem}],'scenes':[{'nodes':[0]}],'scene':0}
    js=json.dumps(doc,separators=(',',':')).encode();js+=b' '*((-len(js))%4)
    blob+=b'\0'*((-len(blob))%4)
    out=struct.pack('<3I',0x46546c67,2,12+8+len(js)+8+len(blob))+struct.pack('<2I',len(js),0x4e4f534a)+js+struct.pack('<2I',len(blob),0x004e4942)+blob
    output.parent.mkdir(parents=True,exist_ok=True);output.write_bytes(out)
    points=[v['position'] for d in draws for v in d['vertices']]
    tags={d['texture'] for d in draws}
    result={'draws':len(draws),'triangles':sum(len(d['faces']) for d in draws),'textures':sorted(str(t) for t in tags),'unresolved_texture_tags':[t for t in tags if t is not None and t not in bytag],'bounds':[[min(v[i] for v in points) for i in range(3)],[max(v[i] for v in points) for i in range(3)]]}
    output.with_suffix('.recovery.json').write_text(json.dumps(result,indent=2));print(json.dumps(result,indent=2))


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('cpt',type=Path);p.add_argument('textures',type=Path);p.add_argument('output',type=Path)
    a=p.parse_args()
    sources=sorted(a.cpt.rglob('*.cpt')) if a.cpt.is_dir() else [a.cpt]
    draws=[]
    for source in sources:draws.extend(decode(source))
    write_glb(draws,a.textures,a.output)
