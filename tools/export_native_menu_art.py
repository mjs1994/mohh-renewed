"""Recover retail frontend/netcore artwork and fonts; source archives remain read-only."""
from pathlib import Path
import sys,struct,json,hashlib
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'scratch/python_deps'))
sys.path.insert(0,str(ROOT.parent/'moh-heroes-research'))
from moh_assets import big_members,refpack
from recover_roster import decode_image
SOURCE=Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR')
OUT=ROOT/'assets/ui/original/netcore'
OUT.mkdir(exist_ok=True)
records=[]
failures=[]
archives=list((SOURCE/'netcore/apt/components').rglob('*.big'))
archives += list((ROOT.parent/'moh-heroes-research/extracted/archives/gui/fe.big').rglob('*Skirm*.big'))
archives += [ROOT.parent/'moh-heroes-research/extracted/archives/gui/fe.big/components/artwork/StdArt.big']
def decode(blob, owner):
    if blob[:4]!=b'SHPM':return
    count=struct.unpack_from('<I',blob,8)[0]
    for i in range(count):
        tag,at=struct.unpack_from('<4sI',blob,16+i*8)
        word=struct.unpack_from('<I',blob,at)[0]
        end=struct.unpack_from("<I",blob,16+(i+1)*8+4)[0] if i+1<count else len(blob)
        payload=bytearray(blob[at:end])
        if len(payload)<16:continue
        if payload[0]==0x47:payload[0]=0x46
        w,h=struct.unpack_from('<2H',payload,4)
        if payload[0]==0x45 and (word>>8)-16==((w+3)//4)*((h+3)//4)*8:payload[0]=0x44
        single=struct.pack('<4sII4s4sI8s',b'SHPM',32+len(payload),1,b'G359',tag,32,b'00000000')+payload
        name=owner+'_'+str(i)
        try:
            info=decode_image(single,OUT/(name+'.png'))
            records.append(dict(name=name,owner=owner,tag=tag.decode('ascii',errors='replace'),image=info,sha256=hashlib.sha256(blob).hexdigest()))
        except Exception as e:
            failures.append(dict(name=name,error=str(e)))
            print(name,str(e)[:90])
for archive in archives:
    data=archive.read_bytes()
    for name,at,size in big_members(data):
        if name.lower().endswith('.msh'):
            blob,_=refpack(data[at:at+size]);decode(blob,archive.stem+'_'+Path(name).stem)
decode((SOURCE/'netcore/globe/globe.msh').read_bytes(),'globe')
decode((SOURCE/'netcore/bootimages/bootimages.msh').read_bytes(),'boot')
for source in (SOURCE/'netcore/fonts').glob('online_*.mfn'):
    data=source.read_bytes();count=struct.unpack_from('<H',data,10)[0];glyphs=struct.unpack_from('<I',data,20)[0];at=struct.unpack_from('<I',data,28)[0]
    payload=data[at:];blob=struct.pack('<4sII4s4sI8s',b'SHPM',32+len(payload),1,b'G359',b'font',32,b'00000000')+payload
    info=decode_image(blob,OUT/(source.stem+'.png'));height=10 if source.stem.startswith('online_body') else 12
    lines=[f'info face="{source.stem}" size={height}',f'common lineHeight={height+2} base={height} scaleW={info["width"]} scaleH={info["height"]} pages=1',f'page id=0 file="{source.stem}.png"',f'chars count={count}']
    for i in range(count):
        at=glyphs+i*16;code,w,h,x,y=struct.unpack_from('<HBBHH',data,at);xo,yo=struct.unpack_from('<2b',data,at+9);advance=struct.unpack_from('<H',data,at+14)[0]
        lines.append(f'char id={code} x={x} y={y} width={w} height={h} xoffset={xo} yoffset={yo} xadvance={advance} page=0 chnl=15')
    (OUT/(source.stem+'.fnt')).write_text('\n'.join(lines)+'\n')
(OUT/'provenance.json').write_text(json.dumps(dict(sources=[dict(path=str(p),sha256=hashlib.sha256(p.read_bytes()).hexdigest()) for p in archives + list((SOURCE/'netcore/fonts').glob('online_*.mfn')) + [SOURCE/'netcore/globe/globe.msh',SOURCE/'netcore/bootimages/bootimages.msh']],skipped=failures,note='PSP 0x47 BC3 alias; 0x45 8-byte BC1 aliases only after payload-size validation. Online body baseline 10 pixels follows recovered glyph extents.'),indent=2))
(OUT/'catalog.json').write_text(json.dumps(records,indent=2))
print('Recovered',len(records),'textures and original online fonts')
