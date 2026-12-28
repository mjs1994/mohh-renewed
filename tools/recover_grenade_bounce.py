"""Resolve grenade bounce aliases to bank patches, never VAG scan ordinals."""
from pathlib import Path
import json, struct
from recover_reference_audio import SOURCE, OUT, recover
from export_h1_audio_review import read_aliases, parse_uber

def main():
    bank=SOURCE/'data/1/1_101/sound/scr.abk'
    uber=SOURCE/'data/1/1_101/sound/audio.ubr'
    data=uber.read_bytes()
    _,_,_,descriptors=parse_uber(uber)
    catalog_path=OUT/'catalog.json'
    catalog=json.loads(catalog_path.read_text())
    recovered={}
    for alias in read_aliases(SOURCE/'data/globalalias.txt'):
        if not alias['alias'].startswith('Wpn_Grenade_Bounce_'): continue
        entries=[]
        for descriptor in descriptors.get(alias['hash'],[]):
            index=descriptor['sample_index']
            if index not in recovered: recovered[index]=recover(bank,index,f'1_101_{index:04d}')
            if any(item['patch']==index for item in entries): continue
            entries.append(dict(recovered[index],descriptor_offset=descriptor['descriptor_offset']))
        if entries:
            entries[0]['event_descriptors']=[]
            for record in descriptors.get(alias['hash'],[]):
                at=record['descriptor_offset'];low,high=struct.unpack_from('<HH',data,at+6)
                entries[0]['event_descriptors'].append(dict(group=data[at+38],pitch_min=low/4096.0,pitch_max=high/4096.0,gain=(data[at+41]+data[at+42])/200.0,descriptor_offset=at))
            catalog['cues'][alias['alias']]=entries
    catalog_path.write_text(json.dumps(catalog,indent=2)+'\n')
    print(json.dumps(recovered,indent=2))
if __name__=='__main__': main()
