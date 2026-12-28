"""Import changed GLBs with a private editor process; verify source MD5s."""
from pathlib import Path
import hashlib
import json
import subprocess
import time

PROJECT=Path(__file__).resolve().parents[1]


def imported(cache, digest, suffix):
    try:
        return cache.exists() and digest in cache.read_text() and cache.with_suffix(suffix).exists()
    except (PermissionError, FileNotFoundError):
        # Windows briefly locks the stamp while the editor replaces it.
        return False


def main():
    engine=json.loads((PROJECT/'tools/engine.local.json').read_text())['editor']
    expected={}
    suffixes={'.glb':'.scn','.png':'.stex','.wav':'.sample','.ogg':'.oggstr'}
    sources=[p for p in (PROJECT/'assets').rglob('*') if p.suffix in suffixes]
    sources += sorted((PROJECT/'platform/artwork').glob('*.png'))
    for source in sources:
        resource='res://'+source.relative_to(PROJECT).as_posix()
        name=source.name+'-'+hashlib.md5(resource.encode()).hexdigest()+'.md5'
        cache=PROJECT/'.import'/name
        force=False
        config=source.with_suffix(source.suffix+'.import')
        if config.exists() and source.suffix=='.png':
            text=config.read_text()
            if resource.endswith('/sky_panorama.png'):
                text=text.replace('flags/filter=false','flags/filter=true')
            else:
                text=text.replace('flags/filter=true','flags/filter=false')
            text=text.replace('flags/anisotropic=true','flags/anisotropic=false')
            if text!=config.read_text():
                config.write_text(text);force=True
        if config.exists() and ('assets/maps/' in resource or 'assets/animated/' in resource or 'assets/characters/' in resource):
            text=config.read_text().replace('materials/storage=1','materials/storage=0').replace('materials/keep_on_reimport=true','materials/keep_on_reimport=false')
            if 'assets/animated/' in resource or 'assets/characters/' in resource:
                text=text.replace('animation/fps=15','animation/fps=30').replace('animation/optimizer/enabled=true','animation/optimizer/enabled=false')
            if text!=config.read_text():
                config.write_text(text)
                force=True
            scene=cache.with_suffix('.scn')
            if scene.exists() and config.stat().st_mtime > scene.stat().st_mtime+1:
                force=True
        if force and cache.exists():
            # Remove only this generated import stamp so Godot reloads changed
            # import settings even when the source GLB bytes are unchanged.
            cache.unlink()
        expected[cache]=(hashlib.md5(source.read_bytes()).hexdigest(),suffixes[source.suffix])
    with (PROJECT/'logs/import.log').open('w') as log:
        process=subprocess.Popen([engine,'--path',str(PROJECT),'--editor','--no-window','--audio-driver','Dummy','--video-driver','GLES2'],stdout=log,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
        try:
            # A first import takes many minutes on a slow computer: give up only when nothing new has come for five.
            deadline,fewest=time.monotonic()+300,len(expected)+1
            while time.monotonic()<deadline:
                pending=[p.name for p,(digest,suffix) in expected.items() if not imported(p,digest,suffix)]
                if len(pending)<fewest:deadline,fewest=time.monotonic()+300,len(pending)
                if pending:print('Importing:',len(expected)-len(pending),'of',len(expected),end='\r',flush=True)
                if not pending:
                    print('Verified imported source hashes for',len(expected),'models/textures/audio')
                    return
                if 'Error importing' in (PROJECT/'logs/import.log').read_text(errors='replace'):
                    raise RuntimeError('An asset import failed; see logs/import.log')
                if process.poll() is not None:raise RuntimeError('Editor exited before imports completed')
                time.sleep(2)
            raise RuntimeError('Import stopped making progress: '+', '.join(pending[:20]))
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    # Only this private import child is stopped; never touch
                    # an editor the user opened independently.
                    process.kill()
                    process.wait(timeout=15)


if __name__=='__main__':main()
