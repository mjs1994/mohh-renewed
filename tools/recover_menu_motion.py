"""Recover the retail menu logo/control art and transcode its silent backdrop."""
from pathlib import Path
import hashlib, json, struct, subprocess, sys
import imageio_ffmpeg
ROOT = Path(__file__).resolve().parents[1]
RESEARCH = ROOT.parent/'moh-heroes-research'
sys.path.insert(0, str(RESEARCH))
from moh_assets import big_members, refpack
from recover_roster import decode_image

def main():
    output=ROOT/'assets/ui/original/frontend'
    records=[]
    for rel, stem, wanted in [('screens/menu/ScrMainMenu.big','ScrMainMenu','3'),('components/controls/MainMenu.big','MainMenu','10'),('components/controls/MainMenu.big','MainMenu','7')]:
        archive=RESEARCH/'extracted/archives/gui/fe.big'/rel
        raw=archive.read_bytes()
        member, = [(o,s) for n,o,s in big_members(raw) if n.endswith('.msh')]
        blob,_=refpack(raw[member[0]:sum(member)])
        for i in range(struct.unpack_from('<I',blob,8)[0]):
            tag,at=struct.unpack_from('<4sI',blob,16+i*8)
            if tag.decode().strip()!=wanted: continue
            payload=bytearray(blob[at:]) # includes the indexed logo's palette
            if payload[0]==0x47: payload[0]=0x46 # PSP BC3 alpha + colour blocks
            single=struct.pack('<4s2I4s4sI8s',b'SHPM',32+len(payload),1,b'G359',tag,32,b'00000000')+payload
            target=output/('menu_logo.png' if stem=='ScrMainMenu' else 'menu_panel_'+wanted+'.png')
            info=decode_image(single,target)
            records.append(dict(source=str(archive),source_sha256=hashlib.sha256(raw).hexdigest(),tag=wanted,image=info,output=target.name))
    movie=Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR/movies/fe.pmf')
    target=output/'menu_backdrop.ogv'
    # Decode sequentially: seeking into PSP H.264 before a recovery frame
    # produces visibly broken frames. Original audio plays on its own route.
    ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()
    subprocess.run([ffmpeg,'-v','error','-i',str(movie),'-an','-c:v','libtheora','-q:v','8','-pix_fmt','yuv420p','-y',str(target)],check=True)
    # Validate the complete encoded stream, not just the transcode exit code.
    validation=subprocess.run([ffmpeg,'-v','error','-i',str(target),'-f','null','-'],capture_output=True,text=True,check=True)
    if validation.stderr:raise RuntimeError(validation.stderr[:1000])
    records.append(dict(source=str(movie),source_sha256=hashlib.sha256(movie.read_bytes()).hexdigest(),output=target.name,output_sha256=hashlib.sha256(target.read_bytes()).hexdigest()))
    (output/'motion_recovery.json').write_text(json.dumps(records,indent=2)+'\n')
    print('Recovered menu logo, two panel textures and backdrop movie')
if __name__=='__main__': main()
