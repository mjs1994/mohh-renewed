"""One entry point for APK, Windows, macOS, Linux, Vita and Switch NSP/NRO builds."""
import re
from pathlib import Path
import argparse, hashlib, json, os, shutil, struct, subprocess, sys, tempfile, urllib.request, zipfile
from datetime import datetime, timezone
from prepare_branding import TITLE, VITA_EXPORT_TITLE, prepare, finish_vita, brand_windows, validate_vita_assets

ROOT=Path(__file__).resolve().parents[1]
# Added to a desktop build's folder name, for when the usual folder's game is running and cannot be replaced.
FOLDER_SUFFIX=''
TARGETS=('apk','exe','macos','linux','vita','nsp')
TEMPLATES={'apk':['android_debug.apk'],'exe':['windows_64_release.exe'],
           'macos':['osx.zip'],'ios':['iphone.zip'],'linux':['linux_x11_64_release'],'vita':['vita_release.zip'],
           'switch':['switch_release.nro','switch_applet_splash.rgba.gz'],'nsp':['switch_release.nro','switch_applet_splash.rgba.gz']}
STANDARD={'apk':('Android','Android','medal-of-honor-heroes-renewed.apk'),
          'exe':('Windows Client','Windows Desktop','medal-of-honor-heroes-renewed.exe'),
          'linux':('Linux Client','Linux/X11','medal-of-honor-heroes-renewed.x86_64'),
          'macos':('macOS Client','Mac OSX','medal-of-honor-heroes-renewed.zip'),
          'ios':('iOS','iOS','medal-of-honor-heroes-renewed.ipa')}
EXCLUDE='tools/*,docs/*,logs/*,platform/vita/*,scratch/*,research/*,editable_maps/*,builds/*,*.md,*.py,assets/arms/*,icon.svg,assets/mohh2/audio/*,assets/mohh2/maps/*,assets/mohh2/models/*,assets/mohh2/placements/*,assets/mohh2/previews/*,assets/mohh2/probe/*,assets/mohh2/textures/*,assets/mohh1/placements/*'

def desktop_ship_file(relative,target):
    name=Path(relative).as_posix()
    executable=STANDARD[target][2]
    return name in {executable,Path(executable).with_suffix('.pck').name,'icon.png' if target=='linux' else executable,'install-launcher.sh' if target=='linux' else executable}

def configuration(path):
    data=json.loads((ROOT/'tools/engine.local.json').read_text())
    data.update(json.loads(path.read_text()) if path.exists() else {})
    data.setdefault('android_sdk',str(Path(os.environ.get('LOCALAPPDATA',Path.home()))/'Android/Sdk'))
    data.setdefault('java_home',str(Path(shutil.which('java') or '').parent.parent))
    return data

def requirements(target,config):
    problems=[]
    if not Path(config['editor']).is_file():problems.append('Godot/Homebrodot editor missing')
    for name in TEMPLATES[target]:
        if not (Path(config['templates'])/name).is_file():problems.append('Export template missing: '+name)
    if target=='apk':
        if not (Path(config['android_sdk'])/'platform-tools/adb.exe').exists() and not (Path(config['android_sdk'])/'platform-tools/adb').exists():problems.append('Android SDK platform-tools missing')
        if not list((Path(config['android_sdk'])/'build-tools').glob('*/apksigner*')):problems.append('Android SDK build-tools/apksigner missing')
        if not (Path(config['java_home'])/'bin'/('keytool.exe' if os.name=='nt' else 'keytool')).is_file():problems.append('Java keytool missing; set java_home')
    if target=='ios':
        import ios_export
        if ios_export.problem():problems.append(ios_export.problem())
    if target=='nsp':
        nsp=config.get('nsp',{})
        for name in ['tool','main','npdm','keys']:
            if not nsp.get(name) or not Path(nsp[name]).is_file():problems.append('NSP requires nsp.'+name+' in tools/packager.local.json')
        if not nsp.get('title_id'):problems.append('NSP requires nsp.title_id')
        elif len(str(nsp['title_id']))!=16 or any(c not in '0123456789abcdefABCDEF' for c in str(nsp['title_id'])):problems.append('nsp.title_id must contain exactly 16 hexadecimal digits')
    return problems

def run(command,log,env=None,timeout=600,cwd=ROOT):
    log.parent.mkdir(parents=True,exist_ok=True)
    with log.open('w') as output:
        result=subprocess.run([str(x) for x in command],cwd=cwd,env=env,stdout=output,stderr=subprocess.STDOUT,
                              creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),timeout=timeout)
    if result.returncode:raise RuntimeError(f'Command failed ({result.returncode}); see {log.relative_to(ROOT)}')
    return log.read_text(errors='replace')

def link_or_copy(source,target):
    target.parent.mkdir(parents=True,exist_ok=True)
    try:os.link(source,target)
    except OSError:shutil.copy2(source,target)

def project_version():
    return re.search(r'config/version="([^"]+)"',(ROOT/'project.godot').read_text()).group(1)

def version_code():
    """Android's number for the version: 0.1.1 is 101."""
    major,minor,patch=(int(n) for n in project_version().split('.')[:3])
    return major*10000+minor*100+patch

def write_build_metadata(config):
    sources=[ROOT/'project.godot',ROOT/'export_presets.cfg',ROOT/'assets/weapons/balance.json']
    sources+=sorted((ROOT/'scripts').rglob('*.gd'))
    sources+=sorted(p for p in (ROOT/'shaders').rglob('*') if p.is_file())
    digest=hashlib.sha256()
    for source in sources:digest.update(source.relative_to(ROOT).as_posix().encode()+b'\0'+source.read_bytes())
    stamp=datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')
    # The release's version is written to boot_debug.log (BUILD line); build_id tells two packages of it apart.
    version=project_version()
    metadata={'build_id':stamp+'-'+digest.hexdigest()[:12],'version':version,'source_sha256':digest.hexdigest(),
              'source_files':len(sources),'engine':config.get('version','3.5.3.stable')}
    (ROOT/'assets/profiling/build.json').write_text(json.dumps(metadata,indent=2))

def stage_project(destination,target):
    destination.mkdir(parents=True,exist_ok=True)
    for name in ['project.godot']:
        shutil.copy2(ROOT/name,destination/name)
    for name in ['assets','.import','scripts','shaders','scenes','config','addons','platform']:
        for source in (ROOT/name).rglob('*'):
            if not source.is_file() or source.is_symlink():continue
            relative=source.relative_to(ROOT)
            # Import configurations may be rewritten by the private editor.
            if source.suffix=='.import':
                (destination/relative).parent.mkdir(parents=True,exist_ok=True)
                shutil.copy2(source,destination/relative)
            else:link_or_copy(source,destination/relative)

def private_environment(stage,config):
    env=dict(os.environ,GODOT_NO_MOUSE_CAPTURE='1')
    env['JAVA_HOME']=config['java_home']
    env['PATH']=str(Path(config['java_home'])/'bin')+os.pathsep+env.get('PATH','')
    profile=stage/'profile'
    for key,suffix in [('APPDATA','Roaming'),('LOCALAPPDATA','Local')]:
        path=profile/suffix;path.mkdir(parents=True,exist_ok=True);env[key]=str(path)
    templates=profile/'Roaming/Godot/templates/3.5.3.stable'
    for source in Path(config['templates']).rglob('*'):
        if source.is_file():link_or_copy(source,templates/source.relative_to(config['templates']))
    settings=profile/'Roaming/Godot/editor_settings-3.tres'
    settings.parent.mkdir(parents=True,exist_ok=True)
    # Android only updates an app signed with the same key. The launcher names one outside its work folder.
    keystore=Path(config.get('android_keystore') or ROOT/'builds/keys/android-debug.keystore')
    values={'export/android/android_sdk_path':config['android_sdk'],
            'export/android/java_sdk_path':config['java_home'],
            'export/android/debug_keystore':str(keystore),
            'export/android/debug_keystore_user':'androiddebugkey',
            'export/android/debug_keystore_pass':'android'}
    # Only this disposable export profile: Windows intermittently rejects the
    # packtmp backup rename. The fresh output is verified before publication.
    settings.write_text('[gd_resource type="EditorSettings" format=2]\n\n[resource]\n'+''.join(k+' = '+json.dumps(v.replace('\\','/'))+'\n' for k,v in values.items())+'filesystem/on_save/safe_save_on_backup_then_rename = false\n')
    return env,keystore

def preset(target,config):
    name,platform,filename=STANDARD[target]
    if target=='ios':
        import ios_export
        options=ios_export.options(Path(config['templates'])/'iphone.zip')
    else:options={'texture_format/bptc':False,'texture_format/s3tc':target!='apk','texture_format/etc':target=='apk'}
    if target in ['exe','linux']:
        options.update({'binary_format/64_bits':True,'binary_format/embed_pck':False,
                        'custom_template/release':str(Path(config['templates'])/TEMPLATES[target][0]).replace('\\','/')})
    if target=='exe':
        options.update({'application/icon':'res://platform/artwork/generated/windows.ico',
                        'application/modify_resources':False,
                        'application/product_name':TITLE,'application/file_description':TITLE})
    if target=='macos':
        options.update({'application/name':TITLE,'application/info':TITLE,
                        'application/icon':'res://platform/artwork/generated/macos.icns',
                        'application/identifier':'org.heroes.fieldlab','application/short_version':project_version(),
                        'codesign/enable':False,'custom_template/release':str(Path(config['templates'])/'osx.zip').replace('\\','/')})
    if target=='apk':
        options.update({'package/unique_name':'org.heroes.fieldlab','package/name':TITLE,
                        'launcher_icons/main_192x192':'res://platform/artwork/android.png',
                        'version/code':version_code(),'version/name':project_version(),'screen/orientation':0,
                        'architectures/armeabi-v7a':True,'architectures/arm64-v8a':True,
                        'permissions/internet':True,'custom_build/use_custom_build':False,
                        'custom_template/debug':str(Path(config['templates'])/'android_debug.apk').replace('\\','/')})
    exclude=EXCLUDE+',assets/films/*.ogg'
    text='[preset.0]\nname='+json.dumps(name)+'\nplatform='+json.dumps(platform)+'\nrunnable=true\ncustom_features="GLES2,packaged"\nexport_filter="all_resources"\ninclude_filter="assets/**/*.json,assets/maps/*/*.bin,assets/map_runtime/*/*.bin,assets/ui/original/frontend/*.bin,platform/artwork/generated/*.ico,platform/artwork/generated/*.icns,config/*.json"\nexclude_filter='+json.dumps(exclude)+'\nexport_path='+json.dumps(filename)+'\nscript_export_mode=1\nscript_encryption_key=""\n\n[preset.0.options]\n'
    return text+''.join(k+'='+json.dumps(v)+'\n' for k,v in options.items())

def validate_artifact(path,target):
    if not path.is_file() or path.stat().st_size<1024:raise ValueError('Missing/empty '+str(path))
    with path.open('rb') as stream:magic=stream.read(4)
    expected={'exe':b'MZ','linux':b'\x7fELF','nsp':b'PFS0'}
    if target in expected and not magic.startswith(expected[target]):raise ValueError('Invalid '+target+' header')
    if target in ['apk','macos','vita']:
        with zipfile.ZipFile(path) as archive:
            if archive.testzip():raise ValueError('Archive CRC failure')
            names=archive.namelist()
            if target=='apk' and not {'AndroidManifest.xml','classes.dex'}.issubset(names):raise ValueError('Invalid APK inventory')
            if target=='macos' and not any('.app/Contents/MacOS/' in n for n in names):raise ValueError('Missing macOS executable')
            if target=='vita' and 'eboot.bin' not in names:raise ValueError('Missing Vita executable')
            if target=='vita':validate_vita_assets(archive)
    return {'file':str(path.relative_to(ROOT)),'bytes':path.stat().st_size,'sha256':hashlib.sha256(path.read_bytes()).hexdigest()}

def standard_export(target,config):
    output=ROOT/'builds'/(target+FOLDER_SUFFIX);output.mkdir(parents=True,exist_ok=True)
    artifact=output/STANDARD[target][2]
    # Fresh workspaces prevent stale native libraries or export presets leaking
    # between targets. TemporaryDirectory only removes this explicitly owned dir.
    work=ROOT/'builds/.packager';work.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=target+'-',dir=work) as temporary:
        stage=Path(temporary);project=stage/'project';stage_project(project,target)
        env,keystore=private_environment(stage,config)
        if target=='apk' and not keystore.exists():
            keystore.parent.mkdir(parents=True,exist_ok=True)
            keytool=Path(config['java_home'])/'bin'/('keytool.exe' if os.name=='nt' else 'keytool')
            run([keytool,'-genkeypair','-keystore',keystore,'-alias','androiddebugkey','-storepass','android','-keypass','android','-storetype','JKS','-keyalg','RSA','-keysize','2048','-validity','10000','-dname','CN=Android Debug,O=Android,C=US'],ROOT/'logs/package_android_key.log')
        (project/'export_presets.cfg').write_text(preset(target,config))
        if target=='ios':
            import ios_export
            made=ios_export.export(stage,project,preset(target,config),env,config,output,run,ROOT/'logs')
            return [validate_artifact(made,target)]
        log=ROOT/'logs'/('package_'+target+'.log')
        flag='--export-debug' if target=='apk' else '--export'
        # Export to a fresh location; a previous good package cannot hide failure.
        built=stage/STANDARD[target][2]
        text=run([config['editor'],'--path',project,'--no-window','--audio-driver','Dummy','--video-driver','GLES2',flag,STANDARD[target][0],built],log,env,timeout=900)
        if 'SCRIPT ERROR:' in text or 'Export failed' in text:raise RuntimeError('Export reported errors; see '+str(log))
        if target=='exe':brand_windows(built)
        validate_artifact(built,target) if built.is_relative_to(ROOT) else None
        shutil.copy2(built,artifact)
        if target in ['exe','linux']:
            pck=built.with_suffix('.pck')
            if not pck.exists():raise RuntimeError('Desktop export did not produce its PCK')
            shutil.copy2(pck,artifact.with_suffix('.pck'))
            if target=='exe' and os.name=='nt': # it can only be started here
                smoke=run([artifact,'--no-window','--audio-driver','Dummy','--video-driver','GLES2',
                           '--script',ROOT/'tools/exported_client_test.gd','--','--expect-packaged'],
                          ROOT/'logs/package_exe_runtime.log',env,timeout=60,cwd=output)
                if '"failures":[]' not in smoke or 'SCRIPT ERROR:' in smoke or 'ERROR:' in smoke:
                    raise RuntimeError('Exported Windows runtime/debug isolation check failed; see logs/package_exe_runtime.log')
                lifecycle=run([artifact,'--no-window','--audio-driver','Dummy','--video-driver','GLES2',
                               '--script',ROOT/'tools/exported_match_end_test.gd'],
                              ROOT/'logs/package_exe_match_end.log',env,timeout=60,cwd=output)
                if '"failures":[]' not in lifecycle or 'SCRIPT ERROR:' in lifecycle or 'ERROR:' in lifecycle:
                    raise RuntimeError('Exported Windows match lifecycle check failed; see logs/package_exe_match_end.log')
            if target=='linux':
                artifact.chmod(0o755)
                shutil.copy2(ROOT/'platform/artwork/linux.png',output/'icon.png')
                installer=output/'install-launcher.sh'
                installer.write_text('''#!/bin/sh
set -eu
folder="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
destination="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$destination"
cat > "$destination/medal-of-honor-heroes-renewed.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Medal of Honor: Heroes Renewed
Exec="$folder/medal-of-honor-heroes-renewed.x86_64"
Icon=$folder/icon.png
Terminal=false
Categories=Game;ActionGame;
EOF
echo "Installed launcher for $folder"
''')
                installer.chmod(0o755)
    entries=[validate_artifact(artifact,target)]
    if target in ['exe','linux']:
        from verify_packs import inspect
        pck=artifact.with_suffix('.pck');inspect(pck.read_bytes())
        entries.append({'file':str(pck.relative_to(ROOT)),'bytes':pck.stat().st_size,'sha256':hashlib.sha256(pck.read_bytes()).hexdigest()})
        archive_path=output.with_suffix('.zip')
        with zipfile.ZipFile(archive_path,'w',zipfile.ZIP_DEFLATED) as archive:
            for source in output.rglob('*'):
                if not source.is_file():continue
                if not desktop_ship_file(source.relative_to(output),target): continue
                info=zipfile.ZipInfo(source.relative_to(output).as_posix())
                info.create_system=3
                executable=target=='linux' and (source==artifact or source.suffix in ('.sh','.desktop'))
                info.external_attr=(0o100755 if executable else 0o100644)<<16
                info.compress_type=zipfile.ZIP_DEFLATED
                archive.writestr(info,source.read_bytes())
        entries.append({'file':str(archive_path.relative_to(ROOT)),'bytes':archive_path.stat().st_size,'sha256':hashlib.sha256(archive_path.read_bytes()).hexdigest()})
    return entries

def console_export(target,config):
    output=ROOT/'builds'/target;output.mkdir(parents=True,exist_ok=True)
    suffix='.vpk' if target=='vita' else '.nro'
    artifact=output/('medal-of-honor-heroes-renewed'+suffix)
    work=ROOT/'builds/.packager';work.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=target+'-',dir=work) as temporary:
        stage=Path(temporary);project=stage/'project';stage_project(project,target)
        env,_=private_environment(stage,config)
        shutil.copy2(ROOT/'export_presets.cfg',project/'export_presets.cfg')
        built=stage/artifact.name
        preset_name='Vita Homebrew' if target=='vita' else 'Switch Homebrew'
        text=run([config['editor'],'--path',project,'--no-window','--audio-driver','Dummy','--video-driver','GLES2','--export',preset_name,built],ROOT/'logs'/('package_'+target+'.log'),env,timeout=900,cwd=project)
        if 'SCRIPT ERROR:' in text:raise RuntimeError('Console export script errors')
        if target=='vita':
            if not built.exists():
                title=VITA_EXPORT_TITLE
                candidate=project/(title+'.vpk')
                if not candidate.exists():raise RuntimeError('Vita exporter did not produce its package')
                candidate.replace(built)
            from vita_runtime import load as load_vita_runtime
            finish_vita(built,runtime=load_vita_runtime())
            validate_artifact(built,'vita')
        elif not built.exists() or built.with_suffix('.pck').read_bytes()[:4]!=b'GDPC':
            raise RuntimeError('Switch exporter did not produce NRO/PCK')
        shutil.copy2(built,artifact)
        if target=='switch':shutil.copy2(built.with_suffix('.pck'),artifact.with_suffix('.pck'))
    paths=[artifact] if target=='vita' else [artifact,artifact.with_suffix('.pck')]
    entries=[{'platform':target,'file':str(p.relative_to(ROOT)),'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in paths]
    (ROOT/'logs/build_report.json').write_text(json.dumps(entries,indent=2))
    run([sys.executable,ROOT/'tools/verify_packs.py',target],ROOT/'logs'/('package_verify_'+target+'.log'),timeout=1200)
    return entries

def nsp_export(config):
    # A real NSO/NPDM runtime is required. Renaming an NRO would not make an NSP.
    nsp=config['nsp'];console_export('switch',config)
    root=ROOT/'builds/nsp';root.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='work-',dir=root) as temporary:
        work=Path(temporary)
        for folder in ['exefs','romfs','control','out']:(work/folder).mkdir()
        for source,name in [(nsp['main'],'main'),(nsp['npdm'],'main.npdm')]:shutil.copy2(source,work/'exefs'/name)
        if (work/'exefs/main').read_bytes()[:4]!=b'NSO0':raise ValueError('nsp.main must be a Switch NSO executable')
        npdm=(work/'exefs/main.npdm').read_bytes()
        if len(npdm)<0x80 or npdm[:4]!=b'META':raise ValueError('Invalid homebrew NPDM')
        aci=struct.unpack_from('<I',npdm,0x70)[0]
        if aci+0x18>len(npdm) or npdm[aci:aci+4]!=b'ACI0':raise ValueError('NPDM lacks valid ACI0 metadata')
        if struct.unpack_from('<Q',npdm,aci+0x10)[0]!=int(nsp['title_id'],16):raise ValueError('NSP title_id must match the supplied runtime NPDM program ID')
        pack_name=nsp.get('pack_name','game.pck')
        if Path(pack_name).name!=pack_name:raise ValueError('nsp.pack_name must be a filename')
        shutil.copy2(ROOT/'builds/switch/medal-of-honor-heroes-renewed.pck',work/'romfs'/pack_name)
        data=(ROOT/'builds/switch/medal-of-honor-heroes-renewed.nro').read_bytes();end=struct.unpack_from('<I',data,0x18)[0]
        if data[end:end+4]!=b'ASET':raise ValueError('Switch NRO has no control/icon assets')
        for offset,size_at,name in [(8,16,'icon_AmericanEnglish.dat'),(24,32,'control.nacp')]:
            start=struct.unpack_from('<Q',data,end+offset)[0];size=struct.unpack_from('<Q',data,end+size_at)[0]
            (work/'control'/name).write_bytes(data[end+start:end+start+size])
        control=work/'control/control.nacp';nacp=bytearray(control.read_bytes())
        if len(nacp)<0x4000:raise ValueError('Invalid Switch NACP')
        struct.pack_into('<Q',nacp,0x3038,int(nsp['title_id'],16));control.write_bytes(nacp)
        run([nsp['tool'],'--keyset',nsp['keys'],'--exefsdir',work/'exefs','--romfsdir',work/'romfs','--controldir',work/'control','--nspdir',work/'out','--nologo'],ROOT/'logs/package_nsp.log',cwd=work,timeout=600)
        files=list((work/'out').glob('*.nsp'))
        if len(files)!=1:raise RuntimeError('NSP packer did not produce exactly one NSP')
        output=root/'medal-of-honor-heroes-renewed.nsp';shutil.copy2(files[0],output)
    return [validate_artifact(output,'nsp')]

def install_templates(archive,config):
    destination=Path(config['templates']);destination.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(archive) as source:
        version=source.read('templates/version.txt').decode().strip()
        if version!='3.5.3.stable':raise ValueError('Only matching Godot 3.5.3 templates are supported')
        for name in source.namelist():
            relative=Path(name).relative_to('templates')
            if '..' in relative.parts or relative.is_absolute():raise ValueError('Unsafe template archive path')
            if not relative.parts:continue
            target=(destination/relative).resolve()
            if not target.is_relative_to(destination.resolve()):raise ValueError('Unsafe template archive path')
            if name.endswith('/') or target.exists():continue
            target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(source.read(name))
    print('Installed missing templates in',destination)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--folder-suffix',default='',help='build the desktop version in builds/<target><suffix> instead')
    parser.add_argument('--targets',default='all',help='all or comma-separated apk,exe,macos,ios,linux,vita,nsp,switch')
    parser.add_argument('--check',action='store_true',help='Report prerequisites without exporting')
    parser.add_argument('--config',type=Path,default=ROOT/'tools/packager.local.json')
    parser.add_argument('--install-templates',type=Path,help='Install missing files from a Godot 3.5.3 TPZ')
    parser.add_argument('--download-templates',action='store_true',help='Download official matching upstream templates')
    args=parser.parse_args();config=configuration(args.config)
    global FOLDER_SUFFIX;FOLDER_SUFFIX=args.folder_suffix
    if args.download_templates:
        path=ROOT/'builds/downloads/Godot_v3.5.3-stable_export_templates.tpz';path.parent.mkdir(parents=True,exist_ok=True)
        url='https://github.com/godotengine/godot/releases/download/3.5.3-stable/'+path.name
        urllib.request.urlretrieve(url,path);install_templates(path,config)
    if args.install_templates:install_templates(args.install_templates,config)
    targets=list(TARGETS) if args.targets=='all' else args.targets.split(',')
    if any(t not in TEMPLATES for t in targets):parser.error('Unknown target')
    report=[]
    if not args.check:
        prepare()
        from bake_map_visibility import validate_all
        from bake_map_runtime import validate_all as validate_runtime
        validate_all();validate_runtime()
        write_build_metadata(config)
        from import_project import main as import_project
        import_project()
    for target in targets:
        missing=requirements(target,config)
        entry={'target':target,'status':'missing_dependencies' if missing else 'ready','missing':missing}
        if not args.check and not missing:
            try:
                print('Building '+target+'...',flush=True)
                entry['artifacts']=standard_export(target,config) if target in STANDARD else (nsp_export(config) if target=='nsp' else console_export(target,config))
                entry['status']='built'
            except Exception as error:entry.update(status='failed',error=str(error))
        report.append(entry)
        detail='; '.join(missing) if missing else entry.get('error','')
        print(target+': '+entry['status']+(' - '+detail if detail else ''),flush=True)
    path=ROOT/'logs'/('packager_preflight.json' if args.check else 'packager_report.json');path.write_text(json.dumps(report,indent=2)+'\n')
    return 1 if any(e['status'] in ['missing_dependencies','failed'] for e in report) else 0

if __name__=='__main__':raise SystemExit(main())
