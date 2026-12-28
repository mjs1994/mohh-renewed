"""Read MOH Heroes STR resource records and their typed reference fields."""
from pathlib import Path
import collections
import struct


class Stream:
    def __init__(self,path):
        self.path=Path(path);self.data=self.path.read_bytes();b=self.data
        count=struct.unpack_from('<I',b,20)[0]
        if count>4096:raise ValueError('Invalid resource-type count')
        expected=dict(struct.unpack_from('<2I',b,24+i*8) for i in range(count))
        pos=24+count*8;self.records=[];self.by_id={};actual=collections.Counter()
        while pos<len(b):
            key,kind,size,checksum,n=struct.unpack_from('<5I',b,pos)
            if size<20 or pos+size>len(b) or n>10000:raise ValueError('Invalid resource header')
            at=pos+20;fields=[]
            for _ in range(n):
                tag,typ,length=struct.unpack_from('<3I',b,at);offset=at+12;at=offset+length
                if at>pos+size:raise ValueError('Resource field exceeds record')
                fields.append({'tag':tag,'type':typ,'offset':offset,'size':length})
            if at!=pos+size:raise ValueError('Unconsumed resource fields')
            record={'key':key,'type':kind,'offset':pos,'size':size,'fields':fields}
            self.records.append(record);self.by_id[(key,kind)]=record;actual[kind]+=1;pos+=size
        if pos!=len(b) or actual!=expected:raise ValueError('Resource inventory does not match stream header')
    def blob(self,record):
        fs=record['fields']
        if len(fs)==1 and fs[0]['type']==9:
            f=fs[0];return self.data[f['offset']:f['offset']+f['size']]
        return None
    def references(self,record):
        result=[]
        for f in record['fields']:
            if f['type']==6 and f['size']==8:
                key,typ=struct.unpack_from('<2I',self.data,f['offset'])
                if (key,typ) in self.by_id:result.append(self.by_id[key,typ])
        return result
    def owners(self,record):
        ident=record['key'],record['type']
        return [r for r in self.records if any((x['key'],x['type'])==ident for x in self.references(r))]
