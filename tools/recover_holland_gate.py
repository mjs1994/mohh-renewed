"""Restore omitted original cemetery iron-gate draws, preserving edited files."""
from pathlib import Path
import hashlib, json, struct
from cpt_static_decoder import decode_group
from recover_cpt import write_glb
ROOT=Path(__file__).resolve().parents[1]
RESEARCH=ROOT.parent/'moh-heroes-research'
def main():
    draws=[]; sources=[]; seen=set()
    for path in sorted((RESEARCH/'extracted/map_2_285').rglob('*.cpt')):
        data=path.read_bytes();count=struct.unpack_from('<I',data,0x64)[0]
        for i in range(count):
            origin=struct.unpack_from('<I',data,0x68+i*8)[0]
            if not origin:continue
            for d in decode_group(path,origin):
                if d['texture']!='0gbd':continue
                key=(str(path),d['target'],tuple(d['bone']),tuple(d['world']))
                if key in seen:continue
                seen.add(key);d['material']='0gbd__alpha_16';draws.append(d)
                sources.append(dict(path=str(path),sha256=hashlib.sha256(data).hexdigest(),target=d['target'],alpha_test=d['alpha_test']))
    if not draws:raise RuntimeError('No original gate draws found')
    target=ROOT/'assets/maps/2_285/recovered_gate.glb'
    write_glb(draws, RESEARCH/'extracted/map_textures/2_285',target)
    positions=[v['position'] for d in draws for v in d['vertices']]
    report=dict(draws=len(draws),triangles=sum(len(d['faces']) for d in draws),sources=sources,
        bounds=[[min(v[i] for v in positions) for i in range(3)],[max(v[i] for v in positions) for i in range(3)]],sha256=hashlib.sha256(target.read_bytes()).hexdigest())
    target.with_suffix('.sources.json').write_text(json.dumps(report,indent=2)+'\n')
    print(report['draws'],report['triangles'],report['bounds'])
if __name__=='__main__':main()
