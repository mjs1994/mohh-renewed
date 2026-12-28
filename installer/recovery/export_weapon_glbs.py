"""Import the recovered static OBJs and create self-contained glTF 2.0 files."""
from pathlib import Path
import json
import bpy

ROOT = Path(__file__).resolve().parent
folder = ROOT / 'ready_to_import/weapons'
manifest = json.loads((folder / 'manifest.json').read_text())
results = []
for item in manifest:
    model_folder = ROOT / item['output']
    obj = model_folder / (item['model'] + '.obj')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.wm.obj_import(filepath=str(obj), forward_axis='Y', up_axis='Z')
    meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    for material in bpy.data.materials:
        if material.use_nodes:
            for node in material.node_tree.nodes:
                if node.type == 'TEX_IMAGE' and node.image:
                    node.interpolation = 'Closest'
    target = model_folder / (item['model'].removesuffix('.mesh') + '.glb')
    bpy.ops.export_scene.gltf(filepath=str(target), export_format='GLB', export_animations=False, export_cameras=False, export_lights=False)
    results.append({'model': item['model'], 'glb': str(target.relative_to(ROOT)), 'source_vertices': sum(len(o.data.vertices) for o in meshes), 'source_triangles': sum(len(o.data.polygons) for o in meshes), 'missing_or_ambiguous_textures': item.get('missing_or_ambiguous_textures', []), 'status': 'static mesh; no skeleton or animation'})
(folder / 'glb_validation.json').write_text(json.dumps(results, indent=2), encoding='utf8')
