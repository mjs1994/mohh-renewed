"""Build the portable dedicated-server pack and launchers."""
from pathlib import Path
import hashlib, json, os, re, shutil, struct, subprocess, tarfile, zipfile
from prepare_branding import prepare, brand_windows

ROOT=Path(__file__).resolve().parents[1]

def fill_pack_digests(pack):
    # Godot 3's runtime PCKPacker leaves directory MD5 fields zeroed. Populate
    # them from the packed bytes so the normal strict pack verifier can check it.
    with pack.open('r+b') as stream:
        stream.seek(84);count=struct.unpack('<I',stream.read(4))[0]
        entries=[]
        for _ in range(count):
            length=struct.unpack('<I',stream.read(4))[0]
            stream.seek(length,1)
            offset,size=struct.unpack('<2Q',stream.read(16))
            position=stream.tell();stream.read(16)
            entries.append((offset,size,position))
        for offset,size,position in entries:
            stream.seek(offset);digest=hashlib.md5()
            remaining=size
            while remaining:
                chunk=stream.read(min(1024*1024,remaining))
                if not chunk:raise ValueError('Truncated server pack')
                digest.update(chunk);remaining-=len(chunk)
            stream.seek(position);stream.write(digest.digest())

def build(engine):
    prepare()
    folder=ROOT/'builds/server'
    folder.mkdir(parents=True,exist_ok=True)
    pack=folder/'heroes-server.pck'
    env=dict(os.environ)
    for key,name in [('APPDATA','Roaming'),('LOCALAPPDATA','Local')]:
        path=ROOT/'logs/server_build_user'/name;path.mkdir(parents=True,exist_ok=True);env[key]=str(path)
    # Explicit runtime inventory avoids editor scans of research, scratch, build
    # outputs and third-party Python trees. Godot's PCKPacker writes the format.
    inputs=[ROOT/'project.godot',ROOT/'platform/artwork/application.png',
            ROOT/'platform/artwork/generated/windows.ico',ROOT/'platform/artwork/generated/macos.icns']
    for directory in ['assets','scripts','shaders','scenes','config']:
        inputs.extend(path for path in (ROOT/directory).rglob('*') if path.is_file() and not path.name.endswith(('.md5','.gdignore','.bak'))
                      and 'films' not in path.relative_to(ROOT).parts) # a server plays no campaign films
    # As in an exported game: the imported form of a file, not the file as well, and only what is still in use.
    imported={Path(str(path)[:-7]) for path in inputs if path.name.endswith('.import')}
    inputs=[path for path in inputs if path not in imported]
    for path in [path for path in inputs if path.name.endswith('.import')]:
        inputs.extend(ROOT/name for name in re.findall(r'"res://(\.import/[^"]+)"',path.read_text(encoding='utf-8').split('[deps]')[0]) if (ROOT/name).is_file())
    inputs=list(dict.fromkeys(inputs))
    (ROOT/'logs/server_pack_inputs.json').write_text(json.dumps(sorted(path.relative_to(ROOT).as_posix() for path in inputs)))
    with (ROOT/'logs/export_server.log').open('w') as log:
        result=subprocess.run([engine,'--path',str(ROOT),'--no-window','--audio-driver','Dummy','--video-driver','GLES2','--script','res://tools/package_server_pack.gd'],env=env,stdout=log,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),timeout=240)
    if result.returncode or not pack.exists() or pack.open('rb').read(4)!=b'GDPC':
        raise RuntimeError('Dedicated pack export failed; see logs/export_server.log')
    fill_pack_digests(pack)
    windows=json.loads((ROOT/'tools/engine.local.json').read_text()).get('windows_engine') or engine
    shutil.copy2(windows,folder/'heroes-server.exe')
    brand_windows(folder/'heroes-server.exe')
    shutil.copy2(ROOT/'config/server.json',folder/'server.example.json')
    if not (folder/'server.json').exists():shutil.copy2(ROOT/'config/server.json',folder/'server.json')
    (folder/'start-server.cmd').write_text('@echo off\ncd /d "%~dp0"\n"%~dp0heroes-server.exe" --no-window --audio-driver Dummy --video-driver GLES2 --main-pack "%~dp0heroes-server.pck" -- --dedicated --server-config="%~dp0server.json" %*\n',encoding='utf-8')
    (folder/'start-client.cmd').write_text('@echo off\ncd /d "%~dp0"\n"%~dp0heroes-server.exe" --video-driver GLES2 --main-pack "%~dp0heroes-server.pck" %*\n',encoding='utf-8')
    (folder/'start-server.sh').write_text('''#!/bin/sh
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
runtime="${GODOT_SERVER_BIN:-./godot-server.x86_64}"
if [ ! -x "$runtime" ]; then
  echo "Set GODOT_SERVER_BIN to a Godot 3.5.3 Linux server/headless binary, or place it here as godot-server.x86_64." >&2
  exit 2
fi
if command -v stdbuf >/dev/null 2>&1; then
  exec stdbuf -oL -eL "$runtime" --main-pack "$PWD/heroes-server.pck" -- --dedicated "--server-config=$PWD/server.json" "$@"
fi
exec "$runtime" --main-pack "$PWD/heroes-server.pck" -- --dedicated "--server-config=$PWD/server.json" "$@"
''',encoding='utf-8',newline='\n')
    shutil.copy2(ROOT/'docs/DEDICATED_SERVER.md',folder/'README.md')
    package(folder)

def package(folder):
    files=['heroes-server.pck','heroes-server.exe','server.json','server.example.json','start-server.cmd','start-client.cmd','start-server.sh','README.md','LICENSE-GODOT.txt','runtime-licenses.json']
    linux=(folder/'godot-server.x86_64').is_file()
    if linux: files+=['godot-server.x86_64','linux-runtime.json']
    report=[{'file':name,'bytes':(folder/name).stat().st_size,'sha256':hashlib.file_digest((folder/name).open('rb'),'sha256').hexdigest()} for name in files]
    (folder/'manifest.json').write_text(json.dumps({'engine':json.loads((ROOT/'tools/engine.local.json').read_text())['version'],'files':report,'linux_runtime_bundled':linux},indent=2))
    with zipfile.ZipFile(folder/'heroes-dedicated-server.zip','w',compression=zipfile.ZIP_DEFLATED,compresslevel=3) as archive:
        for name in files+['manifest.json']:
            archive.write(folder/name,name)
            info=archive.getinfo(name)
            info.create_system=3
            info.external_attr=(0o100755 if name in ['start-server.sh','godot-server.x86_64'] else 0o100644)<<16
    if linux:
        linux_files=[name for name in files if name not in ['heroes-server.exe','start-server.cmd','start-client.cmd']]
        (folder/'linux-manifest.json').write_text(json.dumps({'files':[entry for entry in report if entry['file'] in linux_files],'linux_runtime_bundled':True},indent=2))
        def permissions(info):
            info.mode=0o755 if info.name in ['start-server.sh','godot-server.x86_64'] else 0o644
            info.uid=info.gid=0;info.uname=info.gname=''
            return info
        with tarfile.open(folder/'heroes-dedicated-server-linux.tar.gz','w:gz',compresslevel=3) as archive:
            for name in linux_files+['linux-manifest.json']:archive.add(folder/name,arcname=name,filter=permissions)
    (ROOT/'logs/server_build_report.json').write_text(json.dumps(report,indent=2))
    print('Built',folder/'heroes-dedicated-server.zip',flush=True)
