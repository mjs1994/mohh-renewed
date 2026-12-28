"""Validate exported PCK contents and boot each pack with the desktop engine."""
from pathlib import Path
import hashlib
import json
import struct
import subprocess
import time
import zipfile
import re
import os
import argparse
import tarfile
from prepare_branding import validate_vita_assets

PROJECT=Path(__file__).resolve().parents[1]


def inspect(data, allow_source=False):
    if data[:4]!=b'GDPC' or struct.unpack_from('<I',data,4)[0]!=1:raise ValueError('Unexpected Godot 3 PCK header')
    count=struct.unpack_from('<I',data,84)[0];pos=88;files={};catalogs={};import_configs={};sample_hashes={};visibility_scene_hashes={};runtime_hashes={}
    for _ in range(count):
        n=struct.unpack_from('<I',data,pos)[0];pos+=4
        name=data[pos:pos+n].rstrip(b'\0').decode();pos+=n
        offset,size=struct.unpack_from('<2Q',data,pos);digest=data[pos+16:pos+32];pos+=32
        if offset+size>len(data) or hashlib.md5(data[offset:offset+size]).digest()!=digest:raise ValueError('Invalid packed file: '+name)
        files[name]=size
        if name.startswith('res://assets/map_runtime/') and name.endswith('/runtime.bin'):
            runtime_hashes[name]=hashlib.sha256(data[offset:offset+size]).hexdigest()
        if name.startswith('res://assets/map_visibility/') and name.endswith('/chunks.scn'):
            visibility_scene_hashes[name]=hashlib.sha256(data[offset:offset+size]).hexdigest()
        if name.endswith('.json'):
            catalogs[name]=json.loads(data[offset:offset+size])
        elif name.endswith('.import'):
            import_configs[name]=data[offset:offset+size].decode('utf-8',errors='replace')
        elif name.startswith('res://.import/') and name.endswith('.sample'):
            sample_hashes[name]=hashlib.sha256(data[offset:offset+size]).hexdigest()
    required=['res://assets/weapons/catalog.json','res://assets/maps/2_285/collision.bin','res://assets/maps/2_285/map.json','res://assets/maps/2_285/scenery.glb.import','res://assets/maps/2_285/sky.glb.import','res://assets/maps/2_285/collision_editable.glb.import','res://assets/characters/catalog.json','res://assets/characters/animation_libraries.json','res://assets/characters/animations.json','res://scenes/holland_bridge.tscn','res://assets/ui/original/mainhud.fnt','res://assets/ui/hud/cros_29e6b28b.png.import']
    required += ['res://platform/artwork/generated/windows.ico', 'res://scripts/developer_tools.gd' if allow_source else 'res://scripts/developer_tools.gd.remap']
    required.append('res://assets/mohh1/multiplayer_layouts/catalog.json')
    # Campaign films: the video for the desktops, or flipbook and sound for the consoles, never both; a server has none.
    video,book,voice=(sum(n.startswith('res://assets/films/') and n.endswith(e) for n in files) for e in ('.ogv','.bin','.ogg.import'))
    if (video,book,voice) not in ([(0,0,0)] if allow_source else [(12,0,0),(0,12,12)]):raise ValueError('Campaign films in the pack: %d videos, %d flipbooks, %d sounds'%(video,book,voice))
    missing=[p for p in required if p not in files]
    if missing:raise ValueError('Missing packed resources: '+str(missing))
    visibility_manifests = {path: item for path, item in catalogs.items()
                            if path.startswith('res://assets/map_visibility/') and path.endswith('/manifest.json')}
    expected_visibility = {p.parent.name for p in (PROJECT/'assets/maps').glob('*/scenery.glb')}
    if {p.split('/')[-2] for p in visibility_manifests} != expected_visibility:
        raise ValueError('Pack does not contain all map visibility manifests')
    for path, item in visibility_manifests.items():
        scene = path.replace('manifest.json', 'chunks.scn')
        if scene not in files or item.get('schema') != 1 or visibility_scene_hashes.get(scene) != item.get('scene_sha256'):
            raise ValueError('Missing visibility geometry: '+scene)
        if item != json.loads((PROJECT/path.removeprefix('res://')).read_text()):
            raise ValueError('Packed visibility manifest differs from source: '+path)
    runtime_manifests = {path:item for path,item in catalogs.items()
                         if path.startswith('res://assets/map_runtime/') and path.endswith('/manifest.json')}
    if {path.split('/')[-2] for path in runtime_manifests} != expected_visibility:
        raise ValueError('Missing packed runtime map caches')
    for path,item in runtime_manifests.items():
        binary = path.replace('manifest.json','runtime.bin')
        if runtime_hashes.get(binary) != item.get('sha256'):
            raise ValueError('Packed runtime cache hash mismatch: '+binary)
        if item != json.loads((PROJECT/path.removeprefix('res://')).read_text()):
            raise ValueError('Packed runtime manifest differs: '+path)
    dynamic=[]
    flags=catalogs.get('res://assets/objectives/original_flags/catalog.json',{})
    if len(flags.get('models',{})) != 4:
        raise ValueError('Original flag catalog is missing or incomplete')
    dynamic.extend(model['path'] for model in flags['models'].values())
    for path, metadata in catalogs.items():
        if path.startswith('res://assets/maps/') and path.endswith('/map.json'):
            sky_mesh=metadata.get('sky_profile',{}).get('mesh','')
            if sky_mesh:
                dynamic.append(sky_mesh)
    for item in catalogs['res://assets/weapons/catalog.json']:
        dynamic.extend(item[k] for k in ('path','arms_animations','gun_animations','icon') if k in item)
    for item in catalogs['res://assets/characters/catalog.json']:
        dynamic.extend(item[k] for k in ('path','arms_path','portrait'))
    dynamic.extend(catalogs['res://assets/characters/animation_libraries.json'].values())
    missing=[p for p in set(dynamic) if p+'.import' not in files and p not in files]
    if missing:raise ValueError('Missing dynamically loaded resources: '+str(missing))
    audio=catalogs.get('res://assets/audio/h1_aliases.json')
    if not audio:
        raise ValueError('Missing runtime H1 audio alias catalog')
    mp40_ids=audio.get('aliases',{}).get('WpnFire_PC_MP40',[])
    mp40_loop_ids=audio.get('aliases',{}).get('WpnFire_PC_MP40_LP',[])
    mp40_loop_override=audio.get('reviewed_alias_overrides',{}).get('WpnFire_PC_MP40_LP',{})
    if mp40_ids != [245]:
        raise ValueError('MP40 canonical PC attack alias no longer resolves to sample_0245.wav')
    if mp40_loop_ids != [96] or mp40_loop_override.get('review_sample_ids') != [96]:
        raise ValueError('MP40 reviewed runtime loop is not mapped to sample_0096.wav')
    audio_resources=0
    for sample_id, sample in audio.get('samples',{}).items():
        source=sample.get('path','')
        config=source+'.import'
        if config not in files:
            raise ValueError('Missing packed audio import config: '+config)
        import_path=re.search(r'^path="([^"]+)"',import_configs.get(config,''),re.M)
        if not import_path or import_path.group(1) not in files:
            raise ValueError('Missing imported audio sample: '+source)
        audio_resources+=1
    def imported_sample_hash(source):
        config=import_configs.get(source+'.import','')
        path=re.search(r'^path="([^"]+)"',config,re.M)
        return sample_hashes.get(path.group(1),'') if path else ''
    selected_mp40_path=audio.get('samples',{}).get(str(mp40_loop_ids[0]),{}).get('path','')
    if not selected_mp40_path or not imported_sample_hash(selected_mp40_path):
        raise ValueError('MP40 reviewed loop sample is not present as an imported runtime audio resource')
    airfield_map=catalogs.get('res://assets/maps/2_182/map.json',{})
    airfield=airfield_map.get('sky_source_verified',{})
    sky_mesh=airfield_map.get('sky_profile',{}).get('mesh','')
    sky_config=sky_mesh+'.import'
    if airfield.get('map_id')!='2_182' or not airfield.get('source_sha256') or airfield_map.get('sky_profile',{}).get('panorama'):
        raise ValueError('Airfield pack lacks its own verified source sky')
    sky_target=re.search(r'^path="([^"]+)"',import_configs.get(sky_config,''),re.M)
    if sky_config not in files or not sky_target or sky_target.group(1) not in files:
        raise ValueError('Airfield source sky import is missing from the pack')
    profiler_build=catalogs.get('res://assets/profiling/build.json')
    if profiler_build:
        profiler_present='res://scripts/runtime_profiler.gd.remap' in files or (allow_source and 'res://scripts/runtime_profiler.gd' in files)
        if len(profiler_build.get('source_sha256','')) != 64 or not profiler_present:
            raise ValueError('Profiler build metadata or compiled script is missing')
    return {'files':count,'dynamic_dependencies_checked':len(set(dynamic)),
            'audio_samples_checked':audio_resources,'mp40_attack_sample_ids':mp40_ids,
            'mp40_fallback_matches_recovered_sample':True,
            'airfield_sky_geometry':'2_182','airfield_sky_textures':airfield.get('textures',[]),
            'airfield_sky_resource':sky_mesh,
            'required_resources_present':True,'file_hashes_valid':True,'profiler_build':profiler_build}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=["all", "vita", "switch", "server"], nargs="?", default="all")
    args = parser.parse_args()
    engine=json.loads((PROJECT/'tools/engine.local.json').read_text())['editor'];report=[]
    if args.target == 'server':
        pack=PROJECT/'builds/server/heroes-server.pck'
        item={'platform_pack':'server',**inspect(pack.read_bytes(),allow_source=True)}
        with zipfile.ZipFile(pack.parent/'heroes-dedicated-server.zip') as archive:
            manifest=json.loads(archive.read('manifest.json'))
            for entry in manifest['files']:
                with archive.open(entry['file']) as source:
                    digest=hashlib.file_digest(source,'sha256').hexdigest()
                if digest!=entry['sha256']:raise ValueError('Server ZIP hash mismatch: '+entry['file'])
                with (pack.parent/entry['file']).open('rb') as source:
                    if hashlib.file_digest(source,'sha256').hexdigest()!=digest:raise ValueError('Server ZIP differs from unpacked build: '+entry['file'])
        item['zip_hashes_verified']=True
        if manifest.get('linux_runtime_bundled',False):
            with tarfile.open(pack.parent/'heroes-dedicated-server-linux.tar.gz','r:gz') as archive:
                linux_manifest=json.load(archive.extractfile('linux-manifest.json'))
                for entry in linux_manifest['files']:
                    member=archive.getmember(entry['file'])
                    with archive.extractfile(member) as source:
                        digest=hashlib.file_digest(source,'sha256').hexdigest()
                    if digest!=entry['sha256']:raise ValueError('Linux TAR hash mismatch: '+entry['file'])
                    if entry['file'] in ['start-server.sh','godot-server.x86_64'] and member.mode&0o111!=0o111:
                        raise ValueError('Linux executable permissions missing: '+entry['file'])
            if b'\r' in (pack.parent/'start-server.sh').read_bytes():raise ValueError('Linux launcher contains CRLF')
            provenance=json.loads((pack.parent/'linux-runtime.json').read_text())
            with (pack.parent/'godot-server.x86_64').open('rb') as source:
                if hashlib.file_digest(source,'sha256').hexdigest()!=provenance['runtime_sha256']:raise ValueError('Linux runtime provenance mismatch')
            item['linux_archive_hashes_permissions_verified']=True
        user_root=PROJECT/'logs/pack_user_server'
        env=os.environ.copy()
        for key,folder in [('APPDATA','Roaming'),('LOCALAPPDATA','Local')]:
            destination=user_root/folder;destination.mkdir(parents=True,exist_ok=True);env[key]=str(destination)
        config=PROJECT/'logs/server_pack_config.json'
        config.write_text(json.dumps({'port':24656,'rotation':[{'map':'2_285','mode':'tdm'}]}))
        log=PROJECT/'logs/pack_boot_server.log'
        # Exercise the runtime actually shipped in the server package.
        command=[str(pack.parent/'heroes-server.exe') if os.name=='nt' else engine,'--main-pack',str(pack),'--no-window','--audio-driver','Dummy','--video-driver','GLES2','--','--dedicated','--server-config='+str(config)]
        with log.open('w') as output:
            process=subprocess.Popen(command,cwd=pack.parent,stdout=output,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),env=env)
            try:
                deadline=time.monotonic()+30
                while time.monotonic()<deadline:
                    text=log.read_text(errors='replace')
                    if 'ERROR:' in text:raise RuntimeError('Server pack boot error; see '+str(log))
                    if 'DEDICATED_MATCH_READY' in text:
                        time.sleep(1)
                        if 'ERROR:' in log.read_text(errors='replace'):raise RuntimeError('Server pack runtime error')
                        item['desktop_boot']=True;item['dedicated_boot']=True;break
                    if process.poll() is not None:raise RuntimeError('Server pack exited before ready')
                    time.sleep(.1)
                else:raise RuntimeError('Server pack boot timeout')
            finally:
                if process.poll() is None:process.terminate();process.wait(timeout=10)
        (PROJECT/'logs/server_pack_validation.json').write_text(json.dumps(item,indent=2))
        client_log=PROJECT/'logs/pack_boot_client.log'
        client_command=[str(pack.parent/'heroes-server.exe') if os.name=='nt' else engine,'--main-pack',str(pack),'--no-window','--audio-driver','Dummy','--video-driver','GLES2']
        with client_log.open('w') as output:
            process=subprocess.Popen(client_command,cwd=pack.parent,stdout=output,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),env=env)
            try:
                deadline=time.monotonic()+30
                while time.monotonic()<deadline:
                    text=client_log.read_text(errors='replace')
                    if 'ERROR:' in text:raise RuntimeError('Packaged client boot error; see '+str(client_log))
                    if 'HEROES_READY' in text:
                        item['desktop_client_boot']=True;break
                    if process.poll() is not None:raise RuntimeError('Packaged client exited before ready')
                    time.sleep(.1)
                else:raise RuntimeError('Packaged client boot timeout')
            finally:
                if process.poll() is None:process.terminate();process.wait(timeout=10)
        (PROJECT/'logs/server_pack_validation.json').write_text(json.dumps(item,indent=2))
        print('PASS dedicated server PCK inventory and '+('packaged Windows runtime' if os.name=='nt' else 'engine')+' boot',flush=True)
        return
    vita_pack=PROJECT/'builds/vita/desktop-check.pck'
    if args.target in ('all','vita'):
        with zipfile.ZipFile(PROJECT/'builds/vita/medal-of-honor-heroes-renewed.vpk') as z:
            validate_vita_assets(z)
            vita=z.read('game_data/game.pck')
        vita_pack.write_bytes(vita)
    for name,pack in [('switch',PROJECT/'builds/switch/medal-of-honor-heroes-renewed.pck'),('vita',vita_pack)]:
        if args.target not in ('all', name): continue
        item={'platform_pack':name,**inspect(pack.read_bytes())};log=PROJECT/'logs'/('pack_boot_'+name+'.log')
        user_root=PROJECT/'logs'/('pack_user_'+name)
        env=os.environ.copy()
        for key,folder in [('APPDATA','Roaming'),('LOCALAPPDATA','Local')]:
            destination=user_root/folder
            destination.mkdir(parents=True,exist_ok=True)
            env[key]=str(destination)
        env['GODOT_NO_MOUSE_CAPTURE']='1'
        command=[engine,'--main-pack',str(pack),'--no-window','--audio-driver','Dummy','--video-driver','GLES2']
        if item['profiler_build']: command+=['--','--runtime-profile']
        with log.open('w') as output:
            process=subprocess.Popen(command,cwd=pack.parent,stdout=output,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),env=env)
            try:
                deadline=time.monotonic()+30
                while time.monotonic()<deadline:
                    text=log.read_text(errors='replace')
                    if 'ERROR:' in text or 'SCRIPT ERROR:' in text:raise RuntimeError('Export boot failed: '+text)
                    if 'HEROES_READY' in text:
                        if item['profiler_build']:
                            match=re.search(r'^PERF_LOG (.+)$',text,re.M)
                            if not match: raise RuntimeError('Pack did not start its profiler')
                            capture=Path(match.group(1).strip()).resolve()
                            if not capture.is_relative_to(user_root.resolve()): raise ValueError('Unexpected profiler output path')
                            records=[]
                            if capture.exists():
                                for line in capture.read_text(encoding='utf-8').splitlines():
                                    try:records.append(json.loads(line))
                                    except json.JSONDecodeError:break # Writer may be appending its final line.
                            if not records or records[0].get('build',{}).get('source_sha256') != item['profiler_build']['source_sha256']:
                                raise ValueError('Pack profiler build identity does not match its metadata')
                            if not any(r.get('type')=='window' and r.get('reason')=='interval' for r in records):
                                time.sleep(.2)
                                continue
                            item['profiler_desktop_capture_verified']=True
                        item['desktop_boot']=True;break
                    if process.poll() is not None:raise RuntimeError('Export process exited before ready')
                    time.sleep(.2)
                else:raise RuntimeError('Export boot timeout')
            finally:
                if process.poll() is None:process.terminate();process.wait(timeout=10)
        report.append(item);print('PASS',name,'PCK contents and desktop boot',flush=True)
    (PROJECT/'logs/pack_validation.json').write_text(json.dumps(report,indent=2))


if __name__=='__main__':main()
