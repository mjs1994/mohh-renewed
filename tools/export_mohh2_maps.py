"""Extract MOHH2 async map resources and recover bounded CDB collision meshes."""
from pathlib import Path
from concurrent.futures import ProcessPoolExecutor
import argparse
import hashlib
import json
import sys

LIB = Path(__file__).resolve().parent / 'mohh2'
sys.path.insert(0, str(LIB))
import burger_rez
import recover_map


def export_level(job):
    archive, source, output = job
    level = archive.parent.name
    level_out = output / level
    resources = level_out / 'resources'
    try:
        manifest = burger_rez.extract(archive, resources)
        cdbs = sorted(resources.rglob('*.cdb'))
        if not cdbs:
            raise ValueError('No CDB collision database in async archive')
        recovered = []
        for cdb in cdbs:
            map_out = level_out / cdb.stem
            recover_map.recover(cdb, map_out)
            info_path = map_out / 'map.json'
            info = json.loads(info_path.read_text(encoding='utf8'))
            info['visual_status'] = 'CDB collision exported; original CPT render scenery is not decoded. Collision material colors are diagnostic only.'
            info['source_archive'] = str(archive.relative_to(source)).replace('\\', '/')
            info['source_archive_sha256'] = hashlib.sha256(archive.read_bytes()).hexdigest()
            info_path.write_text(json.dumps(info, indent=2), encoding='utf8')
            recovered.append({'cdb': str(cdb.relative_to(resources)).replace('\\', '/'),
                              'collision': str((map_out / 'collision.bin').relative_to(level_out)).replace('\\', '/'),
                              'vertices': info['vertices'], 'triangles': info['triangles'],
                              'sha256': info['source_sha256']})
        cpts = [r for r in manifest if r['file'].lower().endswith('.cpt')]
        summary = {'level': level, 'source_archive': str(archive.relative_to(source)).replace('\\', '/'),
                   'source_archive_sha256': hashlib.sha256(archive.read_bytes()).hexdigest(),
                   'resource_count': len(manifest), 'cpt_count': len(cpts),
                   'cpt_resources': [{'file': r['file'], 'bytes': r['bytes'], 'sha256': r['sha256']} for r in cpts],
                   'recovered_cdbs': recovered,
                   'visual_status': 'Collision recovered. H2 CPT render scenery, placement, and materials remain undecoded.'}
        (level_out / 'map_catalog.json').write_text(json.dumps(summary, indent=2), encoding='utf8')
        print(f"{level}: {len(manifest)} resources, {len(recovered)} CDB collision map(s), {len(cpts)} CPTs")
        return summary, None
    except Exception as exc:
        print(f'{level}: ERROR {type(exc).__name__}: {exc}')
        return None, {'level': level, 'archive': str(archive), 'error': f'{type(exc).__name__}: {exc}'}


def export(source, output, jobs=6):
    source, output = source.resolve(), output.resolve()
    if not source.is_dir():
        raise ValueError(f'Source directory not found: {source}')
    if output == source or source in output.parents or output in source.parents:
        raise ValueError('Source and output must be separate directory trees')
    output.mkdir(parents=True, exist_ok=True)
    archives = sorted((source / 'data').rglob('asyncstr.rez'))
    with ProcessPoolExecutor(jobs) as pool:
        results = list(pool.map(export_level, [(archive, source, output) for archive in archives]))
    records = [record for record, error in results if record]
    errors = [error for record, error in results if error]
    (output / 'catalog.json').write_text(json.dumps(records, indent=2), encoding='utf8')
    (output / 'errors.json').write_text(json.dumps(errors, indent=2), encoding='utf8')
    return records, errors


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--source', type=Path, default=Path(r'D:\Emulation\PSP\MOH_HEROES_2\PSP_GAME\USRDIR'))
    p.add_argument('--output', type=Path, default=Path(__file__).resolve().parents[1] / 'assets' / 'mohh2' / 'maps')
    p.add_argument('--jobs', type=int, default=6)
    args = p.parse_args()
    records, errors = export(args.source, args.output, args.jobs)
    print(f'Exported {sum(len(r["recovered_cdbs"]) for r in records)} collision map(s) from {len(records)} level archives; {len(errors)} archive errors.')


if __name__ == '__main__':
    main()
