"""Split an original multi-image SHPM dictionary into independent texture records."""
from pathlib import Path
import argparse
import json
import re
import struct
from eagl_models import decode_texture


def recover(source, output):
    b=source.read_bytes()
    magic,size,count=struct.unpack_from('<4s2I',b)
    if magic!=b'SHPM' or size!=len(b) or not 1<count<4096:
        raise ValueError('Invalid SHPM dictionary')
    entries=[struct.unpack_from('<4sI',b,16+i*8) for i in range(count)]
    output.mkdir(parents=True,exist_ok=True)
    records=[]
    for i,(tag,offset) in enumerate(entries):
        end=entries[i+1][1] if i+1<count else len(b)
        if not 16+count*8<=offset<end<=len(b):
            raise ValueError('Invalid image range')
        payload=struct.pack('<4s2I4s4sI8s',b'SHPM',32+end-offset,1,b[12:16],tag,32,b'00000000')+b[offset:end]
        name=f'{i:03d}_'+re.sub('[^A-Za-z0-9_-]','_',tag.decode('ascii'))
        (output/(name+'.csf')).write_bytes(payload)
        record={'tag':tag.decode('ascii'),'source_image_offset':offset,'raw':name+'.csf'}
        try:
            record.update(decode_texture(payload,output/(name+'.png')))
            record['png']=name+'.png'
        except ValueError as e:record['error']=str(e)
        records.append(record)
    (output/'manifest.json').write_text(json.dumps(records,indent=2))
    print('Decoded',sum('png' in r for r in records),'of',len(records),'textures')
    for r in records:
        if 'error' in r:print(r)


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('source',type=Path);p.add_argument('output',type=Path)
    a=p.parse_args();recover(a.source,a.output)
