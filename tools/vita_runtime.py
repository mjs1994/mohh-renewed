"""The Vita runtime (eboot.bin) every Vita package ships with.

The stock Homebrodot Vita template reserves only 10 MiB for SceLibc, which the on-device shader
compiler uses; new shader variants compiled the first time something renders (bots, effects)
exhausted it and crashed in glCompileShader. The project's own runtime (built by
tools/build_vita_enet_runtime.py) reserves SceLibc 32 MiB / Newlib 199 MiB / graphics 256 MiB (same
487 MiB total), writes shader checkpoints to user://vita_shader_last.glsl, and compiles the ENet
module (LAN/online multiplayer). The user confirmed on hardware (22 Nov 2026) that the ENet build
works, so it is now the default for the full game and the benchmark.

Set MOHH_STOCK_VITA_RUNTIME=1 to package with the stock template runtime instead (for comparisons), or
MOHH_PREVIOUS_VITA_RUNTIME=1 for the runtime before the render thread, faster skinning and new audio driver
(research/vita_native_20261120/backup_runtime_before_render_thread, shipped in v14), or
MOHH_PREVIOUS_VITA_RUNTIME=fast_calls for the one shipped in v24/v25, before the faster engine calls and the skinning thread, or
MOHH_PREVIOUS_VITA_RUNTIME=native_helpers for the one shipped in v26, before the C++ game helpers, or
MOHH_PREVIOUS_VITA_RUNTIME=capsule_contacts for the one shipped in v27, before the direct capsule collision, or
MOHH_PREVIOUS_VITA_RUNTIME=lean_targets for the one shipped in v28, before the unused screen buffers were dropped, or
MOHH_PREVIOUS_VITA_RUNTIME=shader_cache for the one before the shader program cache. Without rebuilding anything,
holding L while the game starts turns only the render thread off.
"""
from pathlib import Path
import hashlib
import json
import os
import struct

ROOT = Path(__file__).resolve().parents[1]
RUNTIME_DIR = ROOT / 'research/vita_native_20261120/Homebrodot-Godot-f4cf737/bin/temp-build'
# In a release: the finished runtime with the facts checked here when it was packed (installer/make_release.py).
PACKED = ROOT / 'platform/vita/runtime'
PREVIOUS_RUNTIMES = {'1': ROOT / 'research/vita_native_20261120/backup_runtime_before_render_thread',
                     'fast_calls': ROOT / 'research/vita_native_20261120/backup_runtime_before_fast_calls',
                     'native_helpers': ROOT / 'research/vita_native_20261120/backup_runtime_before_native_helpers',
                     'capsule_contacts': ROOT / 'research/vita_native_20261120/backup_runtime_before_capsule_contacts',
                     'lean_targets': ROOT / 'research/vita_native_20261120/backup_runtime_before_lean_targets',
                     'shader_cache': ROOT / 'research/vita_native_20261120/backup_runtime_before_shader_cache'}
CAPSULE = b'mohh_capsule_contacts_v1' # left in the binary by tools/vita_capsule_contacts.py
LEAN_TARGETS = b'mohh_lean_targets_v1' # tools/vita_lean_targets.py
COMMIT = 'f4cf737d9c7e7453f28cc1056f320f044df083fc'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def load():
    """Return {'eboot': bytes, 'metadata': dict} for the project runtime, or None for the stock one."""
    if os.environ.get('MOHH_STOCK_VITA_RUNTIME') == '1':
        return None
    previous = os.environ.get('MOHH_PREVIOUS_VITA_RUNTIME', '')
    folder = PREVIOUS_RUNTIMES[previous] if previous else RUNTIME_DIR
    elf_path = folder / 'godot.vita.opt.32'
    eboot_path = folder / 'eboot.bin'
    if not previous and not elf_path.exists() and (PACKED / 'runtime.json').exists():
        metadata = json.loads((PACKED / 'runtime.json').read_text())
        eboot = (PACKED / 'eboot.bin').read_bytes()
        if eboot[:4] != b'SCE\0' or digest(eboot) != metadata['eboot_sha256']:
            raise ValueError('The Vita runtime in ' + str(PACKED) + ' is damaged')
        return {'eboot': eboot, 'metadata': metadata}
    if not elf_path.exists() or not eboot_path.exists():
        raise FileNotFoundError('Vita runtime binaries missing (' + str(RUNTIME_DIR) + '); run tools/build_vita_enet_runtime.py '
                                'or set MOHH_STOCK_VITA_RUNTIME=1 to package the stock runtime')
    elf = elf_path.read_bytes()
    eboot = eboot_path.read_bytes()
    if elf[:6] != b'\x7fELF\x01\x01' or struct.unpack_from('<H', elf, 18)[0] != 40:
        raise ValueError('Runtime must be a little-endian ARM32 ELF')
    if eboot[:4] != b'SCE\0':
        raise ValueError('Runtime must be a Vita SELF executable')
    for name in [b'NetworkedMultiplayerENet', b'vita_enet_experimental', b'VITA_SHADER_CHECKPOINT']:
        if name not in elf:
            raise ValueError('Runtime is missing ' + name.decode())
    shader_cache = b'VITA_SHADER_CACHE_V1' in elf
    render_profile = b'VITA_RENDER_PROFILE' in elf
    render_thread = b'render_thread.pending' in elf
    draw_time = b'mohh_draw_usec' in elf
    skin_worker = b'mohh_worker' in elf
    metadata = {
        'engine_commit': COMMIT,
        'engine_build': 'vita_enet_experimental',
        'enet_compiled': True,
        'shader_program_cache': shader_cache,
        'render_profile': render_profile,
        'render_thread': render_thread,
        'draw_time': draw_time,
        'skin_worker': skin_worker,
        'native_helpers': b'MohhNative' in elf,
        'capsule_contacts': CAPSULE in elf,
        'lean_targets': LEAN_TARGETS in elf,
        'hardware': ('ENet runtime reported working by the user on 22 Nov 2026 (without the shader cache); stock-runtime builds crashed when bots first rendered'
                     if not shader_cache else
                     'Drawing on a second CPU core, faster skinning and new audio driver ran on hardware 24 Dec 2026 (v21, v22); v24 with the drawing-time readout too; v26 with the faster engine calls and the skinning thread (about 34 s with 7 bots, no crash)' + ('; v27 with the C++ game helpers (4 min with 7 bots, no crash)' if b'MohhNative' in elf else '') + ('; v28 with the direct capsule collision (about 80 s with 7 bots, no crash)' if CAPSULE in elf else '') + ('; v29 without the unused screen buffers (tools/vita_lean_targets.py) and at 100% resolution (about 3 min with 7 bots, no crash)' if LEAN_TARGETS in elf else '')
                     if render_thread else
                     'ENet runtime confirmed on hardware 22 Nov 2026; the shader program cache added on top (tools/vita_shader_cache.py) is NOT yet hardware-tested: it only activates if the driver exposes GL_OES_get_program_binary and logs to user://shader_cache_stats.txt'),
        'memory': 'SceLibc 32 MiB (shader compiler), Newlib 199 MiB, graphics 256 MiB; stock is SceLibc 10 / Newlib 221 / graphics 256',
        'elf_sha256': digest(elf),
        'eboot_sha256': digest(eboot),
    }
    return {'eboot': eboot, 'metadata': metadata}


if __name__ == '__main__':
    runtime = load()
    print(json.dumps(runtime['metadata'], indent=2) if runtime else 'stock runtime selected')
