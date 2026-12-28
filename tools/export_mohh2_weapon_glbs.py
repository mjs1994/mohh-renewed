"""Export MOHH2 weapon models from static OBJ/MTL into self-contained GLB files."""
from pathlib import Path
import json
import bpy

ROOT = Path(__file__).resolve().parents[1]
WEAPONS_SRC = ROOT / 'assets' / 'mohh2' / 'models' / 'weapons'
WEAPONS_DST = ROOT / 'assets' / 'weapons'

# List of all weapons in MOHH2 weapons source directory
targets = sorted([d for d in WEAPONS_SRC.iterdir() if d.is_dir()])
results = []

for folder in targets:
    objs = list(folder.glob('*.obj'))
    if not objs:
        continue
    obj_path = objs[0]
    weapon_name = folder.name
    
    # Reset Blender scene
    bpy.ops.wm.read_factory_settings(use_empty=True)
    
    # Import OBJ with Y forward, Z up
    bpy.ops.wm.obj_import(filepath=str(obj_path), forward_axis='Y', up_axis='Z')
    
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    for material in bpy.data.materials:
        if material.use_nodes:
            for node in material.node_tree.nodes:
                if node.type == 'TEX_IMAGE' and node.image:
                    node.interpolation = 'Closest'
                    
    # Always save inside the mohh2 models folder as a companion glb
    local_glb = folder / f"{weapon_name}.glb"
    
    bpy.ops.export_scene.gltf(
        filepath=str(local_glb),
        export_format='GLB',
        export_animations=False,
        export_cameras=False,
        export_lights=False
    )
    
    # Only export to assets/weapons if it doesn't already exist from MOHH1
    # to preserve H1 weapon rigs and animations!
    target_glb = WEAPONS_DST / f"{weapon_name}.glb"
    if not target_glb.exists():
        bpy.ops.export_scene.gltf(
            filepath=str(target_glb),
            export_format='GLB',
            export_animations=False,
            export_cameras=False,
            export_lights=False
        )
        print(f"Exported new weapon to assets/weapons: {weapon_name}.glb ({target_glb.stat().st_size} bytes)")
    else:
        print(f"Preserved existing H1 weapon in assets/weapons: {weapon_name}.glb")
    
    results.append({
        'weapon': weapon_name,
        'glb': str(target_glb.relative_to(ROOT)).replace('\\', '/'),
        'vertices': sum(len(o.data.vertices) for o in meshes),
        'triangles': sum(len(o.data.polygons) for o in meshes),
    })
    print(f"Exported {weapon_name}: {target_glb.stat().st_size} bytes")

report_path = ROOT / 'assets' / 'mohh2' / 'weapon_glb_export.json'
report_path.write_text(json.dumps(results, indent=2), encoding='utf8')
print(f"Exported {len(results)} GLBs successfully.")
