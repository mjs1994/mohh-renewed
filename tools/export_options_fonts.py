"""Recover the remaining retail text fonts without modifying source archives."""
from pathlib import Path
import hashlib, json, struct, sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'scratch/python_deps'))
sys.path.insert(0,str(ROOT.parent/'moh-heroes-research'))
from recover_roster import decode_image

def main():
    output = ROOT/'assets/ui/original/options'
    output.mkdir(exist_ok=True)
    records = []
    for name in ['moh_10']:
        source = Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/fonts')/(name+'.mfn')
        data = source.read_bytes()
        if data[:4] != b'FntM': raise ValueError('Unexpected font format')
        count = struct.unpack_from('<H',data,10)[0]
        glyphs = struct.unpack_from('<I',data,20)[0]
        image = struct.unpack_from('<I',data,28)[0]
        payload = data[image:]
        header = struct.pack('<4sII4s4sI8s',b'SHPM',32+len(payload),1,b'G359',b'font',32,b'00000000')
        info = decode_image(header+payload,output/(name+'.png'))
        height = struct.unpack_from('<I',data,36)[0]
        lines = [f'info face="{name}" size={height} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=0,0',f'common lineHeight={height+2} base={height} scaleW={info["width"]} scaleH={info["height"]} pages=1 packed=0',f'page id=0 file="{name}.png"',f'chars count={count}']
        for i in range(count):
            at = glyphs+i*16
            code,w,h,x,y = struct.unpack_from('<HBBHH',data,at)
            xo,yo = struct.unpack_from('<2b',data,at+9)
            advance = struct.unpack_from('<H',data,at+14)[0]
            if x+w > info['width'] or y+h > info['height']: raise ValueError('Glyph outside atlas')
            lines.append(f'char id={code} x={x} y={y} width={w} height={h} xoffset={xo} yoffset={yo} xadvance={advance} page=0 chnl=15')
        (output/(name+'.fnt')).write_text('\n'.join(lines)+'\n')
        records.append(dict(source=str(source),source_sha256=hashlib.sha256(data).hexdigest(),glyphs=count,height=height,image=info))
    (output/'catalog.json').write_text(json.dumps(records,indent=2)+'\n')

if __name__ == '__main__': main()
