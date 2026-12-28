"""Bake portable Godot 3 visibility geometry for any/all recovered maps.

Outputs only assets/map_visibility; original maps, collision and Blender workspaces
are read-only inputs. Native occlusion uses actual opaque faces, never guessed boxes.
"""
from pathlib import Path
import argparse, hashlib, json, os, subprocess

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT/'assets/map_visibility'
# Finer culling chunks were tried for Holland (2_285: 2.2 => 214 chunks) on a PC-measured model where vertices cost more than draws.
# Vita profiles say the opposite: render_scene = 1.26 ms + 0.133 ms per draw call + ~0 per vertex (R^2 0.94 over 44k-111k vertices a
# frame, GPU idle at the swap), so extra chunks only add draw calls. Back to the default partition; revisit with a measured Vita run.
SPLIT_MULTIPLIER = {}
CODE_INPUTS = ['scripts/recovered_map.gd', 'scripts/texture_policy.gd', 'scripts/collision_builder.gd',
               'scripts/impact_surface.gd', 'scripts/foliage_material_catalog.gd',
               'tools/bake_map_visibility.gd', 'scenes/holland_bridge.tscn']


def dependencies(map_id):
    folder = ROOT/'assets/maps'/map_id
    paths = [ROOT/p for p in CODE_INPUTS]
    # gpu_smoke only draws the Vita's smoke plumes (scripts/smoke_puffs.gd); no map surface uses it.
    paths += [p for p in (ROOT/'shaders').glob('*.shader') if p.name != 'gpu_smoke.shader']
    paths += [folder/'scenery.glb', folder/'map.json']
    paths += list(folder.glob('recovered*.glb'))
    paths += list(folder.glob('sky*.glb'))
    # Menu screenshots are not textures used by the map geometry.
    paths += [p for p in folder.rglob('*.png') if p != folder/'preview.png']
    return {p.relative_to(ROOT).as_posix():hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(set(paths)) if p.is_file()}


def validate(map_id):
    path = OUTPUT/map_id/'manifest.json'
    data = json.loads(path.read_text())
    if data.get('schema') != 1 or data.get('dependencies') != dependencies(map_id):
        raise ValueError(f'Stale visibility bake for {map_id}; run python tools/bake_map_visibility.py --map {map_id}')
    scene = path.with_name('chunks.scn')
    if data.get('scene_sha256') != hashlib.sha256(scene.read_bytes()).hexdigest():
        raise ValueError(f'Visibility scene hash mismatch: {map_id}')
    return data


def validate_all():
    manifests = sorted(OUTPUT.glob('*/manifest.json')) if OUTPUT.exists() else []
    expected = {p.parent.name for p in (ROOT/'assets/maps').glob('*/scenery.glb')}
    if {p.parent.name for p in manifests} != expected:
        raise ValueError('Missing visibility maps; run python tools/bake_map_visibility.py')
    for path in manifests: validate(path.parent.name)
    return len(manifests)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--map', dest='map_id')
    parser.add_argument('--cell-size', type=float, default=32.0)
    parser.add_argument('--part', action='store_true', help='one of several at work at once (tools/bake_maps.py)')
    parser.add_argument('--force', action='store_true')
    parser.add_argument('--verify', action='store_true')
    args = parser.parse_args()
    if args.verify:
        print(f'Validated {validate_all()} visibility bakes')
        return
    # Imported geometry must match source bytes before recording dependency hashes.
    if not args.part:
        from import_project import main as import_project
        import_project()
    maps = [args.map_id] if args.map_id else [p.parent.name for p in sorted((ROOT/'assets/maps').glob('*/scenery.glb'))]
    engine = json.loads((ROOT/'tools/engine.local.json').read_text())['editor']
    env = os.environ.copy()
    for key, suffix in [('APPDATA','Roaming'),('LOCALAPPDATA','Local')]:
        folder = ROOT/'logs/visibility_bake_user'/(args.map_id if args.part else '')/suffix
        folder.mkdir(parents=True,exist_ok=True)
        env[key] = str(folder)
    env['GODOT_NO_MOUSE_CAPTURE'] = '1'
    for map_id in maps:
        if not map_id or any(c not in '0123456789_h' for c in map_id):
            raise ValueError('Invalid map ID')
        if not args.force:
            try:
                data = validate(map_id)
                if data.get('cell_size') == args.cell_size:
                    print(f'CURRENT {map_id}', flush=True)
                    continue
            except (OSError,ValueError,KeyError):
                pass
        logpath = ROOT/'logs'/f'visibility_bake_{map_id}.log'
        with logpath.open('w') as log:
            result = subprocess.run([engine,'--path',str(ROOT),'--no-window','--audio-driver','Dummy',
                '--video-driver','GLES2','--script','res://tools/bake_map_visibility.gd','--',
                f'--map-id={map_id}',f'--cell-size={args.cell_size}',f'--split-multiplier={SPLIT_MULTIPLIER.get(map_id,1.0)}'],cwd=ROOT,env=env,
                stdout=log,stderr=subprocess.STDOUT,creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0),timeout=120)
        output = logpath.read_text(errors='replace')
        if result.returncode or 'ERROR:' in output or f'VIS_BAKED {map_id} ' not in output:
            raise RuntimeError(f'Visibility bake failed: {map_id}; see {logpath}')
        path = OUTPUT/map_id/'manifest.json'
        data = json.loads(path.read_text())
        data['dependencies'] = dependencies(map_id)
        data['scene_sha256'] = hashlib.sha256(path.with_name('chunks.scn').read_bytes()).hexdigest()
        path.write_text(json.dumps(data,indent=2)+'\n')
        validate(map_id)
        print(f"BAKED {map_id}: chunks={data['chunks']} occluders={len(data['occluders'])}",flush=True)
    if not args.part: print(f'Validated {validate_all()} visibility bakes',flush=True)


if __name__ == '__main__': main()
