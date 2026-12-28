"""The menu's moving backdrop for the consoles: five pictures a second from the original clip in one small file.
Decoding the clip itself took the Vita's menu from 60 to about 18 pictures a second."""
import struct, subprocess, tempfile
from pathlib import Path
FRONTEND = Path(__file__).resolve().parents[1] / 'assets/ui/original/frontend'
RATE = 5
with tempfile.TemporaryDirectory() as folder:
    subprocess.run(['ffmpeg', '-v', 'error', '-i', str(FRONTEND / 'menu_backdrop.ogv'), '-vf', 'fps=%d' % RATE, '-pix_fmt', 'yuvj420p', '-q:v', '4', folder + '/%04d.jpg'], check=True)
    pictures = [p.read_bytes() for p in sorted(Path(folder).glob('*.jpg'))]
at = 12 + 4 * (len(pictures) + 1)
offsets = []
for p in pictures: offsets.append(at); at += len(p)
offsets.append(at)
data = b'FLIP' + struct.pack('<2I', RATE, len(pictures)) + struct.pack('<%dI' % len(offsets), *offsets) + b''.join(pictures)
(FRONTEND / 'menu_backdrop.bin').write_bytes(data)
print(len(pictures), 'pictures', len(data), 'bytes, largest', max(map(len, pictures)))
