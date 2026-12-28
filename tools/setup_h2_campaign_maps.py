"""Build the 17 Heroes 2 campaign levels as maps: assets/maps/h2_1_XXX (textured scenery, collision, sky, spawns).

    python tools/setup_h2_campaign_maps.py [level ...]

Reads the PSP files on D: read-only and the recovered geometry in assets/mohh2/maps/1_XXX. Decoded pictures stay in logs/h2_campaign.
Afterwards: fix_coplanar_surfaces.py, import_project.py, bake_map_visibility.py, bake_map_runtime.py for these maps.
"""
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
import collections,contextlib,hashlib,io,json,re,shutil,struct,sys
sys.dont_write_bytecode=True
ROOT=Path(__file__).resolve().parents[1]
sys.path[:0]=[str(ROOT/'tools'),str(ROOT/'tools/mohh2'),str(ROOT.parent/'moh-heroes-research')]
SOURCE=Path('D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data')
WORK=ROOT/'logs/h2_campaign'
LEVELS=[701,101,102,103,201,202,301,302,303,501,502,401,402,403,601,602,603]
NAMES={7:'Beach Attack',1:'Sink U-boats',2:'Destroy the Guns',3:'Through the Sewers',5:'Monastery Assault',4:'Destroy Train',6:'Base Demolition'}
THEMES={7:'beach',1:'port',2:'city',3:'sewers',5:'monastery',4:'village',6:'base'}

def dictionaries(data):
    """Every multi-picture SHPM of a level: [(start, size, [(tag, offset)])]."""
    found=[]
    for m in re.finditer(b'SHPM',data):
        size,count,magic=struct.unpack_from('<II4s',data,m.start()+4)
        if not(1<count<1000 and magic==b'G359' and 32<=size<=8<<20 and m.start()+size<=len(data)): continue
        found.append((m.start(),size,[(t.decode('latin1').strip('\0'),o) for t,o in (struct.unpack_from('<4sI',data,m.start()+16+i*8) for i in range(count))]))
    return found

def build(level):
    from export_cpt_scenery import decode_cpt,write_glb
    import eagl_models,export_verified_skies,setup_all_mohh2_maps as base
    from export_map_entities import parse_stream,extract_world_blob,WORLD_TYPE
    name='1_%d'%level; out=ROOT/'assets/maps'/('h2_'+name); out.mkdir(parents=True,exist_ok=True)
    source=SOURCE/'1'/name/'level_a.str'; data=source.read_bytes(); digest=hashlib.sha256(data).hexdigest()
    books=dictionaries(data); assert books,name
    # the pictures of the scenery: the texture address in the display lists is the place of the palette in the dictionary
    tbp={}; clash=0
    for start,size,entries in books:
        for tag,off in entries:
            at=off+(struct.unpack_from('<I',data,start+off)[0]>>8)+16
            for key in (str(at),hex(at)):
                clash+=tbp.get(key,tag)!=tag; tbp[key]=tag
    tags={t for b in books for t,_ in b[2]}
    resources=ROOT/'assets/mohh2/maps'/name/'resources'
    draws=[]
    for cpt in sorted(resources.rglob('*.cpt')): draws+=decode_cpt(cpt,known_tags=tags,tbp_map=tbp)
    methods=collections.Counter(d['binding_method'] for d in draws)
    formats=collections.defaultdict(set)
    for d in draws:
        if '0xc5' in d['render_state']: formats[d['tag']].add(d['render_state']['0xc5']&3)
    pictures=WORK/name/'textures'; pictures.mkdir(parents=True,exist_ok=True); manifest=[]; failed=[]
    for start,size,entries in books:
        for i,(tag,off) in enumerate(entries):
            part=data[start+off:start+(entries[i+1][1] if i+1<len(entries) else size)]
            wrapped=b'SHPM'+struct.pack('<II4s4sI8s',32+len(part),1,b'G359',tag.encode('latin1')[:4].ljust(4,b'\0'),32,b'00000000')+part
            file=re.sub(r'[^A-Za-z0-9_-]',lambda m:'%%%02x'%ord(m[0]),tag)+'_'+str(sum(1 for c in tag if c.isupper()))+'_'+hashlib.md5(tag.encode()).hexdigest()[:4]+'.png' # Windows names ignore case
            form=formats.get(tag,set())
            try:
                eagl_models.decode_texture(wrapped,pictures/file,palette_format=next(iter(form)) if len(form)==1 and part_size(part)<len(part) and part[part_size(part)]==0x3a else None)
                manifest.append({'tag':tag,'file':file})
            except Exception as error: failed.append((tag,str(error)))
    (pictures/'manifest.json').write_text(json.dumps(manifest,indent=1))
    with contextlib.redirect_stdout(io.StringIO()): write_glb(draws,pictures,out/'scenery.glb')
    used={d['tag'] for d in draws}; missing=used-{m['tag'] for m in manifest}
    # collision and description
    cdb=next(d for d in (ROOT/'assets/mohh2/maps'/name).iterdir() if d.is_dir() and d.name!='resources')
    shutil.copy2(cdb/'collision.bin',out/'collision.bin')
    record=next(r for r in parse_stream(data,str(source)) if r['type']==WORLD_TYPE)
    _,_,start,length=max((x for x in record['fields'] if x[1]==9),key=lambda x:x[3])
    world=extract_world_blob(data[start:start+length],name,'MOH Heroes 2','1/'+name+'/level_a.str',digest,record)
    player=next(e for e in world['entities'] if e['class_name']=='Player')
    at=[round(v,3) for v in player['position_godot']]; yaw=round(-player['yaw_degrees_candidate'],1)
    group=level//100; parts=sorted(l for l in LEVELS if l//100==group)
    label=NAMES[group]+(' %d/%d'%(parts.index(level)+1,len(parts)) if len(parts)>1 else '')+' [MOH:H2]'
    info=json.loads((cdb/'map.json').read_text())
    info.update(id='h2_'+name,label=label,spawn=at,spawn_yaw=yaw,campaign=True,source_game='Medal of Honor: Heroes 2 (ULUS-10310)',visual_status='Original campaign level: CDB collision and textured CPT scenery.',sky_profile=dict(base.SKY_THEMES[THEMES[group]]))
    try:
        with contextlib.redirect_stdout(io.StringIO()): sky=export_verified_skies.recover('h2_'+name)
        info['sky_profile'].update(type='original_mesh',mesh='res://assets/maps/h2_%s/sky_verified.glb'%name); info['sky_source_verified']=sky; note='sky %d draws'%sky['draws']
    except Exception as error: note='NO SKY: '+str(error)
    (out/'map.json').write_text(json.dumps(info,indent=2)+'\n')
    spawn={'id':'Player01','name':'Player01','class_name':'Player','pos':at,'yaw':yaw,'team_bias':'neutral'}
    (out/'spawns.json').write_text(json.dumps({'map_id':'h2_'+name,'map_name':label,'provenance':'Original campaign level start','source_sha256':digest,'player_spawn_count':1,'player_spawns':[spawn],'squad_waypoints':[],'weapon_pickups':[]},indent=1)+'\n')
    return f'{name} draws {len(draws)} {dict(methods)} books {len(books)} clash {clash} pictures {len(manifest)} failed {failed} missing {sorted(missing)} mixed {[t for t,f in formats.items() if len(f)>1]} glb {(out/"scenery.glb").stat().st_size>>10}K {note}'

def part_size(part): return struct.unpack_from('<I',part)[0]>>8

def main():
    levels=[int(a.replace('1_','')) for a in sys.argv[1:]] or LEVELS
    with ProcessPoolExecutor(min(6,len(levels))) as pool:
        for line in pool.map(build,levels): print(line,flush=True)
if __name__=='__main__': main()
