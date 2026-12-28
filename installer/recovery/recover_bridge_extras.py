"""Recover the separately stored original sky model and compare baked passes."""
from pathlib import Path
import re,struct,json
from str_assets import Stream
from recover_cpt import attributes,texture_for_program,write_glb,decode
from recover_roster import ROOT,PROJECT,SOURCE
from recover_roster import decode_image

def sky_model(b):
    elf=b.index(b'\x7fELF');data=b[elf+64:]
    identity=struct.pack('<16f',1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1)
    model=data.index(identity)-12
    scale=struct.unpack_from('<3f',data,model+0x4c);translate=struct.unpack_from('<3f',data,model+0x5c)
    draws=[]
    for start in range(12,len(data)-16,4):
        word=struct.unpack_from('<I',data,start)[0]
        if word>>24!=0x12:continue
        stride,vtype,size=struct.unpack_from('<3I',data,start-12)
        if vtype!=word&0xffffff or not 4<=size<=256 or size%4 or start+size>len(data):continue
        attrs,expected=attributes(vtype)
        if stride!=expected:raise ValueError('Sky vertex stride mismatch')
        commands=struct.unpack_from('<%dI'%(size//4),data,start)
        if commands[-1]!=0x0b000000:raise ValueError('Sky GE program truncated')
        primitives=[(w>>16&7,w&65535) for w in commands if w>>24==4]
        count=sum(n for _,n in primitives);vertices=[]
        for i in range(count):
            at=start+size+i*stride;v={}
            for name,(offset,fmt,n,kind) in attrs.items():
                values=list(struct.unpack_from('<'+str(n)+fmt,data,at+offset))
                if name=='position':
                    p=[values[j]/32768*scale[j]+translate[j] for j in range(3)];values=[p[0],p[2],-p[1]]
                elif name=='uv':values=[x/32768*64-32 for x in values]
                elif name=='color':
                    val=values[0]
                    if kind==4:values=[(val&31)/31,((val>>5)&63)/63,((val>>11)&31)/31,1.0]
                    elif kind==5:values=[(val&31)/31,((val>>5)&31)/31,((val>>10)&31)/31,((val>>15)&1)]
                    elif kind==6:values=[(val&15)/15,((val>>4)&15)/15,((val>>8)&15)/15,((val>>12)&15)/15]
                    elif kind==7:values=[(val>>(8*j)&255)/255 for j in range(4)]
                    else:raise ValueError('Sky color unsupported: '+str(kind))
                v[name]=values
            vertices.append(v)
        faces=[];first=0
        for mode,n in primitives:
            if mode==4:faces.extend(([first+i+1,first+i,first+i+2] if i&1 else [first+i,first+i+1,first+i+2]) for i in range(n-2))
            elif mode==3:faces.extend([first+i,first+i+1,first+i+2] for i in range(0,n,3))
            else:raise ValueError('Sky primitive unsupported')
            first+=n
        tag=texture_for_program(data,start)
        draws.append({'vertices':vertices,'faces':faces,'texture':tag})
    if not draws:raise ValueError('No sky surfaces found')
    return draws

def main():
    stream=Stream(SOURCE/'data/2/2_285/level_a.str')
    tex=next(stream.blob(r) for r in stream.records if r['type']==0xee14bfd7)
    count=struct.unpack_from('<I',tex,4)[0];offsets=struct.unpack_from('<%dI'%count,tex,8)
    folder=ROOT/'extracted/bridge_extra_textures';folder.mkdir(exist_ok=True);manifest=[]
    for offset in offsets:
        size=struct.unpack_from('<I',tex,offset+4)[0];image=tex[offset:offset+size];tag=image[16:20].decode('ascii')
        name='tex_%08x'%offset
        try:decode_image(image,folder/(name+'.png'))
        except ValueError as error:
            print('EXTRA_TEXTURE_UNSUPPORTED',offset,tag,error)
            continue
        manifest.append({'tag':tag,'png':name+'.png'})
    (folder/'manifest.json').write_text(json.dumps(manifest,indent=2))
    blob=next(stream.blob(r) for r in stream.records if r['type']==0x9a5872d8)
    write_glb(sky_model(blob),folder,PROJECT/'assets/maps/2_285/sky.glb')
    first=[];second=[];transparent=[];last=[]
    for p in (ROOT/'extracted/map_2_285').rglob('*.cpt'):
        first.extend(decode(p));second.extend(decode(p,1))
        transparent.extend(decode(p,2));last.extend(decode(p,3))
    def key(d):return (d['target'],tuple(d['bone']),tuple(d['world']),d['texture'])
    print('PASS_COMPARISON',len(first),len(second),len({key(d) for d in second}-{key(d) for d in first}))
    print('EXTRA_PASSES',len(transparent),len(last),sorted({d['texture'] for d in transparent},key=str))
    if transparent:write_glb(transparent,ROOT/'extracted/map_textures/2_285',PROJECT/'assets/maps/2_285/foliage.glb')

if __name__=='__main__':main()
