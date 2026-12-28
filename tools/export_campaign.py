"""Export the original Medal of Honor Heroes campaign missions (entities, objectives, texts, props).

Reads the PSP files on D: read-only and writes assets/campaign/missions/<id>.json, assets/campaign/campaign.json
and, with --props, the original mission props (assets/campaign/props/*.glb).
The mission logic is kept as the original event graph: every entity owns groups and sends messages to groups.
"""
from pathlib import Path
import argparse,collections,contextlib,hashlib,io,json,re,struct,sys
import xml.etree.ElementTree as ET
sys.dont_write_bytecode=True
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools')); sys.path.insert(0,str(ROOT.parent/'moh-heroes-research'))
from export_map_entities import parse_stream,WORLD_TYPE,extract_world_blob
SOURCE=Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/data')
OUT=ROOT/'assets/campaign'
CAMPAIGNS=[('italy','OPERATION AVALANCHE',[102,104,101,103,105]),('netherlands','OPERATION MARKET GARDEN',[201,205,202,203,206]),('belgium','THE BATTLE OF THE BULGE',[301,302,303,304,306])]
MISSIONS=[101,102,103,104,105,201,202,203,205,206,301,302,303,304,306]
TYPES={102:'infiltration',104:'infiltration',101:'demolition',103:'hold_the_line',105:'domination',201:'domination',205:'hold_the_line',202:'infiltration',203:'last_team_standing',206:'battlelines',301:'hold_the_line',302:'hold_the_line',303:'last_team_standing',304:'infiltration',306:'demolition'}
PRIMARY={101:384,102:387,103:390,104:391,105:393,201:398,202:403,203:405,205:406,206:407,301:412,302:413,303:414,304:415,306:419}
MESSAGES={0xf40ccd04:'enable',0x80f874cd:'disable',0x4f1066fb:'activate',0xdb32a960:'reset',0xb16bd083:'deactivate',0x86d0ef17:'start',0xa9d0350f:'inc',0x7e6ed1a8:'dec',0xf5d8c22a:'success',0xc86f62fc:'add',0xd1ba7d1e:'end',0x7cbb21c1:'kill',0x7ecdd775:'unknown'}
CHARACTERS={'GermanInfantryA':'MGgermanInfantry','GermanDesertInfantry':'MGdesertInfantry','USjoeGriffen':'MAjoeGriffen','RedBallExpress':'MAredBallExpress','Nemesis_WermachtGeneral':'MGwermachtGeneralNemesis','USarmyRanger':'MAranger','SecretFacilityInfantry':'MGsecretFacilityInfantry','Nemesis_Engle':'MGengle','USinfantryGrunt':'MAinfantry','SecretFacilityOfficer':'MGsecretFacilityOfficer','USeliteParatrooper':'MAparatrooper','RussianInfantry':'MRinfantry','GermanInfantryWinterizedA':'MGinfantryWinter','Nemesis_CampCommandant':'MGcampCommandant','USairborne':'MAairborne','GermanInfantrySnowA':'MGinfantryWinter','GermanSSofficerA':'MGssOfficer','Nemesis_FieldMarshallLowRank':'MGfieldMarshallLow'}
WEAPONS={'mp40':'smg_mp40_gun_geo','kar98':'rifle_karabiner_gun_geo','nem_kar98':'rifle_karabiner_gun_geo','ps_kar98':'rifle_karabiner_gun_geo','karabiner':'rifle_karabiner_gun_geo','thompson':'smg_thompson_gun_geo','m1garand':'rifle_m1_gun_geo','m1':'rifle_m1_gun_geo','shotgun':'rifle_shotgun_gun_geo','stg44':'mg_stg_gun_geo','stg':'mg_stg_gun_geo','bar':'mg_bar_gun_geo','panzerschrek':'misc_panzerschrek_gun_geo','m1bazooka':'misc_M1bazooka_gun_geo','45auto':'PISTOL_45auto_gun_geo','p08':'pistol_p08_gun_geo','frag':'grenade_frag_gun_geo','frag3gpouch':'grenade','stickgrenade':'grenade_stick_geo','gewehrscoped':'rifle_gewehrScoped_gun_geo','enfieldscoped':'rifle_enfieldScoped_gun_geo','medkit':'health'}
# SmartObject definition -> (model before, model after destruction); None keeps the prop out (the build draws flags and medkits itself).
PROPS={'XP_Secret_Document':('XP_Secret_Document',None),'Document':('Documents_SOB',None),'documents1_prison':('Documents1_SOB',None),'documents2_map':('Documents2_SOB',None),'documents3_map':('Documents3_SOB',None),'documents4_crate':('Documents4_Crate_SOB',None),
 'enigma':('1_104_Enigma_Macine_SOB',None),'map':('1_306_Map_SOB_pre','1_306_Map_SOB_post'),'radio':('1_306_Radio_SOB_pre','1_306_Radio_SOB_post'),'powerbox':('1_102_powerbox_sob_pre','1_102_powerbox_sob_post'),'guns':('1_101_Guns_SOB_pre','1_101_Guns_SOB_post')}

def weapon(name):
    key=re.sub(r'^(rus_)?(npcwpn_|player)','',Path(name.replace('\\','/')).stem.lower())
    return WEAPONS[key]
def texts():
    """The English text table in file order (entries of one or two characters are padding)."""
    raw=(SOURCE.parent/'locale/english.loc').read_bytes(); raw=raw[len(raw)%2:].decode('utf-16le','replace')
    table=[p for p in re.split('\0+',raw) if len(p)>2]
    assert table[365]=='Light The Way' and table[384]=='Destroy the Artillery Guns' and table[421]=='Escape from the Castle'
    return table
def load(mission):
    path=SOURCE/f'1/1_{mission}/level_a.str'; data=path.read_bytes()
    record=[r for r in parse_stream(data,str(path)) if r['type']==WORLD_TYPE][0]
    _,_,start,length=max((x for x in record['fields'] if x[1]==9),key=lambda x:x[3])
    blob=data[start:start+length]
    return extract_world_blob(blob,'1_%d'%mission,'h1',str(path),'',record)['entities'],blob
def lists(entity,blob):
    start=entity['blob_offset']; end=start+entity['size']; found=[]
    for k in range(60,entity['size'],4):
        u,=struct.unpack_from('<I',blob,start+k)
        if start+60<=u<end and u%4==0:
            n,=struct.unpack_from('<I',blob,u)
            if n<=200 and u+4+4*n<=end: found.append(list(struct.unpack_from('<%dI'%n,blob,u+4)))
    return found

def basis(m):
    """Original Z-up rotation as the x, y and z axes of a Godot basis."""
    turn=lambda v:[round(v[0],4)+0.0,round(v[2],4)+0.0,round(-v[1],4)+0.0]
    x,y,z=([row[i] for row in m] for i in range(3))
    return [turn(x),turn(z),turn([-v for v in y])]

def export(mission,entities,blob,table,rules):
    ts,=struct.unpack_from('<I',blob,0x54); count,=struct.unpack_from('<I',blob,ts)
    strings=[blob[ts+struct.unpack_from('<I',blob,ts+4+i*4)[0]:].split(b'\0',1)[0].decode('latin1') for i in range(count)]
    groups={}
    group=lambda key:groups.setdefault(key,len(groups)+1)
    def ids(values): return [group(v) for v in values]
    def send(messages,targets):
        names=[MESSAGES[m] for m in messages]
        assert not messages or targets is not None
        return [[n for n in names if n!='unknown'],ids(targets)] if names and targets else []
    result={k:[] for k in ('triggers','counters','timers','objectives','charges','flags','ends','spawners','places','pickups','props','hazards')}
    result.update({'id':'1_%d'%mission,'map':'2_%d'%(mission+80)})
    base=PRIMARY[mission]; secondary=429+4*MISSIONS.index(mission)
    activators=set()
    for e in entities:
        L=lists(e,blob)
        for i,l in enumerate(L):
            names=[MESSAGES.get(m) for m in l]
            if any(n in ('activate','reset','enable') for n in names):
                target={'BasicTrigger':4,'BasicCounter':2,'BasicTimer':2,'MissionObjective':6,'NPCSpawnPoint':4,'FlagCaptureTrigger':10,'DemoCharge':3 if i==0 else 4}.get(e['class_name'])
                if target is not None and len(L)>target: activators|=set(L[target])
    for e in entities:
        o=e['blob_offset']; kind=e['class_name']; L=lists(e,blob); get=lambda i:L[i] if i<len(L) else []
        u=lambda k:struct.unpack_from('<I',blob,o+k)[0]
        f=lambda k:round(struct.unpack_from('<f',blob,o+k)[0],3)
        s=lambda k:strings[u(k)] if u(k)<count else ''
        at=[round(v,3) for v in e['position_godot']]; yaw=round(-e['yaw_degrees_candidate'],2) # Godot degrees
        base_record={'name':e['instance_name'],'at':at}
        if kind=='BasicTrigger':
            item=dict(base_record,enabled=u(88)==1,enter=send(get(2),get(4)),exit=send(get(3),get(4)),own=ids(get(0)+get(1)) if not any(m in MESSAGES for m in get(0)) else [])
            if u(60)==2: item.update(size=[f(76),f(84),f(80)],yaw=yaw)
            else: item.update(radius=f(64))
            item.update(top=f(68),bottom=f(72))
            if item['enter'] or item['exit']: result['triggers'].append(item)
        elif kind=='BasicCounter': result['counters'].append(dict(base_record,goal=u(72),own=ids(get(1)),send=send(get(0),get(2))))
        elif kind=='BasicTimer': result['timers'].append(dict(base_record,seconds=float(u(76)),auto=u(60)==1,own=ids(get(1)),send=send(get(0),get(2))))
        elif kind=='MissionObjective':
            match=re.match(r'D_(Primary|Secondary)_Objective_Name_%d_(\d)$'%mission,s(76)); assert match,(mission,s(76))
            index=(base if match[1]=='Primary' else secondary)+int(match[2])-1
            result['objectives'].append(dict(base_record,active=u(60)==1,primary=u(64)==1 or u(68)==1 or match[1]=='Primary',escape=u(68)==1 or table[index].startswith('Escape'),text=table[index],own=ids(get(4)),send=send(get(1),get(6))))
        elif kind=='DemoCharge': result['charges'].append(dict(base_record,own=ids(get(2)),enabled=not(set(get(2))&activators) ,objective=ids(get(3)),blast=[x for x in (send(get(0),get(3)),send(get(1),get(4))) if x]))
        elif kind=='FlagCaptureTrigger': result['flags'].append(dict(base_record,radius=f(64),top=f(68),bottom=f(72),marker=ids(get(6)),tick=ids(get(7)),allies=send(get(4),get(10)),axis=send(get(5),get(10))))
        elif kind=='EndLevelTrigger': result['ends'].append(dict(base_record,win=u(88)==1,own=ids(get(0))))
        elif kind=='NPCSpawnPoint':
            character=CHARACTERS[Path(s(104).replace('\\','/')).stem]
            result['spawners'].append(dict(base_record,yaw=yaw,team='Allies' if u(88)==1 else 'Axis',active=not(set(get(2))&activators),total=u(216),alive=max(1,u(220)),first=f(248),again=[f(256),f(260)],uniform=character,weapon=weapon(s(108)),squad=s(264),own=ids(get(2)),death=send(get(1),get(4))))
        elif kind=='SquadObjective_New': result['places'].append(dict(base_record,own=ids(get(1))))
        elif kind=='WeaponPowerup': result['pickups'].append(dict(base_record,item=weapon(s(60)),amount=u(96)))
        elif kind=='SmartObject':
            name=Path(s(60).replace('\\','/')).stem
            if name=='generator': pair=('1_101_Generator_SOB_pre','1_101_Generator_SOB_post') if mission==101 else ('1_102_generator_sob_pre','1_102_generator_sob_post')
            elif name in PROPS: pair=PROPS[name]
            else: continue
            result['props'].append(dict(base_record,yaw=yaw,basis=basis(e['transform_3x4_original']),model=pair[0].lower(),wreck=pair[1].lower() if pair[1] else '',own=ids(get(0))))
        elif kind=='DirectDamageTrigger':
            if u(60)==1: result['hazards'].append(dict(base_record,radius=f(64),damage=f(92)))
        elif kind=='Player': result['start']={'at':at,'yaw':yaw,'primary':weapon(s(72)),'sidearm':weapon(s(76)),'grenade':weapon(s(80))}
    # Texts the runtime does not use are left out: names, briefing, requirements.
    k=MISSIONS.index(mission)
    result.update(title=table[365+k],briefing=table[494+k],kind=TYPES[mission],accuracy=rules[mission]['accuracy'],kills=rules[mission]['kills'])
    return result

def awards(table):
    """The awards of locks.xml: names 696-738, descriptions 652-694 in the same order."""
    made=[]
    def add(name,**rule):
        made.append({'id':'a%d'%name,'name':table[name],'text':table[name-44],'rule':rule})
    add(696,kind='accuracy')
    for difficulty,first in ((1,697),(2,701),(3,705)):
        for i,key in enumerate(('all','italy','netherlands','belgium')): add(first+i,kind='campaign',key=key,difficulty=difficulty)
    add(715,kind='unhurt')
    for name,value in ((716,50),(717,100),(718,200)): add(name,kind='total',key='kills',value=value)
    for name,key,value in ((719,'pistol',50),(720,'smg',100),(721,'lmg',100),(722,'rifle',50),(723,'sniper',50),(724,'shotgun',50),(725,'rocket',25),(726,'grenade',25),(727,'melee',25),(728,'headshots',100)): add(name,kind='total',key=key,value=value)
    for i in range(3): add(729+i,kind='streak',difficulty=i+1)
    for i,key in enumerate(('domination','infiltration','battlelines','demolition','last_team_standing','hold_the_line')): add(732+i,kind='mission',key=key)
    add(738,kind='total',key='seconds',value=18000)
    return made

def rules():
    found={}
    for level in ET.parse(SOURCE/'game.xml').getroot().iter('level'):
        name=level.get('name','')
        if re.match(r'1_[123]0\d$',name) and level.find('req_accuracy') is not None:
            found[int(name[2:])]={'accuracy':int(level.find('req_accuracy').get('normal')),'kills':int(level.find('req_kills').get('normal'))}
    return found

def decode_prop_image(data,path,decode_image):
    """Mission props also use 16-bit direct colour (SHPM kind 0x58: RGB 565, red in the low bits)."""
    offset,=struct.unpack_from('<I',data,20); word,=struct.unpack_from('<I',data,offset)
    if word&255!=0x58: return decode_image(data,path)
    from PIL import Image
    width,height=struct.unpack_from('<2H',data,offset+4); swizzled=struct.unpack_from('<I',data,offset+12)[0]&0x2000
    pixels=data[offset+16:]; stride=max(16,(width*2+15)//16*16); out=[]
    for y in range(height):
        for x in range(width):
            at=((y//8)*(stride//16)+x*2//16)*128+(y%8)*16+x*2%16 if swizzled else y*width*2+x*2
            v,=struct.unpack_from('<H',pixels,at); r,g,b=v&31,v>>5&63,v>>11
            out.append((r*255//31,g*255//63,b*255//31,255))
    image=Image.new('RGBA',(width,height)); image.putdata(out); image.save(path)

def export_props():
    from export_verified_skies import decode_model
    from str_assets import Stream
    from recover_cpt import write_glb
    from recover_roster import decode_image
    wanted={n for pair in PROPS.values() for n in pair if n}|{'1_101_Generator_SOB_pre','1_101_Generator_SOB_post','1_102_generator_sob_pre','1_102_generator_sob_post'}
    folder=OUT/'props'; folder.mkdir(parents=True,exist_ok=True); done={}
    for mission in (101,102,104,202,304,306):
        stream=Stream(SOURCE/f'1/1_{mission}/level_a.str')
        rtc=stream.blob(next(r for r in stream.records if r['type']==0x4C8FA6D7)); symbols={}
        for i in range(struct.unpack_from('<I',rtc,16)[0]):
            key,offset,size=struct.unpack_from('<3I',rtc,24+i*12); symbols[key]=rtc[offset:offset+size]
        pool=stream.blob(next(r for r in stream.records if r['type']==0xEE14BFD7)); images={}
        for offset in struct.unpack_from('<%dI'%struct.unpack_from('<I',pool,4)[0],pool,8):
            size,=struct.unpack_from('<I',pool,offset+4); image=pool[offset:offset+size]; images[image[16:20].decode('latin1')]=image
        for resource in stream.records:
            blob=stream.blob(resource)
            if resource['type']!=0x42161ECC or not blob: continue
            names=re.findall(rb'__Model:::([A-Za-z0-9_]+)_Art_0\0',symbols.get(struct.unpack_from('<I',blob,0x38)[0],b''))
            if not names or names[0].decode() not in wanted or names[0].decode() in done: continue
            name=names[0].decode(); draws=[]
            for index,entry in enumerate([0x14,0x1c]):
                offset,size=struct.unpack_from('<2I',blob,entry)
                if not size: continue
                for draw in decode_model(blob[offset:offset+size],symbols[struct.unpack_from('<I',blob,0x38+index*4)[0]]):
                    draw['material']+='__PropPart_'+str(index); draws.append(draw)
            scratch=ROOT/'logs/campaign_prop_textures'/name; scratch.mkdir(parents=True,exist_ok=True); manifest=[]
            for tag in sorted({d['texture'] for d in draws if d['texture']}):
                filename='texture_'+tag.encode('latin1').hex()+'.png'; decode_prop_image(images[tag],scratch/filename,decode_image)
                manifest.append({'tag':tag,'png':filename,'sha256':hashlib.sha256(images[tag]).hexdigest()})
            (scratch/'manifest.json').write_text(json.dumps(manifest))
            path=folder/(name.lower()+'.glb')
            with contextlib.redirect_stdout(io.StringIO()): write_glb(draws,scratch,path)
            side=path.with_suffix('.recovery.json'); info=json.loads(side.read_text()); side.unlink()
            assert not info['unresolved_texture_tags'],(name,info['unresolved_texture_tags'])
            done[name]=info; print(name,info['triangles'],info['bounds'])
    print('missing',wanted-set(done))

# The build plays the campaign on the multiplayer maps. 13 of the 15 have exactly the campaign level's collision; two differ:
#  1_201: the multiplayer map has a barricade across the bridge at z=57, right behind the original start: everything on the far side starts in front of it.
#  1_306: the cellar room with the V2 papers is walled up: they lie in the radio room beside it.
MOVED={201:[('start',None,[14.4,0.4,53.5],0.0),('spawners',11,[12.6,0.3,54.4],0.0),('triggers',19,[14.4,0.6,36.0],None),('places',24,[14.4,0.3,49.0],None)],
 306:[('triggers',2,[-15.6,-8.3,-21.6],None),('props',2,[-15.6,-8.7,-21.6],None)]}
def move(data,mission):
    for kind,index,at,yaw in MOVED.get(mission,[]):
        entry=data[kind] if index is None else data[kind][index]
        entry['at']=at
        if yaw is not None: entry['yaw']=yaw

def main():
    args=argparse.ArgumentParser(); args.add_argument('--props',action='store_true'); args=args.parse_args()
    if args.props: return export_props()
    table=texts(); rule=rules(); (OUT/'missions').mkdir(parents=True,exist_ok=True); index=[]
    for mission in MISSIONS:
        entities,blob=load(mission)
        data=export(mission,entities,blob,table,rule)
        move(data,mission)
        (OUT/f'missions/{data["id"]}.json').write_text(json.dumps(data,separators=(',',':'),ensure_ascii=False)+'\n',encoding='utf8')
        print(mission,data['title'],data['kind'],{k:len(v) for k,v in data.items() if isinstance(v,list)})
    for key,title,order in CAMPAIGNS: index.append({'id':key,'title':title,'missions':['1_%d'%m for m in order]})
    path=OUT/'campaign.json'; old=json.loads(path.read_text(encoding='utf8')) if path.exists() else {'campaigns':[],'awards':[]}
    index+=[c for c in old['campaigns'] if c['id']=='h2'] # tools/export_campaign_h2.py
    medals=awards(table)+[a for a in old['awards'] if a['id'].startswith('h2_')]
    path.write_text(json.dumps({'campaigns':index,'awards':medals},indent=1,ensure_ascii=False)+'\n',encoding='utf8')
if __name__=='__main__': main()
