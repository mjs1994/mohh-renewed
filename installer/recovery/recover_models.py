"""Recover sample-level assets and export supported named models."""
from pathlib import Path
from collections import Counter
import json
from eagl_models import carve_level, carve_textures, export_model, Elf, decode_texture

ROOT = Path(__file__).resolve().parent
SOURCE = Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR')


def main():
    report = []
    for relative in ('data/1/1_101/level_a.str', 'data/2/2_115/level_a.str'):
        source = SOURCE / relative
        level = source.parent.name
        objects = ROOT / 'extracted/level_objects' / level
        textures = ROOT / 'extracted/level_textures' / level
        model_manifest = carve_level(source, objects)
        texture_manifest = carve_textures(source, textures)
        counts = Counter(t['tag'] for t in texture_manifest)
        # Generic names such as BODY are reused for different assets. Avoid
        # silently assigning the last image to unrelated character models.
        lookup = {t['tag']: textures / t['png'] for t in texture_manifest if 'png' in t and counts[t['tag']] == 1}
        print(level, 'raw models:', len(model_manifest), 'textures:', len(texture_manifest), 'decoded textures:', sum('png' in t for t in texture_manifest), flush=True)
        for item in model_manifest:
            source_model = objects / item['file']
            if not item['model_symbols']:
                continue
            label = item['model_symbols'][0].split(':::')[-1]
            kind = 'weapons' if '_gun_geo' in label.lower() or label.lower().startswith('grenade_') else 'arms' if 'arms' in label.lower() else 'characters'
            target = ROOT / 'converted' / level / kind / source_model.stem
            try:
                result = export_model(source_model, target, lookup)
                result.update({'level': level, 'kind': kind, 'output': str(target.relative_to(ROOT)), 'missing_or_ambiguous_textures': [tag for tag in result['textures'] if tag not in lookup]})
                report.append(result)
                print(label, result['vertices'], 'vertices', result['triangles'], 'triangles; bounds error', f"{result['bbox_max_error']:.8g}", flush=True)
            except (ValueError, IndexError) as error:
                report.append({'level': level, 'model': label, 'error': str(error)})
                print('UNSUPPORTED', label, error, flush=True)
    for archive in sorted((ROOT / 'extracted/archives/data/shared/arms').glob('*.big')):
        label = archive.name
        target = ROOT / 'converted/shared_arms' / label
        lookup = {}
        for texture in archive.glob('*.csf'):
            try:
                target.mkdir(parents=True, exist_ok=True)
                info = decode_texture(texture.read_bytes(), target / (texture.stem + '.png'))
                lookup[info['tag']] = target / (texture.stem + '.png')
            except ValueError as error:
                print('TEXTURE ERROR', texture, error)
        try:
            result = export_model(archive / 'mesh.o', target, lookup)
            result.update({'level': 'shared', 'kind': 'arms', 'output': str(target.relative_to(ROOT))})
            report.append(result)
        except (ValueError, IndexError) as error:
            report.append({'model': label, 'error': str(error)})
    (ROOT / 'converted/manifest.json').write_text(json.dumps(report, indent=2), encoding='utf8')
    print('TOTAL EXPORTED', sum('error' not in item for item in report), 'ERRORS', sum('error' in item for item in report))


if __name__ == '__main__':
    main()
