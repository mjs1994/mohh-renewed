"""Restore omitted source fence/prop draws and close the reported floor-edge void."""
from pathlib import Path
import collections, hashlib, json, math, struct
from cpt_static_decoder import decode_group
from recover_cpt import write_glb

ROOT=Path(__file__).resolve().parents[1]
RESEARCH=ROOT.parent/'moh-heroes-research'
TARGET=ROOT/'assets/maps/2_182/scenery.glb'

def read_glb(path):
    data=path.read_bytes();length=struct.unpack_from('<I',data,12)[0]
    return json.loads(data[20:20+length]),bytearray(data[28+length:])

def write(path,doc,blob):
    while len(blob)%4:blob.append(0)
    doc['buffers']=[{'byteLength':len(blob)}]
    encoded=json.dumps(doc,separators=(',',':')).encode()
    encoded+=b' '*((-len(encoded))%4)
    path.write_bytes(struct.pack('<4sII',b'glTF',2,28+len(encoded)+len(blob))+struct.pack('<I4s',len(encoded),b'JSON')+encoded+struct.pack('<I4s',len(blob),b'BIN\0')+blob)

def values(doc,blob,index):
    a=doc['accessors'][index];v=doc['bufferViews'][a['bufferView']]
    count={'VEC2':2,'VEC3':3,'VEC4':4}[a['type']]
    if a['componentType']!=5126:raise ValueError('Expected float scenery attributes')
    offset=v.get('byteOffset',0)+a.get('byteOffset',0)
    return [struct.unpack_from('<'+str(count)+'f',blob,offset+i*v.get('byteStride',count*4)) for i in range(a['count'])]

def triangle_key(vertices):
    return tuple(sorted(tuple(round(struct.unpack("<f",struct.pack("<f",c))[0],4) for c in p) for p in vertices))

def area(vertices):
    a=[vertices[1][i]-vertices[0][i] for i in range(3)];b=[vertices[2][i]-vertices[0][i] for i in range(3)]
    return sum(x*x for x in [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]])

def main():
    doc,blob=read_glb(TARGET);existing=set();floor=[]
    for mesh in doc['meshes']:
        for primitive in mesh['primitives']:
            points=values(doc,blob,primitive['attributes']['POSITION'])
            existing.update(triangle_key(points[i:i+3]) for i in range(0,len(points),3))
            if doc['materials'][primitive['material']]['name']=='xrUc':
                uv=values(doc,blob,primitive['attributes']['TEXCOORD_0']);colors=values(doc,blob,primitive['attributes']['COLOR_0'])
                for i in range(0,len(points),3):
                    if all(abs(p[1]-6.34375)<0.001 for p in points[i:i+3]) and area(points[i:i+3])>0.001:
                        floor.append((points[i:i+3],uv[i:i+3],colors[i:i+3]))
    before=hashlib.sha256(TARGET.read_bytes()).hexdigest()
    backup=ROOT/'logs/airfield_scenery_before_repairs.glb'
    if not backup.exists():backup.write_bytes(TARGET.read_bytes())
    # These source material groups were entirely absent from the old export.
    tags={'CT~o','UCQu','v6Oe','wSnu','ztaw','Jqe8','UpHF','WATV'}
    draws=[];sources={};added=collections.Counter()
    for path in sorted((RESEARCH/'extracted/map_2_182').rglob('*.cpt')):
        data=path.read_bytes()
        for i in range(struct.unpack_from('<I',data,0x64)[0]):
            origin=struct.unpack_from('<I',data,0x68+i*8)[0]
            if not origin:continue
            for draw in decode_group(path,origin):
                if draw['texture'] not in tags:continue
                faces=[]
                for face in draw['faces']:
                    points=[draw['vertices'][j]['position'] for j in face];key=triangle_key(points)
                    if area(points)<1e-10 or key in existing:continue
                    existing.add(key);faces.append(face)
                if faces:
                    draw['faces']=faces;draws.append(draw);added[draw['texture']]+=len(faces)
                    sources[str(path)]=hashlib.sha256(data).hexdigest()
    if draws:
        extra=ROOT/'logs/airfield_source_additions.glb'
        write_glb(draws,RESEARCH/'extracted/map_textures/2_182',extra)
        other,data=read_glb(extra)
        while len(blob)%4:blob.append(0)
        offset=len(blob);blob.extend(data)
        bases={name:len(doc.get(name,[])) for name in ['bufferViews','accessors','images','textures','samplers','materials']}
        for view in other['bufferViews']:view['byteOffset']=view.get('byteOffset',0)+offset
        for accessor in other['accessors']:accessor['bufferView']+=bases['bufferViews']
        for image in other['images']:image['bufferView']+=bases['bufferViews']
        for texture in other['textures']:
            texture['source']+=bases['images'];texture['sampler']+=bases['samplers']
        for material in other['materials']:
            material['pbrMetallicRoughness']['baseColorTexture']['index']+=bases['textures']
            material['alphaCutoff']=16.5/255.0
        for primitive in other['meshes'][0]['primitives']:
            primitive['attributes']={k:v+bases['accessors'] for k,v in primitive['attributes'].items()}
            primitive['material']+=bases['materials']
            doc['meshes'][0]['primitives'].append(primitive)
        for name in bases:doc.setdefault(name,[]).extend(other.get(name,[]))
    # Reconstruct only the small opening confirmed by the user. Its boundary
    # vertices and floor height come from the adjoining original render mesh;
    # UV mapping is fitted to that same floor, rather than a guessed new texture.
    polygon=[(-70.51953125,6.34375,-42),(-69.65625,6.34375,-41.265625),(-68.578125,6.34375,-40.375),(-67.578125,6.34375,-39.546875),(-65.556640625,6.34375,-42)]
    reference=min(floor,key=lambda t:math.dist([sum(p[c] for p in t[0])/3 for c in range(3)],polygon[2]))
    p,uv,colors=reference
    x1,z1=p[1][0]-p[0][0],p[1][2]-p[0][2];x2,z2=p[2][0]-p[0][0],p[2][2]-p[0][2]
    det=x1*z2-x2*z1
    def fitted(point):
        dx,dz=point[0]-p[0][0],point[2]-p[0][2]
        u=(dx*z2-x2*dz)/det;v=(x1*dz-dx*z1)/det
        return tuple(uv[0][i]+u*(uv[1][i]-uv[0][i])+v*(uv[2][i]-uv[0][i]) for i in range(2))
    positions=[];texcoords=[];tints=[]
    triangles=[[polygon[0],polygon[i],polygon[i+1]] for i in range(1,len(polygon)-1)]
    # The far edge leaves a 15.6 cm strip visible at grazing camera angles.
    edge_a=polygon[0];edge_b=polygon[-1]
    back_a=(edge_a[0],edge_a[1],-42.15625);back_b=(edge_b[0],edge_b[1],-42.15625)
    triangles += [[edge_a,edge_b,back_b],[edge_a,back_b,back_a]]
    far_a=(edge_a[0],edge_a[1],-42.5);far_b=(edge_b[0],edge_b[1],-42.5)
    triangles += [[back_a,back_b,far_b],[back_a,far_b,far_a]]
    for tri in triangles:
        if triangle_key(tri) in existing:continue
        for point in tri:
            positions.append(point);texcoords.append(fitted(point))
            nearest=min((math.dist(point,q),color) for vertices,_,cs in floor for q,color in zip(vertices,cs))[1]
            tints.append(nearest)
    def attribute(data,kind):
        count=len(data[0]);offset=len(blob)
        blob.extend(b''.join(struct.pack('<'+str(count)+'f',*p) for p in data))
        view=len(doc['bufferViews']);doc['bufferViews'].append({'buffer':0,'byteOffset':offset,'byteLength':len(data)*count*4})
        accessor={'bufferView':view,'componentType':5126,'count':len(data),'type':kind}
        if kind=='VEC3':accessor.update(min=[min(p[i] for p in data) for i in range(3)],max=[max(p[i] for p in data) for i in range(3)])
        index=len(doc['accessors']);doc['accessors'].append(accessor);return index
    if positions:
        material=next(i for i,m in enumerate(doc['materials']) if m['name']=='xrUc')
        doc['meshes'][0]['primitives'].append({'attributes':{'POSITION':attribute(positions,'VEC3'),'TEXCOORD_0':attribute(texcoords,'VEC2'),'COLOR_0':attribute(tints,'VEC4')},'material':material,'mode':4})
    if not draws and not positions:
        print('Airfield source additions and floor patch are already present.')
        return
    write(TARGET,doc,blob)
    report={'original_sha256':before,'source_triangles_added':dict(added),'source_hashes':sources,'floor_patch_triangles':len(positions)//3,'floor_patch_boundary':polygon,'floor_patch_note':'Reconstruction from adjoining render boundary and UVs; not a recovered original floor face.','output_sha256':hashlib.sha256(TARGET.read_bytes()).hexdigest()}
    report_path=ROOT/'assets/maps/2_182/scenery_repairs.json'
    if report_path.exists():
        previous=json.loads(report_path.read_text())
        report['original_sha256']=previous['original_sha256']
        report['source_triangles_added']=dict(collections.Counter(previous['source_triangles_added'])+added)
        report['source_hashes']={**previous['source_hashes'],**sources}
        report['floor_patch_triangles']+=previous['floor_patch_triangles']
    report['floor_edge_extension_z']=-42.5
    report_path.write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report))

if __name__=='__main__':main()
