"""Recover named original pickup meshes with bounded ELF/RTC texture bindings."""
from pathlib import Path
import collections,contextlib,hashlib,io,json,re,struct,sys
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT.parent/'moh-heroes-research'))
from export_verified_skies import decode_model
from str_assets import Stream
from recover_cpt import write_glb
from recover_roster import decode_image
from mohh2.eagl_models import decode_texture as decode_palette_texture
NAMES={'ammo_box':'ammo','NpcWpn_medkit':'health','drop_explosives_mesh':'grenade','Bazooka_Shell':'rocket','bazooka_box':'rocket_box'}
def main():
    output=ROOT/'assets/pickups/original'
    output.mkdir(parents=True,exist_ok=True)
    catalog={'maps':{},'fallbacks':{},'scope':'Original named static pickup models and RTC-linked textures. H2 custom health uses recovered H1 medkit.'}
    for folder in sorted((ROOT/'assets/maps').iterdir()):
        if not (folder/'pickups_source.json').exists():continue
        mid=folder.name; h2=mid.startswith('h2_'); level=mid[3:] if h2 else mid
        source=Path('D:/Emulation/PSP')/('MOH_HEROES_2' if h2 else 'MOH_HEROES')/'PSP_GAME/USRDIR/data/2'/level/'level_a.str'
        stream=Stream(source)
        rtc=stream.blob(next(r for r in stream.records if r['type']==0x4C8FA6D7)); symbols={}
        for index in range(struct.unpack_from('<I',rtc,16)[0]):
            key,offset,size=struct.unpack_from('<3I',rtc,24+index*12)
            assert offset+size<=len(rtc)
            symbols[key]=rtc[offset:offset+size]
        selected={}
        for resource in stream.records:
            blob=stream.blob(resource)
            if resource['type']!=0x42161ECC or not blob:continue
            key=struct.unpack_from('<I',blob,0x38)[0]
            names=re.findall(rb'__Model:::([A-Za-z0-9_]+)_Art_0\0',symbols.get(key,b''))
            if not names or names[0].decode() not in NAMES:continue
            name=names[0].decode(); kind=NAMES[name]
            assert kind not in selected and struct.unpack_from('<2I',blob)==(20,len(blob))
            draws=[];parts=[]
            for index,table in enumerate([0x14,0x1c]):
                offset,size=struct.unpack_from('<2I',blob,table)
                if not offset and not size:continue
                assert offset>=0x100 and offset+size<=len(blob)
                symbol=struct.unpack_from('<I',blob,0x38+index*4)[0]
                decoded=decode_model(blob[offset:offset+size],symbols[symbol])
                for draw in decoded:draw['material']+='__PickupPart_'+str(index)
                draws+=decoded
                parts.append({'offset':offset,'size':size,'symbol_key':symbol,'sha256':hashlib.sha256(blob[offset:offset+size]).hexdigest(),'rtc_sha256':hashlib.sha256(symbols[symbol]).hexdigest()})
            selected[kind]={'resource':resource,'blob':blob,'draws':draws,'parts':parts,'name':name}
        assert {'ammo','grenade','rocket'}<=set(selected),mid
        if not h2:assert 'health' in selected,mid
        needed={d['texture'] for item in selected.values() for d in item['draws'] if d['texture']}
        texture_blob=stream.blob(next(r for r in stream.records if r['type']==0xEE14BFD7))
        count=struct.unpack_from('<I',texture_blob,4)[0]
        textures={}; scratch=ROOT/'logs/pickup_source_textures'/mid;scratch.mkdir(parents=True,exist_ok=True)
        for offset in struct.unpack_from('<'+'I'*count,texture_blob,8):
            size=struct.unpack_from('<I',texture_blob,offset+4)[0]
            image=texture_blob[offset:offset+size];tag=image[16:20].decode('ascii')
            if tag not in needed:continue
            assert tag not in textures,(mid,tag)
            filename='texture_'+tag.encode().hex()+'.png'
            image_offset=struct.unpack_from('<I',image,20)[0]
            image_word=struct.unpack_from('<I',image,image_offset)[0]
            palette_offset=image_offset+(image_word>>8)
            palette_kind=image[palette_offset] if palette_offset<len(image) else 0
            if image_word&255 in (0x5c,0x5d) and palette_kind==0x3a:
                assert tag=="xyQ_", (mid,tag)
                decode_palette_texture(image,scratch/filename,palette_format=2)
            else:
                decode_image(image,scratch/filename)
            textures[tag]={'tag':tag,'png':filename,'sha256':hashlib.sha256(image).hexdigest()}
        assert set(textures)==needed,(mid,needed-set(textures))
        (scratch/'manifest.json').write_text(json.dumps(list(textures.values())))
        records={}
        for kind,item in selected.items():
            tags=sorted({d['texture'] for d in item['draws'] if d['texture']})
            digest=hashlib.sha256(item['blob']+b''.join(bytes.fromhex(textures[tag]['sha256']) for tag in tags)).hexdigest()
            path=output/(kind+'_'+digest[:12]+'.glb')
            with contextlib.redirect_stdout(io.StringIO()):write_glb(item['draws'],scratch,path)
            recovered=json.loads(path.with_suffix('.recovery.json').read_text())
            assert not recovered['unresolved_texture_tags']
            assert 0.03<max(b-a for a,b in zip(*recovered['bounds']))<2.0
            records[kind]={'path':'res://'+path.relative_to(ROOT).as_posix(),'model':item['name'],'resource_key':item['resource']['key'],
                'resource_offset':item['resource']['offset'],'resource_sha256':hashlib.sha256(item['blob']).hexdigest(),
                'output_sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'parts':item['parts'],'textures':[textures[tag] for tag in tags],
                'triangles':recovered['triangles'],'bounds':recovered['bounds']}
        if 'rocket_box' in records:records['rocket']=records.pop('rocket_box')
        catalog['maps'][mid]={'source':str(source),'source_sha256':hashlib.sha256(stream.data).hexdigest(),'models':records}
        if mid=='2_285':catalog['fallbacks']={kind:entry['path'] for kind,entry in records.items()}
        print(mid,[(kind,record['model'],record['triangles']) for kind,record in records.items()])
    (output/'catalog.json').write_text(json.dumps(catalog,indent=2)+'\n')
    print('Unique meshes:',len(list(output.glob('*.glb'))))
if __name__=='__main__':main()
