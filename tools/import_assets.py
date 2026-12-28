"""Copy the curated Heroes 1 assets into the project, retaining provenance."""
from pathlib import Path
import hashlib
import json
import shutil

PROJECT = Path(__file__).resolve().parents[1]
RESEARCH = PROJECT.parent / 'moh-heroes-research'
NAMES = {
    'smg_thompson_gun_geo.mesh': 'Thompson',
    'smg_mp40_gun_geo.mesh': 'MP40',
    'rifle_m1_gun_geo.mesh': 'M1 Garand',
    'rifle_karabiner_gun_geo.mesh': 'Karabiner 98k',
    'rifle_gewehrScoped_gun_geo.mesh': 'Scoped Gewehr',
    'rifle_enfieldScoped_gun_geo.mesh': 'Scoped Enfield',
    'rifle_shotgun_gun_geo.mesh': 'Shotgun',
    'mg_bar_gun_geo.mesh': 'BAR',
    'mg_stg_gun_geo.mesh': 'StG 44',
    'mmg_mg42_gun_geo.mesh': 'MG42',
    'PISTOL_45auto_gun_geo.mesh': 'Colt .45',
    'pistol_p08_gun_geo.mesh': 'Luger P08',
    'misc_M1bazooka_gun_geo.mesh': 'M1 Bazooka',
    'misc_panzerschrek_gun_geo.mesh': 'Panzerschreck',
    'grenade_frag_gun_geo.mesh': 'Frag Grenade',
    'grenade_stick_geo.mesh': 'Stick Grenade',
}


def main():
    source = RESEARCH / 'ready_to_import/weapons'
    records = json.loads((source / 'manifest.json').read_text())
    catalog, provenance = [], []
    target = PROJECT / 'assets/weapons'
    target.mkdir(parents=True, exist_ok=True)
    for record in sorted(records, key=lambda r: list(NAMES).index(r['model'])):
        name = record['model'].removesuffix('.mesh')
        file = RESEARCH / record['output'] / (name + '.glb')
        destination = target / file.name
        shutil.copyfile(file, destination)
        catalog.append({'name': NAMES[record['model']], 'path': 'res://assets/weapons/' + file.name, 'id': name})
        provenance.append({'name': NAMES[record['model']], 'source': str(file), 'sha256': hashlib.sha256(destination.read_bytes()).hexdigest(), 'missing_or_ambiguous_textures': record.get('missing_or_ambiguous_textures', []), 'status': 'static rest-pose mesh; no original animations'})
    (target / 'catalog.json').write_text(json.dumps(catalog, indent=2))
    docs = PROJECT / 'docs'
    docs.mkdir(exist_ok=True)
    (docs / 'asset_provenance.json').write_text(json.dumps(provenance, indent=2))
    arms = PROJECT / 'assets/arms/army_ranger'
    arms.mkdir(parents=True, exist_ok=True)
    for file in (RESEARCH / 'converted/shared_arms/alarmyranger.big').iterdir():
        if file.suffix in ('.obj', '.mtl', '.png'):
            shutil.copyfile(file, arms / file.name)
    print('Copied', len(catalog), 'weapon GLBs and the Army Ranger arm reference.')


if __name__ == '__main__':
    main()
