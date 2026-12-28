"""Export the original Medal of Honor Heroes 2 campaign (17 levels of 7 missions) for mode_campaign.gd.

Reads the PSP files on D: read-only and writes assets/campaign/missions/h2_1_NNN.json, adds the campaign and its awards to
assets/campaign/campaign.json (after tools/export_campaign.py, which writes the Heroes 1 part) and, with --props, the original
doors, guns, vehicles and safes (assets/campaign/props/h2_*.glb). The maps come from tools/setup_h2_campaign_maps.py.
Every level is a mission of its own in the menu, because the original also loads and rates them one by one.
"""
from pathlib import Path
import argparse,collections,contextlib,hashlib,io,json,re,struct,sys
import xml.etree.ElementTree as ET
sys.dont_write_bytecode=True
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools')); sys.path.insert(0,str(ROOT.parent/'moh-heroes-research'))
from export_map_entities import parse_stream,WORLD_TYPE,extract_world_blob
import export_campaign as h1
SOURCE=Path('D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data')
OUT=ROOT/'assets/campaign'
# (title, briefing and its second part, levels, first primary text, secondary texts by number)
MISSIONS=[(406,(1840,1848),[701],458,{1:575,2:576}),
 (400,(1834,1842),[101,102,103],425,{1:498,2:499,3:500,4:501}),
 (401,(1835,1843),[201,202],431,{1:519,2:520,3:521}),
 (402,(1836,1844),[301,302,303],435,{1:539,2:540,3:541}),
 (404,(1838,1846),[501,502],446,{1:564,2:565,3:566,4:567}),
 (403,(1837,1845),[401,402,403],440,{1:559,2:560,3:561,4:562}),
 (405,(1839,1847),[601,602,603],452,{1:570,2:571,3:572,4:573})]
LEVELS=[n for m in MISSIONS for n in m[2]]
MESSAGES=dict(h1.MESSAGES); MESSAGES.update({0xd1149b74:'show',0xe3426a98:'hide',0x14c3a774:'hide',0xae49a33a:'retire',0xbd5a5da6:'retire',0x9e23c1b9:'stop'})
SILENT={0x012a863f,0x9750ed52,0xfebb7184,0x7ecdd775} # shows a prompt again; two that nothing here answers
CHARACTERS={'axis_rookie':'MGgermanInfantry','axis_regular':'MGgermanInfantry','axis_elite':'MGssElite','rangers5th':'MAranger'}
WEAPONS=dict(h1.WEAPONS); WEAPONS.update({'mp40_easy':'smg_mp40_gun_geo','mp40_accurate':'smg_mp40_gun_geo','ps_mp40':'smg_mp40_gun_geo','thompson_buddy':'smg_thompson_gun_geo','m1garand_buddy':'rifle_m1_gun_geo','ps_m1garand':'rifle_m1_gun_geo','gewehr':'rifle_karabiner_gun_geo','brit3gpouch':'grenade','naf_playerfrag3gpouch':'grenade'})
AMMO={'thompsonammo','45autoammo','karabinerammo','gewehrscopedammo'}; ROCKETS={'m1bazookaammo','panzerschrekammo'}
STATIONS={'MountedMachineGun_MG42':'mmg_mg42_gun_geo','MountedMachineGun_MG42_NoTripod':'mmg_mg42_gun_geo','ArtilleryGun':'Artillery_gun_Geo','ArtilleryGun30degrees':'Artillery_gun_Geo','MortarNest':'mortar_geo','MortarNestCloseRange':'mortar_geo'}
# objects whose model names do not follow from the object's file name: (before, after)
MODELS={(102,'barricadesob'):('barricade_1','barricade_2'),(102,'ropessob'):('ropes','ropes2'),(403,'v2_platform'):('sob_v2_pre','sob_v2_post'),(502,'mon_door_502'):('mon_door_plank_pre','mon_door_plank_post'),
 (502,'truck1'):('truck_pre','truck_post'),(201,'blockade'):('','blockade_post'),(402,'gate'):('gate_pre','')}
NO_MODEL={(602,'beam_1'),(602,'beam_2'),(501,'gate_front_l_sob'),(501,'gate_front_r_sob')}
EXPLOSIONS=re.compile(r'exp|grenade|democharge|stuka|bigbang|flak',re.I)

def stem(path): return Path(path.replace('\\','/')).stem
def weapon(path): return WEAPONS[re.sub(r'^(npcwpn_|player)','',stem(path).lower())]
def texts():
    raw=(SOURCE.parent/'locale/eng_us.loc').read_bytes(); raw=raw[len(raw)%2:].decode('utf-16le','replace')
    table=[p for p in re.split('\0+',raw) if len(p)>2]
    assert table[400]=='Sink U-boats' and table[425]=='Destroy the German U-boats' and table[573].startswith('Steal the warhead') and table[1840].startswith('Lt. Berg')
    return table
def load(level):
    path=SOURCE/f'1/1_{level}/level_a.str'; data=path.read_bytes()
    record=[r for r in parse_stream(data,str(path)) if r['type']==WORLD_TYPE][0]
    _,_,start,length=max((x for x in record['fields'] if x[1]==9),key=lambda x:x[3]); blob=data[start:start+length]
    ts,=struct.unpack_from('<I',blob,0x54); count,=struct.unpack_from('<I',blob,ts)
    strings=[blob[ts+struct.unpack_from('<I',blob,ts+4+i*4)[0]:].split(b'\0',1)[0].decode('latin1') for i in range(count)]
    return extract_world_blob(blob,'1_%d'%level,'h2',str(path),'',record)['entities'],blob,strings

def party(name):
    """A squad's spawn points and places share a name: ..._NPCSpawnPoint_<squad>_01, ..._SquadObjective_<squad>_03."""
    return re.sub(r'_\d+$','',re.sub(r'^\w*?_(NPCSpawnPoint|SquadObjective)_','',name))

def models(level):
    """{name in lower case without _Art_0: (resource blob, symbols)} of a level, and its pictures."""
    from str_assets import Stream
    stream=Stream(SOURCE/f'1/1_{level}/level_a.str')
    rtc=stream.blob(next(r for r in stream.records if r['type']==0x4C8FA6D7)); symbols={}
    for i in range(struct.unpack_from('<I',rtc,16)[0]):
        key,offset,size=struct.unpack_from('<3I',rtc,24+i*12); symbols[key]=rtc[offset:offset+size]
    found={}
    for resource in stream.records:
        blob=stream.blob(resource)
        if resource['type']!=0x42161ECC or not blob: continue
        names=re.findall(rb'__Model:::([A-Za-z0-9_]+)_Art_0\0',symbols.get(struct.unpack_from('<I',blob,0x38)[0],b''))
        if names: found[names[0].decode().lower()]=blob
    return found,symbols,stream

def plain(name): return re.sub(r'sob|new|_','',re.sub(r'(?:(?:^|_)1)?_[1-7]0[123](?=_|$)','',name.lower()))
def pick(level,sob,names):
    """(before, after, emptied) for an object definition."""
    if (level,sob) in NO_MODEL: return ('','','')
    if (level,sob) in MODELS: return MODELS[level,sob]+('',)
    want=plain(sob); by={}
    for name in names: by.setdefault(plain(name),name)
    before=by.get(want,by.get(want+'pre',''))
    assert before,(level,sob,sorted(names))
    return before,by.get(want+'post',''),by.get(want+'post2','')

def export(level,table,rules,mission,finished):
    entities,blob,strings=load(level); h1.MESSAGES=MESSAGES
    title,briefing,levels,primary,secondary=mission
    groups={}
    group=lambda key:groups.setdefault(key,len(groups)+1)
    ids=lambda values:[group(v) for v in values if v not in MESSAGES and v not in SILENT]
    def send(messages,targets):
        names=[]
        for m in messages:
            if m in SILENT: continue
            name=MESSAGES.get(m)
            if name is None: continue # a second own group in the list
            if name not in names: names.append(name)
        return [names,ids(targets)] if names and ids(targets) else []
    kinds=('triggers','counters','timers','objectives','charges','flags','ends','spawners','places','pickups','props','hazards','relays','scripts','objects','beads','stations','switches','checkpoints','blasts')
    result={k:[] for k in kinds}; mid='h2_1_%d'%level
    result.update(id=mid,map=mid,game='h2')
    names,_,_=models(level); steps=collections.defaultdict(list); waits=[]
    index=levels.index(level)
    for e in entities:
        L=h1.lists(e,blob); o=e['blob_offset']; kind=e['class_name']; get=lambda i:L[i] if i<len(L) else []
        u=lambda k:struct.unpack_from('<I',blob,o+k)[0]
        f=lambda k:round(struct.unpack_from('<f',blob,o+k)[0],3)
        s=lambda k:strings[u(k)] if u(k)<len(strings) else ''
        at=[round(v,3) for v in e['position_godot']]; yaw=round(-e['yaw_degrees_candidate'],2)
        base={'name':e['instance_name'],'at':at}
        def area(item):
            if u(60)==2: item.update(size=[abs(f(76)),abs(f(84)),abs(f(80))],yaw=yaw)
            else: item.update(radius=f(64))
            item.update(top=f(68),bottom=f(72)); return item
        if kind=='BasicTrigger':
            # Four lists: a soldier comes in, a soldier leaves, a player comes in, a player leaves. Soldiers open doors that way.
            bots=[x for x in (send(get(0),get(4)),send(get(1),get(4))) if x]; enter=[x for x in (send(get(2),get(4)),) if x]; leave=send(get(3),get(4))
            own=ids([g for i in (0,1) if not any(m in MESSAGES for m in get(i)) for g in get(i)])
            if bots:
                assert not enter and not leave
                base['soldiers']=True; enter=bots
            if enter or leave: result['triggers'].append(area(dict(base,enabled=u(88)==1,once=u(92)==1,enter=enter,exit=leave,own=own)))
        elif kind=='BasicCounter': result['counters'].append(dict(base,goal=u(72),own=ids(get(1)),send=send(get(0),get(2))))
        elif kind=='BasicTimer':
            result['timers'].append(dict(base,seconds=float(u(76)),auto=False,own=ids(get(1)),send=send(get(0),get(2)),start_messages=['activate','start']))
        elif kind=='MissionObjective':
            match=re.match(r'D_(Primary|Secondary)_Objective_Name_%d_(\d)$'%levels[0],s(76)); assert match,(level,s(76))
            text=table[primary+int(match[2])-1] if match[1]=='Primary' else table[secondary[int(match[2])]]
            result['objectives'].append(dict(base,active=u(60)==1,primary=match[1]=='Primary',escape=False,text=text.strip().rstrip('.'),own=ids(get(4)),shown=send(get(0),get(5)),send=send(get(1),get(6))))
        elif kind=='DemoCharge': result['charges'].append(dict(base,own=ids(get(2)),enabled=True,planted=send(get(0),get(3)),blast=[x for x in (send(get(1),get(4)),) if x]))
        elif kind=='Dispatcher': result['relays'].append(dict(base,when=[MESSAGES[m] for m in get(0) if m in MESSAGES],own=ids(get(2)),send=send(get(1),get(3))))
        elif kind=='GagTrigger':
            result['scripts'].append(area(dict(base,near=u(88)==2 and u(96)==0,once=u(92)==1,own=ids(get(0)),script=s(100))))
        elif kind.startswith('Action_'):
            step={'order':u(60)}; script=s(64)
            if kind=='Action_Message':
                if not send(get(0),get(1)): continue
                step.update(do='send',send=send(get(0),get(1)))
            elif kind=='Action_Wait': step.update(do='wait',seconds=f(68))
            elif kind=='Action_WaitForMessage': step.update(do='until',message=MESSAGES[u(68)],own=ids(get(0)))
            elif kind=='Action_EndTheLevel': step.update(do='end')
            elif kind=='Action_KillPlayer': step.update(do='kill')
            else: continue
            steps[script].append(step)
        elif kind=='EndLevelTrigger': result['ends'].append(area(dict(base,win=True,own=ids(get(0)))))
        elif kind=='CheckpointTrigger': result['checkpoints'].append(area(dict(base)))
        elif kind=='NPCSpawnPoint':
            result['spawners'].append(dict(base,yaw=yaw,party=party(e['instance_name']),team='Allies' if u(88)==1 else 'Axis',active=True,total=u(216),alive=max(1,u(220)),first=f(248),again=[f(256),f(260)],uniform=CHARACTERS[stem(s(104)).lower()],weapon=weapon(s(108)),squad=s(264),own=ids(get(2)),birth=send(get(0),get(3)),death=send(get(1),get(4))))
        elif kind=='SquadObjective_New': result['places'].append(dict(base,squad=party(e['instance_name']),own=ids(get(1)),arrive=[x for x in (send(get(0),get(4)),) if x]))
        elif kind=='WeaponPowerup':
            name=stem(s(60)).lower()
            if not name: continue
            if name in AMMO|ROCKETS: result['pickups'].append(dict(base,item='rocket' if name in ROCKETS else 'ammo',amount=0))
            else: result['pickups'].append(dict(base,item=weapon(s(60)) if not name.startswith('naf_') else 'grenade',amount=3))
        elif kind=='ObjectiveBead': result['beads'].append(dict(base,own=ids(get(0)),on=u(64)==1))
        elif kind=='SmartObject' and 'XX_CSC_Indicator' in s(60): result['beads'].append(dict(base,own=ids(get(0)),on=None))
        elif kind in ('MMGPoint','ArtilleryPoint'):
            big=kind=='ArtilleryPoint'; first=4 if big else 6
            item=dict(base,yaw=yaw,weapon=STATIONS[stem(s(88))],use=send(get(0) if big else get(2),get(4 if big else 8)),leave=send(get(1) if big else get(3),get(5 if big else 9)),near=[] if big else send(get(0),get(6)),radius=max(1.6,min(3.0,f(64))),swing=f(112) if not big else 70.0)
            result['stations'].append(item)
        elif kind=='CSATrigger': result['switches'].append(area(dict(base,send=send(get(0),get(2)))))
        elif kind=='ExplosionObject':
            if ids(get(0)): result['blasts'].append(dict(base,own=ids(get(0))))
        elif kind=='EffectsPackage':
            if EXPLOSIONS.search(stem(s(60))) and ids(get(0)): result['blasts'].append(dict(base,own=ids(get(0))))
        elif kind=='Player': result['start']={'at':at,'yaw':yaw,'primary':weapon(s(72)),'sidearm':weapon(s(76)),'grenade':weapon(s(80))}
        elif '.sob' in s(60).lower() and 'Light' not in kind:
            sob=stem(s(60)).lower(); before,after,empty=pick(level,sob,names)
            door='door' in sob and sob!='mon_door_502'
            mode='safe' if 'safe' in sob else ('door' if door else 'object')
            # What the player breaks himself; everything else changes only when the mission says so.
            tough={'mon_door_502':'wood','torpedo_103':'thin','fueltanksob':'metal','1_201_car':'metal','car_1_202':'metal','aagun_1_202':'metal','ammo_pile_403':'metal','truck1':'metal','aa_gun_601':'metal','fuel_tank_601':'metal','ammopile':'metal'}.get(sob,'thin' if mode=='safe' else '')
            tag=lambda name:'h2_%d_%s'%(level,name) if name else ''
            lift={'blast_door_up':5.4,'blast_door_down':-5.4}.get(sob,0)
            solid=door or mode=='safe' or sob.startswith('uboat') or sob in ('barricadesob','ropessob','blockade','gate','fueltanksob','1_201_car','car_1_202','aagun_1_202','ammo_pile_403','truck1','aa_gun_601','fuel_tank_601','ammopile','generator','mon_door_502') or sob.startswith('column')
            result['objects'].append(dict(base,yaw=yaw,basis=h1.basis(e['transform_3x4_original']),kind=mode,model=tag(before),wreck=tag(after),empty=tag(empty),lift=lift,solid=solid,tough=tough,own=ids(get(0)),send=send(get(1),get(2))))
    for item in result['scripts']:
        todo=sorted(steps.get(item.pop('script'),[]),key=lambda x:x['order'])
        item['steps']=[{k:v for k,v in step.items() if k!='order'} for step in todo]
    result['scripts']=[x for x in result['scripts'] if x['steps']]
    settle(result,level)
    # what an earlier level of the mission finished is not asked for again
    result['objectives']=[x for x in result['objectives'] if not (x['carried'] and x['text'] in finished)]
    finished|={x['text'] for x in result['objectives'] if not x['carried']}
    rule=rules[level]; number='' if len(levels)==1 else ' %d/%d'%(index+1,len(levels))
    clean=lambda x:re.sub(r'\s+',' ',x.replace('\\n',' ')).strip()
    result.update(title=table[title]+number,briefing=clean(table[briefing[0]]+' '+table[briefing[1]]),kind='h2',accuracy=rule['accuracy'],kills=rule['kills'])
    return result

def sends(data):
    """Every [messages, groups] pair of a mission."""
    def walk(value):
        if isinstance(value,dict):
            for v in value.values(): yield from walk(v)
        elif isinstance(value,list):
            if len(value)==2 and isinstance(value[0],list) and isinstance(value[1],list) and value[0] and all(isinstance(x,str) for x in value[0]): yield value
            else:
                for v in value: yield from walk(v)
    yield from walk({k:v for k,v in data.items() if isinstance(v,list)})

def settle(data,level):
    """What starts on or off, and which objectives belong to this level."""
    dead=set()
    for _ in range(3): # an objective that is never met here sends nothing on
        told=collections.defaultdict(set)
        for messages,targets in sends(dict(data,objectives=[x for x in data['objectives'] if x['name'] not in dead])):
            for g in targets: told[g]|=set(messages)
        dead={x['name'] for x in data['objectives'] if not any('success' in told[g] for g in x['own'])}
    heard=lambda item:set().union(*[told[g] for g in item['own']]) if item['own'] else set()
    for item in data['spawners']: item['active']=not heard(item)&{'activate','enable','reset'}
    for item in data['charges']: item['enabled']=not heard(item)&{'activate','enable'}
    for item in data['beads']:
        if item['on'] is None: item['on']=not heard(item)&{'activate','enable','show'}
    for item in data['ends']: item['on']=not item['own'] or not heard(item)&{'activate','enable'}
    for item in data['scripts']: item['start']=['activate','start'] if heard(item)&{'activate','start'} else ['enable']
    # A door nobody ever opens (one in 301, on the way to the exit) opens for whoever comes up to it.
    for item in data['objects']:
        if item['kind']=='door' and not item['lift'] and not heard(item)&{'activate','enable'}:
            print('     opens on approach:',item['name'])
            data['triggers'].append(dict(name='Open_'+item['name'],at=item['at'],radius=2.2,top=2.0,bottom=-2.0,enabled=True,once=True,enter=[[['activate'],item['own']]],exit=[],own=[]))
    kept=[]
    for item in data['objectives']:
        known=heard(item)
        item['carried']='success' not in known # begun here, finished in a later level: reaching the end is enough
        if item['carried'] and (not item['primary'] or not (item['active'] or known&{'add','activate'})): continue
        kept.append(item)
    data['objectives']=sorted(kept,key=lambda x:not x['primary'])

def rules():
    found={}
    for level in ET.parse(SOURCE/'game.xml').getroot().iter('level'):
        if re.match(r'1_[1-7]0\d$',level.get('name','')) and level.find('req_accuracy') is not None:
            found[int(level.get('name')[2:])]={'accuracy':int(level.find('req_accuracy').get('normal')),'kills':int(level.find('req_kills').get('normal'))}
    return found

def awards():
    """locks.xml of Heroes 2; what each rule asks for stands in the texts here, which the game's own then replace."""
    made=[]
    def add(own,name,text,**rule): made.append({'id':'h2_'+own,'name':name,'text':text,'rule':dict(rule,game='h2')})
    for d,(key,name) in enumerate((('participant','Campaign Participant'),('victor','Campaign Victor'),('heroism','Campaign Heroism')),1): add(key,name,'Complete the Heroes 2 campaign on %s'%('Green','Veteran','Hero')[d-1],kind='campaign',key='h2',difficulty=d)
    add('marksmanship','Marksmanship','Complete a Heroes 2 mission with 75% accuracy',kind='accuracy',value=75)
    add('endurance','Endurance','Complete a Heroes 2 mission without taking damage',kind='unhurt')
    for d,key in enumerate(('basic','senior','hero'),1): add('survivor_'+key,'Survivor, '+('Green','Veteran','Hero')[d-1],'Complete a Heroes 2 mission on %s without dying'%('Green','Veteran','Hero')[d-1],kind='undying',difficulty=d)
    for key,name,value in (('basic','Basic',100),('senior','Senior',250),('master','Master',500)): add('combat_'+key,'Combat Action, '+name,'%d kills in Heroes 2 missions'%value,kind='total',key='h2_kills',value=value)
    for key,name,value,text in (('headshots','Sharpshooter',100,'headshots'),('pistol','Pistol Badge',50,'kills with pistols'),('smg','Assault Badge',250,'kills with submachine guns'),('lmg','Support Badge',150,'kills with the BAR or StG 44'),('rifle','Rifle Badge',50,'kills with rifles'),('sniper','Sniper Badge',50,'kills with scoped rifles'),('shotgun','Shotgun Badge',50,'kills with the shotgun'),('rocket','Rocket Badge',25,'kills with rocket launchers'),('grenade','Grenade Badge',25,'kills with grenades'),('mounted','Machine Gun Badge',50,'kills with a mounted MG42'),('melee','Melee Badge',25,'kills by melee')):
        add(key,name,'%d %s in Heroes 2 missions'%(value,text),kind='total',key='h2_'+key,value=value)
    add('expert','Weapon Expert','',kind='each',keys=['h2_'+k for k in ('pistol','smg','lmg','rifle','sniper','shotgun','rocket','grenade','mounted','melee')])
    # The game's own names and texts, in the same order.
    raw=(SOURCE.parent/'locale/eng_us.loc').read_bytes(); words=raw[len(raw)%2:].decode('utf-16le','replace').split('\0')
    for k,award in enumerate(made): award.update(name=words[2755+2*k].strip(),text=words[2709+2*k].strip())
    made[-1]['text']='Awarded for getting at least 1 kill with each kind of weapon in the game.' # weapons are counted by kind here
    return made

def decode_picture(image,path,model,decode_image):
    """Heroes 2 pictures may have a 16-bit palette (0x3a); which kind stands in the model's own drawing commands (0xC5)."""
    offset,=struct.unpack_from('<I',image,20); word,=struct.unpack_from('<I',image,offset); palette=offset+(word>>8)
    width,height=struct.unpack_from('<2H',image,offset+4)
    if word&255==0x45 and (word>>8)<16+width*height: # half a byte per pixel: the block kind without its own alpha
        image=image[:offset]+bytes([0x44])+image[offset+1:]
    if word&255 not in (0x5C,0x5D) or palette>=len(image) or image[palette]!=0x3a: return h1.decode_prop_image(image,path,decode_image)
    import importlib.util
    spec=importlib.util.spec_from_file_location('eagl_h2',ROOT/'tools/mohh2/eagl_models.py'); reader=importlib.util.module_from_spec(spec); spec.loader.exec_module(reader)
    forms={w&3 for w in struct.unpack('<%dI'%(len(model)//4),model[:len(model)//4*4]) if w>>8==0xC500FF}
    reader.decode_texture(image,path,palette_format=next(iter(forms)) if len(forms)==1 else 2) # not stated: every scenery picture of these levels is 4444

def export_props(wanted):
    from export_verified_skies import decode_model
    from recover_cpt import write_glb
    from recover_roster import decode_image
    folder=OUT/'props'; folder.mkdir(parents=True,exist_ok=True); lost=[]
    for level in LEVELS:
        names=wanted.get(level,set())
        if not names: continue
        found,symbols,stream=models(level)
        pool=stream.blob(next(r for r in stream.records if r['type']==0xEE14BFD7)); images={}
        for offset in struct.unpack_from('<%dI'%struct.unpack_from('<I',pool,4)[0],pool,8):
            size,=struct.unpack_from('<I',pool,offset+4); image=pool[offset:offset+size]; images.setdefault(image[16:20].decode('latin1'),[]).append(image)
        for name in sorted(names):
            blob=found[name]; draws=[]
            for index,entry in enumerate([0x14,0x1c]):
                offset,size=struct.unpack_from('<2I',blob,entry)
                if not size: continue
                for draw in decode_model(blob[offset:offset+size],symbols[struct.unpack_from('<I',blob,0x38+index*4)[0]]):
                    draw['material']+='__PropPart_'+str(index); draws.append(draw)
            scratch=ROOT/'logs/campaign_prop_textures'/('h2_%d_%s'%(level,name)); scratch.mkdir(parents=True,exist_ok=True); manifest=[]
            for tag in sorted({d['texture'] for d in draws if d['texture']}):
                same={hashlib.sha256(x).hexdigest():x for x in images.get(tag,[])}
                if not same: lost.append((level,name,tag)); continue
                if len(same)>1: lost.append((level,name,tag,'%d pictures'%len(same)))
                image=next(iter(same.values()))
                filename='texture_'+tag.encode('latin1').hex()+'.png'
                try: decode_picture(image,scratch/filename,blob,decode_image)
                except Exception as error: lost.append((level,name,tag,str(error),struct.unpack_from('<I2H',image,struct.unpack_from('<I',image,20)[0]),len(image))); continue
                manifest.append({'tag':tag,'png':filename,'sha256':hashlib.sha256(image).hexdigest()})
            (scratch/'manifest.json').write_text(json.dumps(manifest))
            path=folder/('h2_%d_%s.glb'%(level,name))
            with contextlib.redirect_stdout(io.StringIO()): write_glb(draws,scratch,path)
            side=path.with_suffix('.recovery.json'); info=json.loads(side.read_text()); side.unlink()
            print(level,name,info['triangles'],info['bounds'],info['unresolved_texture_tags'] or '')
    print('textures to check:',lost)

def main():
    args=argparse.ArgumentParser(); args.add_argument('--props',action='store_true'); args=args.parse_args()
    table=texts(); rule=rules(); wanted=collections.defaultdict(set)
    for mission in MISSIONS:
        finished=set()
        made=[(level,export(level,table,rule,mission,finished)) for level in mission[2]]
        for index,(level,data) in enumerate(made):
            # A primary one that a later level of the mission shows again is carried on there, however far it got here.
            later={x['text'] for _,other in made[index+1:] for x in other['objectives']}
            for item in data['objectives']: item['carried']|=item['primary'] and item['text'] in later
            for item in data['objects']: wanted[level]|={re.sub(r'^h2_\d+_','',item[k]) for k in ('model','wreck','empty') if item[k]}
            (OUT/f'missions/{data["id"]}.json').write_text(json.dumps(data,separators=(',',':'),ensure_ascii=False)+'\n',encoding='utf8')
            print(data['id'],data['title'],{k:len(v) for k,v in data.items() if isinstance(v,list) and v})
            for item in data['objectives']: print('    ','P' if item['primary'] else 's','carried' if item['carried'] else '',item['text'])
    path=OUT/'campaign.json'; index=json.loads(path.read_text(encoding='utf8'))
    index['campaigns']=[c for c in index['campaigns'] if c['id']!='h2']+[{'id':'h2','title':'HEROES 2','game':'h2','missions':['h2_1_%d'%n for n in LEVELS]}]
    index['awards']=[a for a in index['awards'] if not a['id'].startswith('h2_')]+awards()
    path.write_text(json.dumps(index,indent=1,ensure_ascii=False)+'\n',encoding='utf8')
    if args.props: export_props(wanted)
if __name__=='__main__': main()
