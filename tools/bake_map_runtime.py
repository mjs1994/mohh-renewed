"""Precompute static collision filtering and navigation without changing source assets."""
from pathlib import Path
import argparse, hashlib, json, os, subprocess
from bake_map_visibility import dependencies as visual_dependencies
ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT/'assets/map_runtime'

def dependencies(map_id):
    result = visual_dependencies(map_id)
    paths = [ROOT/'scripts'/name for name in ['editable_collision.gd','bot_manager.gd','map_floor.gd','gameplay_edits.gd','map_runtime_cache.gd','collision_builder.gd','impact_surface.gd','recovered_map.gd']]
    paths += [ROOT/'tools'/name for name in ['bake_map_runtime.gd','runtime_bake_world.gd']]
    paths += list((ROOT/'assets/maps'/map_id).glob('*.json'))
    paths += list((ROOT/'assets/maps'/map_id).glob('collision*'))
    # Shared collision and gameplay edit sources, as used by recovered_map.
    if map_id in ['2_285','2_286']:
        paths += list((ROOT/'assets/maps/2_285').glob('collision_editable.*'))
    shared = {'2_286':'2_285','2_184':'2_183','2_383':'2_381'}.get(map_id,map_id)
    paths += [ROOT/'assets/maps'/shared/'gameplay_edits.json']
    for path in sorted(set(paths)):
        if path.is_file(): result[path.relative_to(ROOT).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    return result

def validate(map_id):
    base = OUTPUT/map_id
    manifest = json.loads((base/'manifest.json').read_text())
    if manifest.get('schema') != 1 or manifest.get('dependencies') != dependencies(map_id):
        raise ValueError(f'Stale runtime bake {map_id}; run python tools/bake_map_runtime.py')
    if manifest.get('sha256') != hashlib.sha256((base/'runtime.bin').read_bytes()).hexdigest():
        raise ValueError(f'Runtime bake hash mismatch: {map_id}')
    return manifest

def validate_all():
    expected = {p.parent.name for p in (ROOT/'assets/maps').glob('*/scenery.glb')}
    if {p.parent.name for p in OUTPUT.glob('*/manifest.json')} != expected:
        raise ValueError('Missing runtime map bakes; run python tools/bake_map_runtime.py')
    for map_id in sorted(expected): validate(map_id)
    return len(expected)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--map', dest='map_id')
    parser.add_argument('--verify', action='store_true')
    parser.add_argument('--part', action='store_true', help='one of several at work at once (tools/bake_maps.py)')
    parser.add_argument('--force', action='store_true')
    args = parser.parse_args()
    if args.verify:
        print('Validated runtime bakes:',validate_all())
        return
    # Imported geometry must match source bytes before recording dependency hashes.
    if not args.part:
        from import_project import main as import_project
        import_project()
    maps = [args.map_id] if args.map_id else [p.parent.name for p in sorted((ROOT/'assets/maps').glob('*/scenery.glb'))]
    engine = json.loads((ROOT/'tools/engine.local.json').read_text())['editor']
    env = os.environ.copy()
    for key, suffix in [('APPDATA','Roaming'),('LOCALAPPDATA','Local')]:
        path = ROOT/'logs/runtime_bake_user'/(args.map_id if args.part else '')/suffix
        path.mkdir(parents=True,exist_ok=True)
        env[key] = str(path)
    env['GODOT_NO_MOUSE_CAPTURE'] = '1'
    for map_id in maps:
        if not map_id or any(c not in '0123456789_h' for c in map_id): raise ValueError('Invalid map ID')
        if not args.force:
            try:
                validate(map_id)
                print('CURRENT',map_id,flush=True)
                continue
            except (OSError,ValueError,KeyError): pass
        logpath = ROOT/'logs'/f'runtime_bake_{map_id}.log'
        with logpath.open('w') as log:
            run = subprocess.run([engine,'--path',str(ROOT),'--no-window','--audio-driver','Dummy','--video-driver','GLES2','--script','res://tools/bake_map_runtime.gd','--',f'--map-id={map_id}'],cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),timeout=180)
        output = logpath.read_text(errors='replace')
        if run.returncode or 'ERROR:' in output or f'RUNTIME_BAKED {map_id} ' not in output:
            raise RuntimeError(f'Bake failed: {map_id}; see {logpath}')
        base = OUTPUT/map_id
        manifest = {'schema':1,'map_id':map_id,'dependencies':dependencies(map_id),'sha256':hashlib.sha256((base/'runtime.bin').read_bytes()).hexdigest()}
        (base/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
        print(next(line for line in output.splitlines() if line.startswith('RUNTIME_BAKED')),flush=True)
    if not args.part: print('Validated runtime bakes:',1 if args.map_id else validate_all())
if __name__ == '__main__': main()
