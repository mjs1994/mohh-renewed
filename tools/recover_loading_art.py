"""Recover map loading SHPM tiles in their native right/left column order."""
from pathlib import Path
import hashlib,json,sys,tempfile
from PIL import Image
ROOT=Path(__file__).resolve().parents[1]
RESEARCH=ROOT.parent/'moh-heroes-research'
sys.path.insert(0,str(RESEARCH))
from recover_roster import decode_image

def main():
    out=ROOT/'assets/ui/original/loading'
    out.mkdir(parents=True,exist_ok=True)
    entries=[]
    with tempfile.TemporaryDirectory() as temp:
        for folder in sorted((ROOT/'assets/maps').glob('2_*')):
            source=RESEARCH/'extracted/archives/data/2'/folder.name/'loading.viv/US'
            if not source.exists():continue
            canvas=Image.new('RGBA',(480,272))
            records=[];tiles=[]
            for i in range(4):
                path=source/('loadimg%d.msh'%(i+1));raw=path.read_bytes()
                png=Path(temp)/('tile%d.png'%i);decode_image(raw,png)
                tile=Image.open(png).convert('RGBA');tiles.append(tile)
                canvas.paste(tile,(((1-i%2) if i < 2 else (i%2))*240,(i//2)*136))
                records.append(dict(source=str(path),sha256=hashlib.sha256(raw).hexdigest()))
            target=out/(folder.name+'.png');canvas.save(target)
            # Vita upload path uses power-of-two storage; keep native pixels and crop UVs.
            vita=out/'vita'/(folder.name+'.png');vita.parent.mkdir(exist_ok=True)
            padded=Image.new('RGBA',(512,512));padded.paste(canvas,(0,0));padded.save(vita)
            entries.append(dict(map=folder.name,path='res://'+target.relative_to(ROOT).as_posix(),tiles=records,vita_path='res://'+vita.relative_to(ROOT).as_posix(),vita_storage=[512,512],visible_region=[0,0,480,272],layout='tile2 top-left, tile1 top-right, tile3 bottom-left, tile4 bottom-right; corrected using image edge continuity'))
    (out/'recovery.json').write_text(json.dumps(entries,indent=2)+'\n')
    print('Recovered',len(entries),'original map loading backgrounds')
if __name__=='__main__':main()
