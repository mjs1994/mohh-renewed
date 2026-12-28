"""Additional native PSP SHPM pixel formats, including PSP-order BC blocks.

Block field layout checked against PPSSPP GPU/Common/TextureDecoder.h.
"""
import struct
from eagl_models import png


def rgb565(v):return [(v>>11&31)*255//31,(v>>5&63)*255//63,(v&31)*255//31]


def decode_dxt(data,target):
    offset=struct.unpack_from('<I',data,20)[0];word=struct.unpack_from('<I',data,offset)[0];kind,size=word&255,word>>8
    width,height=struct.unpack_from('<2H',data,offset+4)
    if kind not in (0x44,0x45,0x46):raise ValueError('Not a supported PSP BC texture')
    block_size=8 if kind==0x44 else 16;nx=(width+3)//4;ny=(height+3)//4
    source=data[offset+16:offset+size]
    if len(source)<nx*ny*block_size:raise ValueError('Truncated BC blocks')
    rgba=bytearray(width*height*4)
    for by in range(ny):
        for bx in range(nx):
            block=source[(by*nx+bx)*block_size:(by*nx+bx+1)*block_size]
            indices,c0,c1=struct.unpack_from('<I2H',block)
            colors=[rgb565(c0)+[255],rgb565(c1)+[255]]
            if c0>c1 or kind!=0x44:
                colors += [[(2*colors[0][i]+colors[1][i])//3 for i in range(3)]+[255],[(colors[0][i]+2*colors[1][i])//3 for i in range(3)]+[255]]
            else:colors += [[(colors[0][i]+colors[1][i])//2 for i in range(3)]+[255],[0,0,0,0]]
            if kind==0x46:
                a0,a1=block[14:16];alpha_bits=int.from_bytes(block[8:14],'little')
                alpha=[a0,a1]
                alpha += [((7-i)*a0+i*a1)//7 for i in range(1,7)] if a0>a1 else [((5-i)*a0+i*a1)//5 for i in range(1,5)]+[0,255]
            for y in range(4):
                for x in range(4):
                    dx,dy=bx*4+x,by*4+y
                    if dx>=width or dy>=height:continue
                    pixel=colors[(indices>>(2*(y*4+x)))&3][:]
                    if kind==0x45:pixel[3]=((int.from_bytes(block[8:16],'little')>>(4*(y*4+x)))&15)*17
                    if kind==0x46:pixel[3]=alpha[(alpha_bits>>(3*(y*4+x)))&7]
                    rgba[(dy*width+dx)*4:(dy*width+dx+1)*4]=bytes(pixel)
    png(target,width,height,rgba)
    return {'width':width,'height':height,'bits':4 if kind==0x44 else 8,'tag':data[16:20].decode('ascii'),'format':f'PSP_BC_{kind:02x}'}
