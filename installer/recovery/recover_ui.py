"""Recover original player-option portraits, weapon icons and bitmap fonts."""
from pathlib import Path
import struct
from recover_roster import decode_image, ROOT, SOURCE, PROJECT


def main():
    out=PROJECT/'assets/ui/original';out.mkdir(parents=True,exist_ok=True)
    for p in (ROOT/'extracted/archives/gui/becro.big').glob('*.msh'):
        if p.stem.startswith(('ufrm','wepn')):decode_image(p.read_bytes(),out/(p.stem+'.png'))
    for name in ['moh_menu_16','moh_18','moh_11','moh_14','moh_menu_10','mainhud','auxgraph']:
        b=(SOURCE/'fonts'/(name+'.mfn')).read_bytes()
        if b[:4]!=b'FntM':raise ValueError('Unsupported original font')
        count=struct.unpack_from('<H',b,10)[0];glyphs=struct.unpack_from('<I',b,20)[0];image=struct.unpack_from('<I',b,28)[0]
        payload=bytearray(b[image:])
        # The title atlas is gold in the game files; Player Options tints it
        # white. Neutralize its palette while retaining original glyph alpha.
        if name=='moh_18':
            palette=struct.unpack_from('<I',payload)[0]>>8
            count_colors=struct.unpack_from('<H',payload,palette+4)[0]
            for i in range(count_colors):
                at=palette+16+i*4;value=max(payload[at:at+3]);payload[at:at+3]=bytes([value]*3)
        header=struct.pack('<4s2I4s4sI8s',b'SHPM',32+len(payload),1,b'G359',b'font',32,b'00000000')
        info=decode_image(header+payload,out/(name+'.png'))
        height=struct.unpack_from('<I',b,36)[0]
        lines=[f'info face="{name}" size={height} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=0,0',f'common lineHeight={height+2} base={height} scaleW={info["width"]} scaleH={info["height"]} pages=1 packed=0',f'page id=0 file="{name}.png"',f'chars count={count}']
        stride=12 if name in ('mainhud','auxgraph') else 16
        for i in range(count):
            o=glyphs+i*stride;code,w,h,x,y=struct.unpack_from('<HBBHH',b,o)
            xo,yo=struct.unpack_from('<2b',b,o+9)
            advance=b[o+8] if stride==12 else struct.unpack_from('<H',b,o+14)[0]
            if x+w>info['width'] or y+h>info['height']:raise ValueError('Glyph exceeds original atlas')
            lines.append(f'char id={code} x={x} y={y} width={w} height={h} xoffset={xo} yoffset={yo} xadvance={advance} page=0 chnl=15')
        (out/(name+'.fnt')).write_text('\n'.join(lines)+'\n')
        print('FONT',name,count,info,flush=True)


if __name__=='__main__':main()
