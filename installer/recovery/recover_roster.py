"""Recover all Heroes 1 player bodies, arm variants and weapon action libraries.

Texture and rig assignments follow original typed STR resource references.
"""
from pathlib import Path
import collections
import hashlib
import json
import re
import shutil
import struct
import zlib
from str_assets import Stream
from eagl_models import Elf, export_model, decode_texture
from recover_texture_bundle import recover as split_textures
from recover_animation import skeletons, validate_skeleton, export
from psp_textures import decode_dxt

ROOT=Path(__file__).resolve().parent
SOURCE=Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR')
PROJECT=ROOT.parent/'MOH-Heroes-Homebrew'
BANK=ROOT/'extracted/animation_banks/2_115'
MODEL_LOCATIONS=json.loads((ROOT/'extracted/all_model_locations.json').read_text())
LABELS={
 'MAjoeGriffen':'Marine','MAredBallExpress':'US Infantry','MAgunnyPearlHarbor':'Navy Gunner',
 'MAunderwear':'US Underwear','MAranger':'Army Ranger','MASeaman':'Navy Crewman',
 'MBcommando':'Commando','MApilot':'US Pilot','MBplaneCrew':'Allied Pilot','MAdaleDye':'Sergeant',
 'MAofficer':'US Officer','MAairborne':'Airborne','MAparatrooper':'Paratrooper','MAoss':'OSS Operative',
 'MAinfantry':'Winter Infantry','MAgunnyRolledPants':'US Gunner','MRpartisanB':'Russian Partisan',
 'MGgermanInfantry':'German Infantry','MGdesertInfantry':'Desert Infantry','MGKriegsmarine':'Kriegsmarine',
 'MGwermachtGeneralNemesis':'German General','MGofficerVonCool':'German Officer','MGlongJohn':'German Pajamas',
 'MGsecretFacilityInfantry':'Facility Infantry','MGsecretFacilityOfficer':'Facility Officer',
 'MGengle':'German Infantry / Engle','MGspy':'Secret Police','MGcampCommandant':'Camp Commandant',
 'MGfieldMarshallLow':'Field Marshall','MGpanzerfaustNemesis':'Commander','MRinfantry':'Russian Infantry',
 'MGssOfficer':'SS Elite Officer','MGssElite':'SS Operative','MGinfantryWinter':'Snow Soldier',
 'MRpartisanPrisoner':'Partisan Prisoner'}
ARM_NAMES={
 'MAjoeGriffen':'aljoegriffen','MAredBallExpress':'alredballexpress','MAgunnyPearlHarbor':'algunnypearlharbor',
 'MAunderwear':'alunderwear','MAranger':'alarmyranger','MASeaman':'alnavycrewman','MBcommando':'albritishcommando',
 'MApilot':'alpilot','MBplaneCrew':'alplanecrew','MAdaleDye':'aldaledye','MAofficer':'alofficer',
 'MAairborne':'aleliteairborne','MAparatrooper':'aleliteairborne2','MAoss':'aloss','MAinfantry':'alinfantrywinter',
 'MAgunnyRolledPants':'algunnyrolledpants','MRpartisanB':'alrussianpartisanb','MGgermanInfantry':'axgermaninfantry',
 'MGdesertInfantry':'axdesertinfantry','MGKriegsmarine':'axkriegsmarine','MGwermachtGeneralNemesis':'axwermachtofficernemesis',
 'MGofficerVonCool':'axgermanrussianofficer','MGlongJohn':'axlongjohn','MGsecretFacilityInfantry':'axsecretfacilityinfantry',
 'MGsecretFacilityOfficer':'axsecretfacilityofficer','MGengle':'axengle','MGspy':'axspy','MGcampCommandant':'axcampcommandant',
 'MGfieldMarshallLow':'axfieldmarshalllow','MGpanzerfaustNemesis':'alpanzerfaustnemesis','MRinfantry':'axrussianinfantry',
 'MGssOfficer':'axsseliteofficer','MGssElite':'axsselite','MGinfantryWinter':'axinfantrywinter','MRpartisanPrisoner':'axpartisanprisoner'}


def decode_image(blob,path):
    kind=blob[struct.unpack_from('<I',blob,20)[0]]
    return decode_dxt(blob,path) if kind in (0x44,0x45,0x46) else decode_texture(blob,path)


def material_textures(stream,record,folder):
    candidates=collections.defaultdict(list);rigs=[]
    for owner in stream.owners(record):
        for ref in stream.references(owner):
            blob=stream.blob(ref)
            if not blob:continue
            if blob.startswith(b'SHPM'):
                count=struct.unpack_from('<I',blob,8)[0]
                if count!=1:raise ValueError('Unexpected scoped texture dictionary')
                tag=blob[16:20].decode('ascii');at=struct.unpack_from('<I',blob,20)[0]
                w,h=struct.unpack_from('<2H',blob,at+4)
                candidates[tag].append((w*h,blob,ref['key']))
            if b'character_root\0' in blob:
                groups=skeletons(blob)
                if len(groups)==1:rigs.append(next(iter(groups.values())))
    folder.mkdir(parents=True,exist_ok=True);lookup={}
    for tag,items in candidates.items():
        _,blob,key=max(items,key=lambda item:item[0]);path=folder/(tag+'.png')
        decode_image(blob,path);lookup[tag]=path
    if not rigs:raise ValueError('No rig linked to model')
    rig=rigs[0];validate_skeleton(rig)
    return lookup,rig


def recover_model(stream,record,name,folder):
    folder.mkdir(parents=True,exist_ok=True);blob=stream.blob(record);source=folder/'source.o';source.write_bytes(blob)
    textures,rig=material_textures(stream,record,folder/'textures')
    result=export_model(source,folder,textures)
    missing=[t for t in result['textures'] if t not in textures]
    for tag in set(missing):
        matches=[]
        for other in stream.records:
            candidate=stream.blob(other)
            if candidate and candidate.startswith(b'SHPM') and struct.unpack_from('<I',candidate,8)[0]==1 and candidate[16:20].decode('ascii')==tag:
                matches.append(candidate)
        if matches and len({hashlib.sha256(b).digest() for b in matches})==1:
            path=folder/'textures'/(tag+'.png');decode_image(matches[0],path);textures[tag]=path
        if tag not in textures and not name.startswith('Body_'):
            curated=ROOT/'ready_to_import/weapons'/name.removesuffix('.mesh')/(tag+'.png')
            if curated.exists():textures[tag]=curated
    if missing:
        result=export_model(source,folder,textures)
        missing=[t for t in result['textures'] if t not in textures]
    if missing:raise ValueError(f'Missing scoped textures for {name}: {missing}')
    return folder/(name+'.skin.json'),rig


def models(stream):
    for record in stream.records:
        blob=stream.blob(record)
        if not blob or not blob.startswith(b'\x7fELF'):continue
        elf=Elf(blob);names=elf.symbols_with('__Model:::')
        if len(names)==1:yield names[0]['name'].split(':::')[-1],record


def main():
    catalog=json.loads((BANK/'channel_catalog.json').read_text())
    remaining={n for n in MODEL_LOCATIONS if n.startswith('Body_') and 'LOD1' in n};levels=[]
    while remaining:
        possible={l for n in remaining for l in MODEL_LOCATIONS[n]}
        level=max(sorted(possible),key=lambda l:sum(l in MODEL_LOCATIONS[n] for n in remaining))
        covered={n for n in remaining if level in MODEL_LOCATIONS[n]};levels.append(level);remaining-=covered
    skins=[];body_rig=None;reference_skin=None
    for level in levels:
        stream=Stream(SOURCE/'data'/level[0]/level/'level_a.str')
        for name,record in models(stream):
            if not name.startswith('Body_') or 'LOD1' not in name:continue
            ident=re.sub(r'_?LOD1\.mesh$','',name.removeprefix('Body_'))
            if any(s['id']==ident for s in skins):continue
            folder=ROOT/'ready_to_import/characters'/ident
            skin,rig=recover_model(stream,record,name,folder)
            target=PROJECT/'assets/characters/models'/(ident+'.glb')
            export(rig,skin,{},target,BANK)
            arm_id=ARM_NAMES[ident];arms_folder=ROOT/'converted/shared_arms'/(arm_id+'.big');arm_skin=next(arms_folder.glob('*.skin.json'))
            # Shared first-person rigs are consistent across all uniforms.
            if body_rig is None:body_rig=rig;reference_skin=skin
            skins.append({'id':ident,'name':LABELS[ident],'path':'res://'+target.relative_to(PROJECT).as_posix(),
                          'arms_id':arm_id,'arms_path':'res://assets/characters/arms/'+arm_id+'.glb','source_level':level})
            print('BODY',ident,flush=True)
    stream=Stream(SOURCE/'data/2/2_115/level_a.str')
    arm_rig=next(v for v in skeletons(stream.data).values() if len(v)==52)
    for skin in skins:
        source=next((ROOT/'converted/shared_arms'/(skin['arms_id']+'.big')).glob('*.skin.json'))
        target=PROJECT/'assets/characters/arms'/(skin['arms_id']+'.glb')
        export(arm_rig,source,{},target,BANK)
    skins.sort(key=lambda x:(x['id']!='MAjoeGriffen',x['name']))
    (PROJECT/'assets/characters/catalog.json').write_text(json.dumps(skins,indent=2))
    head=f'{zlib.crc32(b"JO_head"):08x}';ball=f'{zlib.crc32(b"JO_ball_L"):08x}'
    third={c['names'][0]:c['names'][0] for c in catalog if c['names'] and {head,ball}<={ch['joint_crc'] for ch in c['channels']}}
    index={};names=sorted(third)
    for start in range(0,len(names),24):
        chunk={n:third[n] for n in names[start:start+24]}
        destination=PROJECT/'assets/characters/animations'/('part_%03d.glb'%(start//24))
        export(body_rig,reference_skin,chunk,destination,BANK)
        for n in chunk:index[n]='res://'+destination.relative_to(PROJECT).as_posix()
    (PROJECT/'assets/characters/animation_libraries.json').write_text(json.dumps(index,indent=2))
    (PROJECT/'assets/characters/animations.json').write_text(json.dumps(sorted(third),indent=2))
    print('THIRD_PERSON_CLIPS',len(third),flush=True)
    weapons=json.loads((PROJECT/'assets/weapons/catalog.json').read_text());by_model=dict(models(stream));report=[]
    army=next((ROOT/'converted/shared_arms/alarmyranger.big').glob('*.skin.json'))
    for item in weapons:
        name=item['id']+'.mesh';stem=re.sub(r'_gun_geo$|_geo$','',item['id']).lower()
        arms_clips={n.split('_arms_',1)[1]:n for c in catalog for n in c['names'] if n.lower().startswith(stem+'_arms_')}
        gun_clips={n.split('_gun_',1)[1]:n for c in catalog for n in c['names'] if n.lower().startswith(stem+'_gun_')}
        if name not in by_model or not arms_clips:
            item['animation_status']='Emplaced/static reference; no selectable first-person set in this bank';continue
        skin,rig=recover_model(stream,by_model[name],name,ROOT/'ready_to_import/animated_weapons'/item['id'])
        destination=PROJECT/'assets/animated'/item['id']
        result_a=export(arm_rig,army,arms_clips,destination/'arms.glb',BANK)
        result_g=export(rig,skin,gun_clips,destination/'gun.glb',BANK)
        item['arms_animations']='res://'+(destination/'arms.glb').relative_to(PROJECT).as_posix()
        item['gun_animations']='res://'+(destination/'gun.glb').relative_to(PROJECT).as_posix()
        if item['id'].startswith('misc_'):
            item['path']=item['gun_animations']
        item['arm_clips']=sorted(arms_clips);item['gun_clips']=sorted(gun_clips)
        item['animation_status']='Original rig and keys recovered'
        report.append({'id':item['id'],'arms':result_a,'gun':result_g});print('WEAPON',item['name'],len(arms_clips),len(gun_clips),flush=True)
    (PROJECT/'assets/weapons/catalog.json').write_text(json.dumps(weapons,indent=2))
    (ROOT/'extracted/roster_recovery.json').write_text(json.dumps({'skins':skins,'third_person_clips':len(third),'weapons':report},indent=2))
    from catalog_previews import main as preview_metadata
    preview_metadata()


if __name__=='__main__':main()
