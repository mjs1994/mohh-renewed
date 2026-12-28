"""Bounded original animation decoders and skinned glTF export.

Unsupported curve types raise explicitly. No generated replacement motion.
"""
from pathlib import Path
import collections
import hashlib
import json
import math
import re
import struct
import zlib

ROOT=Path(__file__).resolve().parent
SOURCE=Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR\data\1\1_101\level_a.str')
BANK=ROOT/'extracted/animation_banks/1_101'


def u32(b,o):return struct.unpack_from('<I',b,o)[0]
def axis(v):return [v[0],v[2],-v[1]]
def qaxis(q):return [q[0],q[2],-q[1],q[3]]
def normalize(q):
    n=math.sqrt(sum(x*x for x in q))
    if not .99<n<1.01:raise ValueError(f'Invalid unit quaternion {q}')
    return [x/n for x in q]


def rotation(b,o):
    tag=u32(b,o)
    if tag==0x7d942824:
        return [normalize([x/32767 for x in struct.unpack_from('<4h',b,o+4)])]
    if tag==0x3c0fa344:
        n=struct.unpack_from('<H',b,o+4)[0]
        return [normalize([x/32767 for x in struct.unpack_from('<4h',b,o+6+i*8)]) for i in range(n)]
    if tag==0xd543c8da:
        direction=[x/32767 for x in struct.unpack_from('<3h',b,o+4)]
        if abs(sum(x*x for x in direction)-1)>.001:raise ValueError('Non-unit fixed rotation axis')
        n=struct.unpack_from('<H',b,o+10)[0]
        result=[]
        for i in range(n):
            sine=struct.unpack_from('<h',b,o+12+i*2)[0]/32767
            result.append(normalize([x*sine for x in direction]+[math.sqrt(max(0,1-sine*sine))]))
        return result
    omitted={0x28198223:0,0xf0ca79df:1,0xe7d2690f:2,0xb4ef0349:3}
    if tag in omitted:
        # Confirmed against the original executable's decoder at RVA 0x71ed4
        # and adjacent variants: unsigned 16-bit extents /65535, followed by
        # packed 10/11/11-bit component samples. Reconstruct the omitted axis.
        extents=[x/65535 for x in struct.unpack_from('<3H',b,o+4)]
        n=struct.unpack_from('<H',b,o+10)[0];result=[]
        for i in range(n):
            word=u32(b,o+12+i*4)
            raw=[(word>>22)&1023,(word>>11)&2047,word&2047]
            v=[(value*2/maximum-1)*extent for value,maximum,extent in zip(raw,[1023,2047,2047],extents)]
            residual=1-sum(x*x for x in v)
            if residual < -0.001:raise ValueError('Invalid packed quaternion residual')
            v.insert(omitted[tag],math.sqrt(max(0,residual)))
            result.append(normalize(v))
        return result
    raise ValueError(f'Unsupported rotation type {tag:08x} at {o:x}')


def scalar(b,o,times=None):
    tag=u32(b,o)
    if tag==0x1cf22eec:return [struct.unpack_from('<f',b,o+4)[0]]
    if tag==0x7eb2da60:
        if times is None:raise ValueError('Linear scalar requires original sample times')
        base,slope=struct.unpack_from('<2f',b,o+4)
        # Original scalar evaluator at executable RVA 0x6f364.
        return [base+slope*t for t in times]
    if tag==0x826eb040:
        base,step,n=struct.unpack_from('<ffH',b,o+4)
        return [base+step*b[o+14+i] for i in range(n)]
    if tag==0xdafb2d4f:
        n=u32(b,o+4)
        return list(struct.unpack_from('<'+str(n)+'f',b,o+8))
    raise ValueError(f'Unsupported scalar type {tag:08x} at {o:x}')


def translation(b,o,times=None):
    tag=u32(b,o)
    if tag==0x761193df:return [list(struct.unpack_from('<3f',b,o+4))]
    if tag==0x16d565ff:
        curves=[scalar(b,p,times) for p in struct.unpack_from('<3I',b,o+4)]
        count=max(map(len,curves))
        if any(len(c) not in (1,count) for c in curves):raise ValueError('Mismatched vector component lengths')
        return [[c[i] if len(c)>1 else c[0] for c in curves] for i in range(count)]
    raise ValueError(f'Unsupported translation type {tag:08x} at {o:x}')


def matmul(a,b):
    return [sum(a[k*4+r]*b[c*4+k] for k in range(4)) for c in range(4) for r in range(4)]


IDENTITY=[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]
AXIS=[1,0,0,0,0,0,-1,0,0,1,0,0,0,0,0,1]
AXIS_INV=[1,0,0,0,0,0,1,0,0,-1,0,0,0,0,0,1]


def trs(t,q):
    x,y,z,w=q
    return [1-2*(y*y+z*z),2*(x*y+z*w),2*(x*z-y*w),0,
            2*(x*y-z*w),1-2*(x*x+z*z),2*(y*z+x*w),0,
            2*(x*z+y*w),2*(y*z-x*w),1-2*(x*x+y*y),0,*t,1]


def skeletons(b):
    groups=collections.defaultdict(list)
    for match in re.finditer(rb'(?:character_root|JO_[A-Za-z0-9_]+)\0',b):
        o=match.start();name=match.group()[:-1].decode()
        if o<96 or u32(b,o-28)!=len(name) or u32(b,o-24)!=zlib.crc32(name.encode()):continue
        base=o-u32(b,o-32)
        if not 0<=base<o:continue
        rp,tp=struct.unpack_from('<2I',b,o-16)
        q=rotation(b,base+rp);t=translation(b,base+tp)
        if len(q)!=1 or len(t)!=1:raise ValueError('Animated bind transform')
        inverse=list(struct.unpack_from('<16f',b,o-96))
        groups[base].append({'name':name,'crc':f'{zlib.crc32(name.encode()):08x}',
                             'parent':struct.unpack_from('<i',b,o-20)[0],
                             'rotation':qaxis(q[0]),'translation':axis(t[0]),
                             'inverse_bind':matmul(matmul(AXIS,inverse),AXIS_INV)})
    return groups


def validate_skeleton(nodes):
    worlds=[];error=0
    for i,n in enumerate(nodes):
        if not -1<=n['parent']<i:raise ValueError('Invalid parent order')
        local=trs(n['translation'],n['rotation'])
        world=matmul(worlds[n['parent']],local) if n['parent']>=0 else local
        worlds.append(world)
        check=matmul(world,n['inverse_bind'])
        error=max(error,max(abs(a-b) for a,b in zip(check,IDENTITY)))
    if error>0.001:raise ValueError(f'Bind transforms disagree with original inverse binds: {error}')
    return error


class Glb:
    def __init__(self):
        self.blob=bytearray();self.doc={'asset':{'version':'2.0','generator':'MOH Heroes original animation recovery'},'extensionsUsed':['KHR_materials_unlit'],'bufferViews':[],'accessors':[],'images':[],'textures':[],'samplers':[{'magFilter':9728,'minFilter':9728}],'materials':[],'meshes':[],'nodes':[],'skins':[],'animations':[],'scenes':[{'nodes':[]}],'scene':0}
    def store(self,b):
        self.blob+=b'\0'*((-len(self.blob))%4)
        i=len(self.doc['bufferViews']);self.doc['bufferViews'].append({'buffer':0,'byteOffset':len(self.blob),'byteLength':len(b)});self.blob.extend(b);return i
    def accessor(self,values,fmt,component,kind,bounds=False):
        v=self.store(b''.join(struct.pack('<'+fmt,*x) for x in values));a={'bufferView':v,'componentType':component,'count':len(values),'type':kind}
        if bounds:
            a['min']=[min(p[i] for p in values) for i in range(len(values[0]))];a['max']=[max(p[i] for p in values) for i in range(len(values[0]))]
        self.doc['accessors'].append(a);return len(self.doc['accessors'])-1
    def write(self,path):
        self.doc['buffers']=[{'byteLength':len(self.blob)}]
        j=json.dumps(self.doc,separators=(',',':')).encode();j+=b' '*((-len(j))%4);self.blob+=b'\0'*((-len(self.blob))%4)
        b=struct.pack('<3I',0x46546c67,2,28+len(j)+len(self.blob))+struct.pack('<2I',len(j),0x4e4f534a)+j+struct.pack('<2I',len(self.blob),0x004e4942)+self.blob
        path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(b)


def export(nodes,skin_path,clips,output,bank_folder=None):
    g=Glb();doc=g.doc;skin=json.loads(skin_path.read_text());bind_error=validate_skeleton(nodes)
    for node in nodes:
        doc['nodes'].append({k:node[k] for k in ('name','translation','rotation')})
    for i,node in enumerate(nodes):
        if node['parent']>=0:doc['nodes'][node['parent']].setdefault('children',[]).append(i)
    inverse=g.accessor([n['inverse_bind'] for n in nodes],'16f',5126,'MAT4')
    doc['skins'].append({'name':'OriginalSkeleton','joints':list(range(len(nodes))),'inverseBindMatrices':inverse,'skeleton':0})
    primitives=[]
    for part in skin['parts']:
        tag=part['texture_tag'];material={'name':tag,'doubleSided':True,'extensions':{'KHR_materials_unlit':{}},'pbrMetallicRoughness':{'metallicFactor':0,'roughnessFactor':1}}
        path=skin_path.parent/(tag+'.png')
        if path.exists():
            doc['images'].append({'bufferView':g.store(path.read_bytes()),'mimeType':'image/png'})
            doc['textures'].append({'source':len(doc['images'])-1,'sampler':0});material['pbrMetallicRoughness']['baseColorTexture']={'index':len(doc['textures'])-1}
        else:raise ValueError(f'Missing texture {path}')
        doc['materials'].append(material)
        positions,normals,uvs,joints,weights=[],[],[],[],[]
        for vertex in part['vertices']:
            positions.append(axis(vertex['position']));normals.append(axis(vertex['normal']));uvs.append([vertex['uv'][0],1-vertex['uv'][1]])
            pairs=[(j,w) for j,w in zip(vertex['joints'],vertex['weights']) if w>0]
            if len(pairs)>4 or any(j>=len(nodes) for j,w in pairs):raise ValueError('Unsupported joint palette')
            total=sum(w for j,w in pairs)
            pairs += [(0,0)]*(4-len(pairs));joints.append([j for j,w in pairs]);weights.append([w/total for j,w in pairs])
        indices=[[v] for face in part['faces'] for v in face]
        primitives.append({'attributes':{'POSITION':g.accessor(positions,'3f',5126,'VEC3',True),'NORMAL':g.accessor(normals,'3f',5126,'VEC3'),'TEXCOORD_0':g.accessor(uvs,'2f',5126,'VEC2'),'JOINTS_0':g.accessor(joints,'4H',5123,'VEC4'),'WEIGHTS_0':g.accessor(weights,'4f',5126,'VEC4')},'indices':g.accessor(indices,'H',5123,'SCALAR'),'material':len(doc['materials'])-1})
    doc['meshes'].append({'name':skin['model'],'primitives':primitives});doc['nodes'].append({'name':'OriginalMesh','mesh':0,'skin':0});doc['scenes'][0]['nodes']=[0,len(nodes)]
    bank_folder=bank_folder or BANK
    bank=(bank_folder/'source_anim.bnk').read_bytes();catalog=json.loads((bank_folder/'channel_catalog.json').read_text());lookup={n['crc']:i for i,n in enumerate(nodes)};skipped=[]
    for label,name in clips.items():
        clip=next(c for c in catalog if name in c['names']);t=clip['time_table_offset']
        if u32(bank,t)!=0x1c482529:raise ValueError('Invalid time table')
        n=struct.unpack_from('<H',bank,t+4)[0];times=[v/30 for v in struct.unpack_from('<'+str(n)+'H',bank,t+6)]
        if times!=sorted(set(times)) or (len(times)>1 and abs(times[-1]-clip['duration_seconds'])>.0001):raise ValueError('Animation time range mismatch')
        animation={'name':label,'samplers':[],'channels':[]}
        for ch in clip['channels']:
            if ch['joint_crc'] not in lookup:
                reason='Weapon placement follows the original JO_object_R arm attachment' if ch['joint_crc']=='aeeb11a4' else 'External JO_aim track; not present in the deforming mesh rig'
                skipped.append({'clip':name,'crc':ch['joint_crc'],'reason':reason})
                continue
            for prop,func,pointer in [('rotation',rotation,'rotation_offset'),('translation',translation,'translation_offset')]:
                values=func(bank,ch[pointer]) if prop=='rotation' else func(bank,ch[pointer],times)
                values=[qaxis(v) if prop=='rotation' else axis(v) for v in values]
                if len(values) not in (1,len(times)):raise ValueError('Channel key count does not match time table')
                if prop=='rotation':
                    for i in range(1,len(values)):
                        if sum(a*b for a,b in zip(values[i-1],values[i]))<0:values[i]=[-x for x in values[i]]
                input=g.accessor([[v] for v in (times if len(values)>1 else [0])],'f',5126,'SCALAR',True)
                out=g.accessor(values,'4f' if prop=='rotation' else '3f',5126,'VEC4' if prop=='rotation' else 'VEC3')
                animation['channels'].append({'sampler':len(animation['samplers']),'target':{'node':lookup[ch['joint_crc']],'path':prop}})
                animation['samplers'].append({'input':input,'output':out,'interpolation':'LINEAR'})
        doc['animations'].append(animation)
    g.write(output)
    return {'file':str(output),'joints':len(nodes),'bind_max_error':bind_error,'clips':clips,'external_tracks_omitted':skipped,'sha256':hashlib.sha256(output.read_bytes()).hexdigest()}


def main():
    groups=skeletons(SOURCE.read_bytes())
    arms=next(ns for ns in groups.values() if len(ns)==52)
    gun=next(ns for ns in groups.values() if set(['JO_mag','JO_mag_rel','JO_ammo','JO_bolt']) <= {n['name'] for n in ns})
    destination=ROOT.parent/'MOH-Heroes-Homebrew/assets/animated/thompson'
    results=[]
    arm_clips={n:'smg_thompson_arms_'+n for n in ['idle','aim_idle','fire','aim_fire','run','sightsin','sightsout','reload','reload_drum','melee','fidget','in','out','death']}
    arm_clips['reference_pose']='smg_thompson_camera_stand_idle'
    results.append(export(arms,ROOT/'converted/shared_arms/alarmyranger.big/MPArms_ALarmyRanger.mesh.skin.json',arm_clips,destination/'arms.glb'))
    results.append(export(gun,ROOT/'ready_to_import/weapons/smg_thompson_gun_geo/smg_thompson_gun_geo.mesh.skin.json',{n:'smg_thompson_gun_'+n for n in ['idle','fire','fidget','reload','reload_drum']},destination/'gun.glb'))
    (destination/'recovery.json').write_text(json.dumps(results,indent=2));print(json.dumps(results,indent=2))


if __name__=='__main__':main()
