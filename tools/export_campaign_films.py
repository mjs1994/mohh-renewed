"""The campaign films of both original games for assets/films: <name>.ogv for the desktops; <name>.bin (a flipbook, see
tools/make_menu_flipbook.py) and <name>.ogg for the consoles, where decoding Theora is too slow. The discs are only read.
When the originals play them, read from their running code: Heroes shows campaign0-2 once, after a campaign is picked on the globe,
and campaign3 after the last mission of the last one. Heroes 2 shows campaign_intro once for a difficulty, mission%i whenever a place
is started (in the order of the story; the sewers, 3, have none) and mission_us_end after the last mission."""
import struct, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'scratch/python_deps')]
import imageio_ffmpeg
FFMPEG = imageio_ffmpeg.get_ffmpeg_exe()  # the installed 8.0 writes Theora that nothing can read back
PSP = Path('D:/Emulation/PSP')
OUT = ROOT / 'assets/films'
RATE = 12  # pictures a second for the consoles


def sound(film):
    """ATRAC3+ of a PMF as an OMA file: it lies in private stream 1, which ffmpeg passes over."""
    d = film.read_bytes()
    assert d[:4] == b'PSMF'
    at, stream = struct.unpack_from('>I', d, 8)[0], bytearray()
    while at + 4 <= len(d):
        code = struct.unpack_from('>I', d, at)[0]
        if code == 0x1BA: at += 14 + (d[at + 13] & 7); continue
        if code == 0x1B9 or code >> 8 != 1: break
        size = struct.unpack_from('>H', d, at + 4)[0]
        if code == 0x1BD: stream += d[at + 9 + d[at + 8] + 4:at + 6 + size]
        at += 6 + size
    frames, at, kind = bytearray(), 0, None
    while at + 8 <= len(stream):
        assert stream[at:at + 2] == b'\x0f\xd0', (film.name, at, len(stream))
        kind = kind or struct.unpack_from('>H', stream, at + 2)[0]
        size = ((struct.unpack_from('>H', stream, at + 2)[0] & 0x3FF) + 1) * 8
        frames += stream[at + 8:at + 8 + size]
        at += 8 + size
    return b'EA3\x01\x00\x60\xff\xff' + bytes(24) + b'\x01' + struct.pack('>I', kind)[1:] + bytes(60) + frames


def run(*args):
    done = subprocess.run([FFMPEG, '-v', 'error', *map(str, args)], capture_output=True, text=True)
    assert done.returncode == 0 and not done.stderr, done.stderr[:800]


def export(job):
    film, name = job
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        (folder / 'sound.oma').write_bytes(sound(film))
        # Decoded from the start: seeking into the PSP's H.264 breaks pictures.
        run('-i', film, '-i', folder / 'sound.oma', '-map', '0:v', '-map', '1:a', '-c:v', 'libtheora', '-q:v', '7', '-pix_fmt', 'yuv420p', '-c:a', 'libvorbis', '-q:a', '3', '-y', OUT / (name + '.ogv'))
        run('-i', OUT / (name + '.ogv'), '-f', 'null', '-')
        run('-i', folder / 'sound.oma', '-c:a', 'libvorbis', '-q:a', '2', '-y', OUT / (name + '.ogg'))
        run('-i', film, '-vf', 'fps=%d' % RATE, '-pix_fmt', 'yuvj420p', '-q:v', '7', folder / '%05d.jpg')
        pictures = [p.read_bytes() for p in sorted(folder.glob('*.jpg'))]
    at, offsets = 12 + 4 * (len(pictures) + 1), []
    for p in pictures: offsets.append(at); at += len(p)
    (OUT / (name + '.bin')).write_bytes(b'FLIP' + struct.pack('<2I', RATE, len(pictures)) + struct.pack('<%dI' % (len(pictures) + 1), *offsets, at) + b''.join(pictures))
    return name, len(pictures) / RATE, [(OUT / (name + e)).stat().st_size // 1024 for e in ('.ogv', '.bin', '.ogg')]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    one, two = (PSP / g / 'PSP_GAME/USRDIR/movies/us' for g in ('MOH_HEROES', 'MOH_HEROES_2'))
    jobs = [(one / f'campaign{i}_us.pmf', f'h1_{i}') for i in range(4)]
    jobs += [(two / 'campaign_intro_us.pmf', 'h2_intro'), (two / 'mission_us_end.pmf', 'h2_end')] + [(two / f'mission{i}_us.pmf', f'h2_{i}') for i in (0, 1, 2, 4, 5, 6)]
    with ThreadPoolExecutor(4) as pool: made = list(pool.map(export, jobs))
    for name, seconds, sizes in made: print(name, '%.1f s' % seconds, 'KB ogv/bin/ogg', *sizes)
    print('total KB', *(sum(m[2][k] for m in made) for k in range(3)))


if __name__ == '__main__': main()
