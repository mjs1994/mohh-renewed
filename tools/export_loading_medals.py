"""The originals' turning loading marks: 24 ready-drawn 40x40 pictures each, eight to a row (Heroes 1 the medal, Heroes 2 the OSS shield)."""
from pathlib import Path
import sys,tempfile
from PIL import Image
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT.parent/'moh-heroes-research'))
from recover_roster import decode_image

GAMES={'medal_h1':Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR'),
       'medal_h2':Path(r'D:\Emulation\PSP\MOH_HEROES_2\PSP_GAME\USRDIR')}

def main():
    out=ROOT/'assets/ui/original/loading'
    out.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        for name,source in GAMES.items():
            png=Path(temp)/(name+'.png');decode_image((source/'data/loading/crashmtr.msh').read_bytes(),png)
            sheet=Image.open(png).convert('RGBA')
            if sheet.size!=(320,120):raise ValueError('Unexpected loading mark sheet '+str(sheet.size))
            # Power-of-two storage, as for the Vita's loading art.
            padded=Image.new('RGBA',(512,128));padded.paste(sheet,(0,0));padded.save(out/(name+'.png'))
    print('Recovered both loading marks')
if __name__=='__main__':main()
