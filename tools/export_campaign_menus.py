"""The campaign, difficulty, briefing, results and record screens of both original games, put together from their own pieces.

Reads the discs (never writes there) and makes assets/ui/menu/h1 and h2, the fonts, the briefing letters and the Heroes 2 loading
pictures and menu backdrop. Places are those of the games' layout files (Apt: read_layout, and `python tools/export_campaign_menus.py
--layout <game folder> <archive member>` prints one), in the originals' 480 x 272."""
import json, struct, subprocess, sys, tempfile
from pathlib import Path
from PIL import Image, ImageChops
ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'scratch/python_deps'), str(ROOT.parent / 'moh-heroes-research')]
from moh_assets import big_members, refpack
from recover_roster import decode_image
PSP = Path('D:/Emulation/PSP')
GAMES = {'h1': PSP / 'MOH_HEROES/PSP_GAME/USRDIR', 'h2': PSP / 'MOH_HEROES_2/PSP_GAME/USRDIR'}
OUT = ROOT / 'assets/ui/menu'
FRONT = ROOT / 'assets/ui/original/frontend' # its .bin files are in the export presets
TRIAL = Path(tempfile.gettempdir()) / 'moh_menu_piece.png'
SIGNATURE = 0x09876543


def unpacked(b): return refpack(b)[0] if b[:2] == b'\x10\xfb' else b


def archive(path):
    d = path.read_bytes()
    return {n.replace('\\', '/').lower(): d[a:a + s] for n, a, s in big_members(d)}


def blocks(p, w, h, kind):
    """0x44/0x45: colours only (one may be clear), 0x46: with 4 bits of alpha a pixel, 0x47: with interpolated alpha."""
    size = 8 if kind < 0x46 else 16
    nx, out = (w + 3) // 4, bytearray(w * h * 4)
    wide = lambda c: ((c >> 11) * 255 // 31, (c >> 5 & 63) * 255 // 63, (c & 31) * 255 // 31)
    for n in range(nx * ((h + 3) // 4)):
        bits, c0, c1 = struct.unpack_from('<I2H', p, n * size)
        a, b = wide(c0), wide(c1)
        if c0 > c1 or kind >= 0x46: colours = [a, b, tuple((2 * i + j) // 3 for i, j in zip(a, b)), tuple((i + 2 * j) // 3 for i, j in zip(a, b))]
        else: colours = [a, b, tuple((i + j) // 2 for i, j in zip(a, b)), None]
        alpha = int.from_bytes(p[n * size + 8:n * size + (16 if kind == 0x46 else 14)], 'little')
        if kind == 0x47:
            e0, e1 = p[n * size + 14:n * size + 16]
            steps = [e0, e1] + ([((7 - i) * e0 + i * e1) // 7 for i in range(1, 7)] if e0 > e1 else [((5 - i) * e0 + i * e1) // 5 for i in range(1, 5)] + [0, 255])
        for k in range(16):
            x, y = n % nx * 4 + k % 4, n // nx * 4 + k // 4
            if x >= w or y >= h: continue
            c = colours[bits >> 2 * k & 3]
            v = 255 if kind < 0x46 else ((alpha >> 4 * k & 15) * 17 if kind == 0x46 else steps[alpha >> 3 * k & 7])
            at = (y * w + x) * 4
            out[at:at + 4] = bytes((*c, v)) if c else bytes(4)
    return Image.frombytes('RGBA', (w, h), bytes(out))


def picture(blob, i=0):
    n = struct.unpack_from('<I', blob, 8)[0]
    tag, at = struct.unpack_from('<4sI', blob, 16 + i * 8)
    end = struct.unpack_from('<I', blob, 16 + (i + 1) * 8 + 4)[0] if i + 1 < n else len(blob)
    size = struct.unpack_from('<I', blob, at)[0] >> 8
    p = blob[at:end]
    w, h = struct.unpack_from('<2H', p, 4)
    if 0x44 <= p[0] <= 0x47:
        pw, ph = w, h
        if p[0] == 0x45: # stored in whole pairs of blocks
            for wide, high in ((4, 4), (8, 4), (8, 8)):
                pw, ph = (w + wide - 1) // wide * wide, (h + high - 1) // high * high
                if pw * ph // 2 == size - 16: break
        return blocks(p[16:], pw, ph, p[0]).crop((0, 0, w, h))
    decode_image(struct.pack('<4sII4s4sI8s', b'SHPM', 32 + len(p), 1, b'G359', tag, 32, b'0' * 8) + p, TRIAL)
    return Image.open(TRIAL).convert('RGBA').crop((0, 0, w, h))


class Screen:
    """The pictures of one screen by number."""
    def __init__(self, big, member):
        self.files = {n.split('.')[-1]: unpacked(b) for n, b in ((n, b) for n, b in _members(unpacked(big[member.lower() + '.big'])))}
    def __getitem__(self, i): return picture(self.files['msh'], i)


def _members(b): return [(n, b[a:a + s]) for n, a, s in big_members(b)]


def read_layout(d):
    """Characters of an Apt file: {number: {kind, box, text, frames: [[{depth, char, place, name}]]}}, and the number of the root."""
    U = lambda o: struct.unpack_from('<I', d, o)[0]
    T = lambda o: d[o:d.index(b'\0', o)].decode('latin1') if 0 < o < len(d) else ''
    root = next(o for o in range(12, len(d) - 8, 4) if U(o) == 9 and U(o + 4) == SIGNATURE)
    found, first = {}, None
    for i in range(U(root + 20)):
        o = U(U(root + 24) + 4 * i)
        if not o: continue
        kind = U(o)
        e = {'kind': {1: 'shape', 2: 'text', 3: 'font', 5: 'sprite', 7: 'image', 9: 'movie'}.get(kind, str(kind))}
        if kind in (1, 2): e['box'] = struct.unpack_from('<4f', d, o + 8)
        if kind == 2: e.update(font=U(o + 24), align=U(o + 28), colour='%08x' % U(o + 32), size=struct.unpack_from('<f', d, o + 36)[0], text=T(U(o + 52)))
        if kind == 3: e['name'] = T(U(o + 8))
        if kind in (5, 9):
            e['frames'] = []
            for f in range(U(o + 8)):
                count, items = struct.unpack_from('<2I', d, U(o + 12) + 8 * f)
                e['frames'].append([{'depth': U(q + 8), 'char': struct.unpack_from('<i', d, q + 12)[0], 'place': struct.unpack_from('<6f', d, q + 16), 'tint': '%08x' % U(q + 40), 'name': T(U(q + 52))}
                    for q in (U(items + 4 * j) for j in range(count)) if U(q) == 3])
        if o == root: first = i
        found[i] = e
    return found, first


def tinted(im, tint):
    a, r, g, b = (tint >> 24 & 255, tint >> 16 & 255, tint >> 8 & 255, tint & 255)
    return ImageChops.multiply(im, Image.new('RGBA', im.size, (r, g, b, a)))


def compose(pieces, size=(480, 272)):
    """[(picture, x, y[, scale x, scale y, tint])], first at the back. A negative scale mirrors to the left of / above x, y."""
    out = Image.new('RGBA', size)
    for im, x, y, *more in pieces:
        sx, sy, tint = (list(more) + [1, 1, 0xffffffff][len(more):])
        if tint != 0xffffffff: im = tinted(im, tint)
        if sx < 0: im = im.transpose(Image.FLIP_LEFT_RIGHT)
        if sy < 0: im = im.transpose(Image.FLIP_TOP_BOTTOM)
        w, h = max(1, round(im.width * abs(sx))), max(1, round(im.height * abs(sy)))
        if (w, h) != im.size: im = im.resize((w, h), Image.BILINEAR)
        layer = Image.new('RGBA', size)
        layer.paste(im, (round(x - (w if sx < 0 else 0)), round(y - (h if sy < 0 else 0))))
        out = Image.alpha_composite(out, layer)
    return out


def font(source, name, folder):
    d = source.read_bytes()
    assert d[:4] == b'FntM'
    count, glyphs, image, height = struct.unpack_from('<H', d, 10)[0], *struct.unpack_from('<I', d, 20), *struct.unpack_from('<I', d, 28), *struct.unpack_from('<I', d, 36)
    pixels = d[image:]
    size = decode_image(struct.pack('<4sII4s4sI8s', b'SHPM', 32 + len(pixels), 1, b'G359', b'font', 32, b'0' * 8) + pixels, folder / (name + '.png'))
    chars = []
    symbols = not struct.unpack_from('<I', d, 12)[0]  # the button symbols have shorter records
    for i in range(count):
        at = glyphs + i * (12 if symbols else 16)
        code, w, h, x, y = struct.unpack_from('<HBBHH', d, at)
        xo, yo = (0, 0) if symbols else struct.unpack_from('<2b', d, at + 9)
        chars.append('char id=%d x=%d y=%d width=%d height=%d xoffset=%d yoffset=%d xadvance=%d page=0 chnl=15' % (code, x, y, w, h, xo, yo, struct.unpack_from('<H', d, at + (8 if symbols else 14))[0]))
    (folder / (name + '.fnt')).write_text('\n'.join([f'info face="{name}" size={height} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=0,0',
        f'common lineHeight={height + 2} base={height} scaleW={size["width"]} scaleH={size["height"]} pages=1 packed=0', f'page id=0 file="{name}.png"', f'chars count={count}'] + chars) + '\n')


def heroes1(save):
    big, small = archive(GAMES['h1'] / 'gui/fe.big'), archive(GAMES['h1'] / 'gui/fecro.big')
    globe, select, ends = Screen(big, 'screens/campaign/ScrCampaignSelect'), Screen(big, 'screens/campaign/ScrMissionSelect'), Screen(big, 'screens/campaign/ScrCampaignEnd')
    results, page, art = Screen(big, 'screens/campaign/ScrMissionResults'), Screen(big, 'screens/campaign/OvResultsAwards'), Screen(big, 'components/artwork/StdArt')
    window, light = Screen(big, 'components/controls/Overlay'), Screen(big, 'components/controls/Highlight')
    sky = globe[0].resize((480, 127), Image.BILINEAR)
    # Sky, sunrise, countries, darkness round the edges (one half mirrored). The night that lifts at the start is left out.
    save('globe', compose([(sky, 0, 0), (globe[10], 0, 0), (globe[19], 0, 0),
        (globe[4], 240, 0), (globe[3], 421, 76), (globe[2], 240, 185), (globe[4], 240, 0, -1, 1), (globe[3], 59, 76, -1, 1), (globe[2], 240, 185, -1, 1), (globe[7], 48, 41), (globe[7], 48, 41, 1, 1, 0x80ffffff)]))
    for name, i in (('emblem', 12), ('netherlands', 13), ('netherlands_on', 14), ('netherlands_glow', 15), ('italy', 16), ('italy_on', 17), ('italy_glow', 18), ('belgium', 20), ('belgium_on', 21), ('belgium_glow', 22), ('bird', 1)): save(name, globe[i])
    for name, left, right in (('italy', 25, 22), ('netherlands', 2, 1), ('belgium', 4, 3)): save('map_' + name, compose([(select[left], 0, 0), (select[right], 260, 0)], (520, 312)).convert('RGB'))
    for name, i in (('pole', 0), ('arrow_down', 5), ('arrow_up', 9), ('arrow_side', 7), ('center', 14), ('panel', 20), ('panel_done', 24), ('lock', 21), ('footer', 17), ('line', 18)): save(name, select[i])
    for kind in ('allies', 'nazi1'):
        flag = Screen(big, 'components/artwork/flaganimation/' + kind)
        frames = [im for i in range(struct.unpack_from('<I', flag.files['msh'], 8)[0]) for im in [flag[i]]]
        frames = frames[::5]
        sheet = Image.new('RGBA', (max(f.width for f in frames) * len(frames), max(f.height for f in frames)))
        for k, f in enumerate(frames): sheet.paste(f, (k * sheet.width // len(frames), 0))
        save('flag_' + kind, sheet)
        print(kind, len(frames), frames[0].size)
    save('results_won', results[0]); save('results_lost', results[1]); save('star', results[3])
    for k in range(3): save('end%d' % k, compose([(ends[0], 0, 0), (ends[3 + k], 45, 50), (ends[6 + k], 380, 26), (ends[10 + k], 221, 15)]).convert('RGB'))
    save('stamp', ends[9])
    # The paper of a new award: 355 x 205
    save('page', compose([(page[1], 0, 0), (page[2], 0, 185), (page[3], 330, 20), (page[4], 0, 20), (page[5].resize((310, 165)), 20, 20)], (355, 205)))
    # The dark window: a 9-slice of 12 and 32
    save('window', compose([(window[1], 0, 0), (window[4], 0, 32), (window[2], 0, 146), (window[5].resize((32, 32)), 12, 0), (window[3].resize((32, 114)), 12, 32), (window[6].resize((32, 32)), 12, 146),
        (window[1], 56, 0, -1, 1), (window[4], 56, 32, -1, 1), (window[2], 56, 146, -1, 1)], (56, 178)))
    save('bracket', light[0]); save('thin_line', art[25])
    for n, b in small.items():
        stem = n[:-4]
        if stem.startswith('lvmp') or stem in ('lgmd1', 'lgmd2', 'lgmd3', 'smd0', 'smd1', 'smd2', 'smd3') or (stem.startswith('rank') and stem[4:].isdigit()) or (stem.startswith('awrd') and stem[4:].isdigit() and int(stem[4:]) in range(46, 86)): save(stem, picture(unpacked(b)))
    save('stamp_done', Screen(big, 'components/artwork/localizedart/missionAccomplished_0')[0]); save('stamp_failed', Screen(big, 'components/artwork/localizedart/missionFailed_0')[0])
    intro = Screen(big, 'screens/missionIntro/OvMissionIntro')
    save('next', intro[0])
    for name in ('moh_8', 'moh_10', 'moh_11', 'moh_14', 'moh_18'): font(GAMES['h1'] / f'fonts/{name}.mfn', name, OUT / 'h1')


def heroes2(save):
    big, small = archive(GAMES['h2'] / 'gui/fe.big'), archive(GAMES['h2'] / 'gui/fecro.big')
    S = lambda name: Screen(big, name)
    menu, select, details, results = S('screens/menu/ScrMainMenu'), S('screens/campaign/ScrMissionSelect'), S('screens/campaign/OvMissionDetails'), S('screens/campaign/ScrMissionResults')
    art, card, tabs, bar, paper = S('components/artwork/StdArt'), S('components/controls/Overlay'), S('components/controls/MainMenu'), S('components/controls/Highlight'), S('components/artwork/backgrounds/BgServiceRecord')
    black = 0xff000000
    save('front', compose([(menu[3], -23, 65), (menu[3], 509, 65, -1, 1), (menu[2], 53, 75), (menu[1], 0, 92), (menu[0], 114, 19)]))
    grass = [(select[39], 0, 0), (select[38], 341, 0), (select[37], 0, 106)]
    # The map in the soldier's hands, from its fourteen pieces
    whole = [(select[i], x, y) for i, x, y in ((8, 74, 123), (7, 469, 110), (6, 155, 164), (4, 185, 69), (1, 377, 69), (41, 421, 116), (36, 442, 164), (34, 347, 164), (29, 107, 164), (24, 137, 69), (20, 183, 37), (15, 364, 41), (11, 421, 68), (0, 469, 198))]
    save('map', compose(whole))
    save('map_front', compose(grass + [(select[40], -23, -6, 1.12, 1, 0xd6ffffff), (select[2], 28, 26, 1.15, 1), (select[2], 28, 46, 1.15, 1)]))
    save('grass', compose(grass))
    for name, i in (('monastery', 9), ('city', 13), ('village', 17), ('base', 21), ('port', 25), ('beach', 28), ('sewers', 32)):
        save(name, select[i]); save(name + '_on', select[i + (2 if name == 'beach' else 1)])
    save('map_stamp', select[3]); save('medal_brush', select[5])
    stars, dash = details[12], details[14]
    dashes = lambda y, xs: [(dash, x, y) for x in xs]
    sheet = lambda p, dx, dy: [(p[i], x + dx, y + dy) for i, x, y in ((0, 17, -7), (1, 17, 148), (7, -7, -7), (8, -7, 148), (10, -7, 244), (9, 17, 292), (6, 113, 292), (5, 295, 292), (2, 391, -7), (3, 391, 148), (4, 391, 244))]
    # white stars, turned black
    save('details', compose(sheet(details, 37, -68) + [(art[8], 376, 88, 1, 1, 0xb2ffffff), (details[11], 143, 49, 1, 1, 0x7fffffff), (stars, 110, 13, -1, 1, black), (stars, 403, 13, -1, 1, black)]
        + dashes(32, (50, 82, 114, 146, 179, 210, 243, 274, 307, 339, 371, 402)) + [(details[17], 39, 213), (details[16].resize((214, 27)), 135, 213), (details[15], 349, 213), (details[18], 41, 210, 1.03, 1), (details[18], 424, 243, -.96, -1)]))
    save('results', compose([(results[0], 37, -68), (results[1], 143, 54, 1, 1, 0x7fffffff), (art[8], 376, 80, 1, 1, 0x99ffffff), (results[2], 112, 6, -1, 1, black), (results[2], 404, 6, -1, 1, black)]
        + [(dash, x, y) for y in (34, 47, 228) for x in range(58, 420, 31)] + [(results[4], 240, y, .25, 1) for y in range(56, 220, 6)]))
    save('results_brush', results[6]); save('check', results[5]); save('tick', results[9]); save('stars', stars); save('dash', dash); save('splat', results[7])
    letter, awards = S('screens/missionIntro/OvMissionIntro'), S('screens/campaign/OvResultsAwards')
    save('letter', letter[0].convert('RGB'))
    save('award', compose([(awards[4], 142, 60), (awards[5], 43, 0), (awards[1], 90, 106), (awards[2].resize((244, 44)), 118, 106), (awards[3], 362, 106)]))
    save('record', compose([(paper[i], x, y) for i, x, y in ((10, 53, 72), (11, 53, 0), (12, 337, 213), (13, 53, 216), (14, 172, 216), (6, 30, 0), (5, 21, 95), (4, 23, 191), (3, 427, 197), (2, 427, 106), (1, 427, 0), (8, 219, -2))]))
    save('record_grass', compose([(paper[0], 0, 119), (paper[0], 480, 119, -1, 1)]))
    # The card: 252 x 152, a 9-slice of 48 and 30; the stamp apart
    save('card', compose([(card[9], 0, 0), (card[10], 48, 0), (card[3], 204, 0), (card[2], 0, 30), (card[6], 48, 30), (card[7], 204, 30), (card[5], 0, 122), (card[1], 48, 122), (card[4], 204, 122)], (252, 152)))
    page = S('screens/servicerecord/ScrServiceRecordAwards')
    save('burst', page[6]); save('red_check', page[2]); save('red_tick', page[3])
    knob = S('components/controls/Scrollbar')
    save('knob', compose([(knob[4], 0, 0), (knob[2].crop((0, 0, 17, 12)), 0, 13), (knob[3], 0, 25)], (18, 40))); save('scroll_arrow', knob[1].rotate(-90, expand=True))
    save('card_stamp', card[8]); save('brush', tabs[2]); save('arrow', tabs[1]); save('highlight', bar[0]); save('highlight_long', bar[1])
    pause = Screen(archive(GAMES['h2'] / 'gui/pause.big'), 'screens/pausemenu/ScrPauseMenuSP')
    line, side = pause[2], pause[2].rotate(90, expand=True)
    pieces = [(line, x, y) for y in (28, 41, 222) for x in (34, 116, 205, 294)] + [(line.crop((0, 0, 60, 3)), 383, y) for y in (28, 41, 222)] + [(side, x, y) for x in (32, 442) for y in (29, 118, 135)]
    save('pause_frame', compose(pieces + [(pause[1].rotate(90, expand=True), 236, y) for y in range(28, 215, 17)] + [(pause[0], 48, 7), (pause[0], 393, 7)]))
    box = pause[3].convert('RGBA'); white = Image.new('RGBA', box.size, (255, 255, 255, 0)); white.putalpha(box.getchannel('A')); save('pause_check', white); save('pause_tick', pause[4])
    scores = Screen(archive(GAMES['h2'] / 'gui/pause.big'), 'screens/pausemenu/ScrPauseResultsMP') # scripts/scoreboard_h2.gd
    for name, i in (('allies', 0), ('axis', 1), ('row', 3), ('line', 4), ('mark', 6), ('dead', 9), ('stars', 10)): save('mp_' + name, scores[i])
    save('mp_side', scores[4].rotate(90, expand=True))
    grounds = {n: unpacked(b) for n, b in archive(GAMES['h2'] / 'gui/background.big').items()}
    save('lock', Screen(archive(GAMES['h2'] / 'gui/fe.big'), 'screens/options/ScrCampaignVideos')[1])
    save('scratches', picture(grounds['scratchtexture.msh'])); save('gradient', picture(grounds['menugradient.msh']))
    for n, b in small.items():
        stem = n[:-4]
        if stem[:4] in ('lgmd', 'smd0', 'smd1', 'smd2', 'smd3') or (stem[:4] in ('rank', 'awrd') and stem[4:].isdigit()) or (stem.startswith('lvmp00')): save(stem, picture(unpacked(b)))
    for source, name in (('stencilstd_12', 'stencil_12'), ('stencilstd_16', 'stencil_16'), ('secretservice_13', 'typewriter_13'), ('secretservice_16', 'typewriter_16'), ('futurastd_11', 'futura_11'), ('auxgraph', 'auxgraph')): font(GAMES['h2'] / f'fonts/{source}.mfn', name, OUT / 'h2')
    # Loading pictures of the campaign levels
    for level in sorted((GAMES['h2'] / 'data/1').glob('1_*')):
        if not (ROOT / 'assets/maps' / ('h2_' + level.name)).exists(): continue
        parts = archive(level / 'loading.viv')
        four = [picture(parts['us/loadimg%d.msh' % k]) for k in (1, 2, 3, 4)]
        compose([(four[1], 0, 0), (four[0], 240, 0), (four[2], 0, 136), (four[3], 240, 136)]).convert('RGB').save(ROOT / f'assets/ui/original/loading/h2_{level.name}.png')
        padded = Image.new('RGB', (512, 512)) # as tools/recover_loading_art.py
        padded.paste(Image.open(ROOT / f'assets/ui/original/loading/h2_{level.name}.png'), (0, 0))
        padded.save(ROOT / f'assets/ui/original/loading/vita/h2_{level.name}.png')
    # The moving backdrop: a film for the desktops, five pictures a second for the consoles (as tools/make_menu_flipbook.py)
    film = GAMES['h2'] / 'movies/fe.pmf'
    import imageio_ffmpeg
    ffmpeg = imageio_ffmpeg.get_ffmpeg_exe() # the installed 8.0 writes Theora that nothing can read back
    subprocess.run([ffmpeg, '-v', 'error', '-i', str(film), '-an', '-c:v', 'libtheora', '-q:v', '8', '-pix_fmt', 'yuv420p', '-y', str(FRONT / 'menu_backdrop_h2.ogv')], check=True)
    assert not subprocess.run([ffmpeg, '-v', 'error', '-i', str(FRONT / 'menu_backdrop_h2.ogv'), '-f', 'null', '-'], capture_output=True).stderr
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run([ffmpeg, '-v', 'error', '-i', str(film), '-vf', 'fps=5', '-pix_fmt', 'yuvj420p', '-q:v', '4', folder + '/%04d.jpg'], check=True)
        films = [p.read_bytes() for p in sorted(Path(folder).glob('*.jpg'))]
        Image.open(sorted(Path(folder).glob('*.jpg'))[0]).convert('RGB').save(FRONT / 'menu_backdrop_h2.png') # behind it, or without it
    at, offsets = 12 + 4 * (len(films) + 1), []
    for p in films: offsets.append(at); at += len(p)
    (FRONT / 'menu_backdrop_h2.bin').write_bytes(b'FLIP' + struct.pack('<2I', 5, len(films)) + struct.pack('<%dI' % (len(films) + 1), *offsets, at) + b''.join(films))


def letters():
    """The officer's letter before every mission; Heroes 2 has one for each place."""
    def table(path):
        raw = path.read_bytes()
        return [s.replace('\r', '') for s in raw[len(raw) % 2:].decode('utf-16le', 'replace').split('\0')]
    one, two, made = table(GAMES['h1'] / 'locale/english.loc'), table(GAMES['h2'] / 'locale/eng_us.loc'), {}
    for k, m in enumerate((101, 102, 103, 104, 105, 201, 202, 203, 205, 206, 301, 302, 303, 304, 306)):
        made['1_%d' % m] = [part.strip() for part in (one[4198 + 2 * k], one[4228 + 2 * k], one[4258 + 2 * k])]
    for k, place in enumerate((1, 2, 3, 4, 5, 6, 7)): made['h2_%d' % place] = [two[4560 + 2 * k].strip()]
    plain = lambda s: s.replace('’', "'").replace('‘', "'").replace('“', '"').replace('”', '"').replace('—', '-').replace('–', '-').replace('…', '...').replace('Sgt..', 'Sgt.')
    made = {key: [plain(s) for s in pages] for key, pages in made.items()}
    (ROOT / 'assets/campaign/letters.json').write_text(json.dumps(made, indent=1) + '\n')
    return made


def main():
    sizes = {}
    for game, make in (('h1', heroes1), ('h2', heroes2)):
        folder = OUT / game
        folder.mkdir(parents=True, exist_ok=True)
        def save(name, im):
            im.save(folder / (name + '.png'))
            sizes[game + '/' + name] = list(im.size)
        make(save)
    (OUT / 'catalog.json').write_text(json.dumps(sizes, indent=1) + '\n')
    print(len(sizes), 'pictures', len(letters()), 'letters')


if __name__ == '__main__':
    if len(sys.argv) == 4 and sys.argv[1] == '--layout':
        found, root = read_layout(unpacked(next(b for n, b in _members(unpacked(archive(GAMES[sys.argv[2]] / 'gui/fe.big')[sys.argv[3].lower() + '.big'])) if n.endswith('.apt'))))
        for number, e in found.items(): print('*' if number == root else ' ', number, {k: v for k, v in e.items() if k != 'frames'}, *['\n      %d %s' % (f, i) for f, items in enumerate(e.get('frames', [])[:3]) for i in items])
    else: main()
