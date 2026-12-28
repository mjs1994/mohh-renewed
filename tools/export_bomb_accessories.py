"""Identify disconnected TNT geometry by pelvis bounds and its red atlas pixels.

Write surface index masks without altering the recovered character GLBs.
"""
from pathlib import Path
import hashlib, io, json, struct
from PIL import Image
ROOT = Path(__file__).resolve().parents[1]

def glb(path):
    data = path.read_bytes()
    size = struct.unpack_from('<I', data, 12)[0]
    return json.loads(data[20:20+size]), data[28+size:]

def values(doc, raw, index):
    acc = doc['accessors'][index]; view = doc['bufferViews'][acc['bufferView']]
    count = {'SCALAR':1, 'VEC2':2, 'VEC3':3, 'VEC4':4}[acc['type']]
    kind = {5121:'B',5123:'H',5125:'I',5126:'f'}[acc['componentType']]
    fmt = '<'+kind*count; stride = view.get('byteStride', struct.calcsize(fmt))
    offset = view.get('byteOffset', 0)+acc.get('byteOffset', 0)
    return [struct.unpack_from(fmt, raw, offset+i*stride) for i in range(acc['count'])]

def main():
    result = {}
    for path in sorted((ROOT/'assets/characters/models').glob('*.glb')):
        doc, raw = glb(path); masks = {}
        for mi, mesh in enumerate(doc['meshes']):
            surfaces = {}
            for si, primitive in enumerate(mesh['primitives']):
                pos = values(doc, raw, primitive['attributes']['POSITION'])
                uv = values(doc, raw, primitive['attributes']['TEXCOORD_0'])
                indices = [v[0] for v in values(doc, raw, primitive['indices'])]
                parent = list(range(len(pos)))
                def root(v):
                    while parent[v] != v:
                        parent[v] = parent[parent[v]]; v = parent[v]
                    return v
                locations = {}
                for v, point in enumerate(pos):
                    key = tuple(round(n, 5) for n in point)
                    if key in locations: parent[root(v)] = root(locations[key])
                    locations[key] = v
                for i in range(0, len(indices), 3):
                    a,b,c = indices[i:i+3]; parent[root(b)] = root(a); parent[root(c)] = root(a)
                groups = {}
                for i in range(0, len(indices), 3): groups.setdefault(root(indices[i]), []).extend(indices[i:i+3])
                material = doc['materials'][primitive['material']]
                tex = material['pbrMetallicRoughness']['baseColorTexture']['index']
                image = doc['images'][doc['textures'][tex]['source']]
                view = doc['bufferViews'][image['bufferView']]; start = view.get('byteOffset',0)
                image = Image.open(io.BytesIO(raw[start:start+view['byteLength']])).convert('RGB')
                chosen = []
                # Select complete independent props only; skin-coloured body fragments
                # must never be classified from disconnected clothing triangles.
                lo = [min(point[k] for point in pos) for k in range(3)]
                hi = [max(point[k] for point in pos) for k in range(3)]
                if lo[1] > .6 and hi[1] < 1.3 and max(hi[k]-lo[k] for k in range(3)) < .4 and max(abs(lo[0]),abs(hi[0])) < .3:
                    red = total = 0
                    for i in range(0,len(indices),3):
                        points = [uv[v] for v in indices[i:i+3]]
                        for weights in [(1/3,1/3,1/3),(.6,.2,.2),(.2,.6,.2),(.2,.2,.6)]:
                            u,v = [sum(points[a][k]*weights[a] for a in range(3)) for k in range(2)]
                            r,g,b = image.getpixel((int(u%1*image.width)%image.width,int(v%1*image.height)%image.height))
                            red += r > 70 and r > g*3 and r > b*2; total += 1
                    if red/max(1,total) > .22 or (path.stem in ["MGgermanInfantry", "MGinfantryWinter"] and si == 0): chosen = indices
                if chosen: surfaces[str(si)] = chosen
            if surfaces: masks[mesh.get('name',str(mi))] = surfaces
        result[path.stem] = {'source_sha256': hashlib.sha256(path.read_bytes()).hexdigest(), 'meshes':masks}
        print(path.stem, [(m, list(s)) for m,s in masks.items()])
    destination = ROOT/'assets/objectives/original_bomb'; destination.mkdir(exist_ok=True)
    (destination/'character_masks.json').write_text(json.dumps(result,indent=2))
    # Joe Griffen has an independent 18-vertex TNT primitive, verified in the atlas audit.
    doc, raw = glb(ROOT/'assets/characters/models/MAjoeGriffen.glb')
    primitive = doc['meshes'][0]['primitives'][0].copy()
    primitive['attributes'] = {k:v for k,v in primitive['attributes'].items() if k not in ['JOINTS_0','WEIGHTS_0']}
    acc = doc['accessors'][primitive['attributes']['POSITION']]
    center = [(a+b)/2 for a,b in zip(acc['min'],acc['max'])]
    doc['meshes'] = [{'name':'OriginalTNT','primitives':[primitive]}]
    doc['nodes'] = [{'mesh':0,'translation':[-center[0],-acc['min'][1],-center[2]]}]
    doc['scenes'] = [{'nodes':[0]}]; doc['scene'] = 0
    for key in ['skins','animations']:doc.pop(key,None)
    encoded = json.dumps(doc,separators=(',',':')).encode(); encoded += b' '*(-len(encoded)%4)
    raw += b'\0'*(-len(raw)%4)
    data = struct.pack('<3I',0x46546c67,2,28+len(encoded)+len(raw))+struct.pack('<2I',len(encoded),0x4e4f534a)+encoded+struct.pack('<2I',len(raw),0x004e4942)+raw
    (destination/'tnt.glb').write_bytes(data)

if __name__ == '__main__': main()
