"""The Heroes 2 display (data/hud/shared/hud2.xml) as pictures: assets/ui/hud/h2, and two Heroes 1 pictures the first recovery missed.

The game files are only read. The pictures are found by their tag and size, which together are unique among the display's art."""
import hashlib, json, re, struct, sys
from pathlib import Path
from PIL import Image
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'moh-heroes-research'))
from recover_roster import decode_image
ROOT = Path(__file__).resolve().parents[1]
PSP = Path('D:/Emulation/PSP')
H2 = PSP / 'MOH_HEROES_2/PSP_GAME/USRDIR'
OUT = ROOT / 'assets/ui/hud/h2'
# name: (tag, width, height[, which of several, in file order])
ART = {
    'compass_glass': ('psp_', 90, 90, 'glass'), 'compass_center': ('psp_', 90, 90, 'ring'), 'compass_outline': ('psp_', 90, 90, 'outline'),
    'healthmask_corner': ('psp_', 184, 136), 'healthmask_middle': ('psp_', 114, 50), 'hitcorner': ('psp_', 122, 71), 'hitedge': ('psp_', 101, 43),
    'stance_stand': ('psps', 25, 45), 'stance_crouch': ('psps', 37, 34), 'stance_sprint': ('psps', 34, 41),
    'sprint_frame': ('psps', 7, 40), 'sprint_fill': ('psps', 3, 36), 'crosshair_curve': ('reti', 26, 26, 'thin'),
    'ammo': ('ammo', 21, 26, 'bullets'), 'grenade': ('ammo', 21, 26, 'grenade'), 'timer_back': ('stop', 46, 62),
    'team': ('team', 8, 8), 'opponent': ('oppo', 8, 8), 'grenade_dot': ('gren', 11, 11), 'primary': ('prim', 17, 17), 'secondary': ('seco', 15, 15),
    'icon_headshot': ('icon', 33, 43), 'grenade_incoming': ('gren', 39, 44), 'grenade_arrow': ('gren', 24, 23), 'checkpoint_star': ('chec', 42, 40),
    'logo_neutral': ('mp_l', 'e5b1661b'), 'logo_allies': ('mp_l', '4af1ff86'), 'logo_allies_alert': ('mp_l', 'c64a1e2f'), 'logo_axis': ('mp_l', '8a21274d'), 'logo_axis_alert': ('mp_l', 'b31beb19'),
    'flag_allies': ('mp_f', 'f7760e68'), 'flag_allies_taken': ('mp_f', '3bb62a43'), 'flag_axis': ('mp_f', 'f154f19d'), 'flag_axis_taken': ('mp_f', 'ba3b7e62'),
    'shield_green': ('mp_s', '1e017dc4'), 'shield_red': ('mp_s', 'cd368615'), 'user_has_flag': ('user', 17, 15), 'bomb_icon': ('bomb', 29, 34),
    'control_back': ('mp_c', 96, 22), 'control_flag': ('mp_c', 12, 25), 'control_green': ('mp_c', '5487d2a3'), 'control_red': ('mp_c', '742df569'),
    'gun_bar': ('gunb', 101, 19), 'gun_enfield': ('gune', 94, 19), 'gun_frag': ('gunf', 18, 30), 'gun_gewehr': ('gung', 105, 21), 'gun_karabiner': ('gunk', 102, 24),
    'gun_luger': ('gunl', 43, 31), 'gun_bazooka': ('gunm', 110, 21), 'gun_garand': ('gunm', 87, 17), 'gun_mp40': ('gunm', 63, 32), 'gun_stg': ('gunS', 77, 30),
    'gun_panzerschreck': ('gunp', 115, 22), 'gun_shotgun': ('guns', 85, 18), 'gun_thompson': ('gunt', 69, 23), 'gun_colt': ('gun4', 38, 26)}


def pictures(path):
    b = path.read_bytes()
    for m in re.finditer(b'SHPM', b):
        o = m.start()
        size = struct.unpack_from('<I', b, o + 4)[0]
        blob = b[o:o + size]
        at = struct.unpack_from('<I', blob, 20)[0] if len(blob) > 32 else 0
        if at and at + 16 < len(blob): yield b[o + 16:o + 20].decode('latin1'), *struct.unpack_from('<2H', blob, at + 4), blob


def keys(path):
    """Record keys by picture, for art that only its key tells apart."""
    from str_assets import Stream
    s = Stream(path)
    return {hashlib.md5(b).digest(): '%08x' % r['key'] for r in s.records for b in [s.blob(r)] if b and b.startswith(b'SHPM')}


def decode(blob, path):
    at = struct.unpack_from('<I', blob, 20)[0]
    if blob[at] != 0x5b: return decode_image(blob, path)
    # Plain RGBA in the PSP's blocks of 16 bytes by 8 rows.
    w, h = struct.unpack_from('<2H', blob, at + 4)
    row, rows, data, i = (w * 4 + 15) // 16 * 16, (h + 7) // 8 * 8, blob[at + 16:], 0
    out = bytearray(row * rows)
    for y in range(0, rows, 8):
        for x in range(0, row, 16):
            for line in range(y, y + 8):
                out[line * row + x:line * row + x + 16] = data[i:i + 16]
                i += 16
    Image.frombytes('RGBA', (row // 4, rows), bytes(out)).crop((0, 0, w, h)).save(path)


def looks(path):
    """Tells the pictures apart that share tag and size."""
    im = Image.open(path).convert('RGBA')
    w, h = im.size
    if w == 90:
        middle = im.getpixel((45, 45))
        return 'outline' if middle[3] < 20 else ('ring' if min(middle[:3]) > 150 else 'glass')
    if w == 26: return 'thin' if sum(1 for p in im.getdata() if 0 < p[3] < 120) < 60 else 'glow'
    if w == 21: return 'grenade' if im.getpixel((1, 20))[3] < 60 else 'bullets'
    return ''


def font(source, name):
    data = source.read_bytes()
    assert data[:4] == b'FntM'
    count, glyphs, image, height = struct.unpack_from('<H', data, 10)[0], struct.unpack_from('<I', data, 20)[0], struct.unpack_from('<I', data, 28)[0], struct.unpack_from('<I', data, 36)[0]
    pixels = data[image:]
    info = decode_image(struct.pack('<4sII4s4sI8s', b'SHPM', 32 + len(pixels), 1, b'G359', b'font', 32, b'0' * 8) + pixels, OUT / (name + '.png'))
    chars = []
    for i in range(count):
        at = glyphs + i * 16
        code, w, h, x, y = struct.unpack_from('<HBBHH', data, at)
        xo, yo = struct.unpack_from('<2b', data, at + 9)
        chars.append('char id=%d x=%d y=%d width=%d height=%d xoffset=%d yoffset=%d xadvance=%d page=0 chnl=15' % (code, x, y, w, h, xo, yo, struct.unpack_from('<H', data, at + 14)[0]))
    (OUT / (name + '.fnt')).write_text('\n'.join([
        f'info face="{name}" size={height} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=0,0',
        f'common lineHeight={height + 2} base={height} scaleW={info["width"]} scaleH={info["height"]} pages=1 packed=0', f'page id=0 file="{name}.png"', f'chars count={count}'] + chars) + '\n')


def main():
    OUT.mkdir(exist_ok=True)
    trial, done = OUT / '_trial.png', {}
    for level in ('data/2/2_171/level_a.str', 'data/1/1_101/level_a.str'):
        known = keys(H2 / level)
        for tag, w, h, blob in pictures(H2 / level):
            for name, want in ART.items():
                if name in done or want[0] != tag: continue
                if isinstance(want[1], str):
                    if known.get(hashlib.md5(blob).digest()) != want[1]: continue
                elif want[1:3] != (w, h): continue
                decode(blob, trial)
                if len(want) == 4 and looks(trial) != want[3]: continue
                trial.replace(OUT / (name + '.png'))
                done[name] = [level, tag, w, h]
                break
    trial.unlink(missing_ok=True)
    font(H2 / 'fonts/secretservice_13.mfn', 'hud_font')
    # The glass turns from green to brown with the wounds: red and green change places.
    glass = Image.open(OUT / 'compass_glass.png').convert('RGBA')
    r, g, b, a = glass.split()
    Image.merge('RGBA', (g, r, b, a)).save(OUT / 'compass_glass_hurt.png')
    (OUT / 'catalog.json').write_text(json.dumps(done, indent=1) + '\n')
    missing = set(ART) - set(done)
    for tag, w, h, blob in pictures(PSP / 'MOH_HEROES/PSP_GAME/USRDIR/data/2/2_285/level_a.str'):
        if (tag, w, h) == ('medk', 21, 23): decode(blob, OUT.parent / 'medkit.png')
        if (tag, w, h) == ('hit_', 90, 68): decode(blob, OUT.parent / 'hit_indicator.png')
    print(len(done), 'missing:', missing)


if __name__ == '__main__': main()
