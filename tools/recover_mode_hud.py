"""The original's pictures for the team modes' display (data/hud/mp/*.xml names them): point balls, flags, shields, bomb."""
import json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'moh-heroes-research'))
from recover_roster import SOURCE, decode_image
from str_assets import Stream
OUT = Path(__file__).resolve().parents[1] / 'assets/ui/hud/modes'
OUT.mkdir(exist_ok=True)
NAMES = {0x17c1dbfa: 'logo_neutral', 0x584c50d5: 'logo_allies', 0x4e9d8d68: 'logo_allies_alert', 0x989c881e: 'logo_axis', 0x3bcc785e: 'logo_axis_alert',
         0xe5cba13b: 'flag_allies', 0xb361b904: 'flag_allies_taken', 0xb7f98f13: 'flag_axis', 0x137565ce: 'flag_axis_taken', 0xec71c025: 'shield_green',
         0xc770854c: 'shield_red', 0x73bb1d1f: 'user_has_flag', 0x24d0308c: 'control_flag', 0x497513bc: 'control_back', 0xdc5041e4: 'control_green', 0xdd63eec5: 'control_red', 0x0475b8c0: 'bomb_icon'}
found = {}
for path in sorted((SOURCE / 'data/2/2_115').glob('*.str')):
    stream = Stream(path)
    for r in stream.records:
        try: b = stream.blob(r)
        except Exception: continue
        if not b or not b.startswith(b'SHPM'): continue
        tag = b[16:20].decode('ascii', 'replace')
        if tag not in ('mp_l', 'mp_f', 'mp_s', 'mp_c', 'user', 'bomb') or r['key'] in found: continue
        if r['key'] not in NAMES: continue # the second pair of Axis logos
        name = NAMES[r['key']]
        found[r['key']] = (name, str(path.relative_to(SOURCE)))
        decode_image(b, OUT / (name + '.png'))
        print(*found[r['key']], flush=True)
print(len(found))
