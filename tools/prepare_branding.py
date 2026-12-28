"""Validate editable artwork and prepare platform icon containers before exports."""
from pathlib import Path
import struct
import zipfile
import zlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TITLE = 'Medal of Honor: Heroes Renewed'
# This Homebrodot release uses the Vita title as a Windows output filename.
VITA_EXPORT_TITLE = TITLE.replace(':', ' -')
ART = ROOT / 'platform/artwork'
SIZES = {
    'application.png': (256, 256),
    'windows.png': (256, 256),
    'macos.png': (1024, 1024),
    'android.png': (512, 512),
    'linux.png': (256, 256),
    'switch.jpg': (256, 256),
    'vita-icon.png': (128, 128),
    'vita-splash.png': (960, 544),
    'vita-background.png': (840, 500),
    'vita-start.png': (280, 158),
}
VITA_ASSETS = {
    'sce_sys/icon0.png': 'vita-icon.png',
    'sce_sys/pic0.png': 'vita-splash.png',
    'sce_sys/livearea/contents/bg.png': 'vita-background.png',
    'sce_sys/livearea/contents/startup.png': 'vita-start.png',
}


def check_vita_png(name, data):
    expected = SIZES[VITA_ASSETS[name]]
    if len(data) < 33 or data[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack_from('>IIBBB', data, 16) != (*expected,8,3,0):
        raise ValueError(f'{name} must be {expected[0]}x{expected[1]} 8-bit indexed PNG')
    if data[28] != 0:
        raise ValueError(f'{name} must be non-interlaced')


def vita_artwork():
    """Quantize install artwork in memory; never alter the editable originals."""
    result = {}
    for target, source_name in VITA_ASSETS.items():
        source = ART/source_name
        data = source.read_bytes()
        try:
            check_vita_png(target,data)
        except ValueError:
            magick = shutil.which('magick')
            if not magick:
                raise RuntimeError('Vita artwork needs indexed PNG conversion. Install ImageMagick (magick), or save the four Vita source PNGs as 8-bit indexed images.')
            conversion = subprocess.run([magick,str(source),'-strip','-dither','FloydSteinberg',
                '-colors','256','-depth','8','-define','png:bit-depth=8',
                '-define','png:color-type=3','PNG8:-'],capture_output=True,timeout=30,
                creationflags=getattr(subprocess,'CREATE_NO_WINDOW',0))
            if conversion.returncode:
                raise RuntimeError('Vita artwork conversion failed: '+conversion.stderr.decode(errors='replace'))
            data = conversion.stdout
            check_vita_png(target,data)
        result[target] = data
    return result


def validate_vita_assets(archive):
    for name in VITA_ASSETS:
        check_vita_png(name,archive.read(name))


def icon_variants(data):
    """Decode 8-bit RGB/RGBA PNGs and make all Windows icon sizes, without PIL."""
    w, h, depth, color, compression, filtering, interlace = struct.unpack_from('>IIBBBBB', data, 16)
    if depth != 8 or color not in (2, 6) or interlace:
        raise ValueError('windows.png must be a non-interlaced 8-bit RGB or RGBA PNG')
    channels = 3 if color == 2 else 4
    packed = bytearray(); offset = 8
    while offset < len(data):
        size = struct.unpack_from('>I', data, offset)[0]
        if data[offset+4:offset+8] == b'IDAT':
            packed.extend(data[offset+8:offset+8+size])
        offset += size + 12
    raw = zlib.decompress(packed); rows = []; stride = w * channels
    for y in range(h):
        start = y * (stride + 1); kind = raw[start]
        row = bytearray(raw[start+1:start+1+stride]); previous = rows[-1] if rows else bytes(stride)
        for x in range(stride):
            a = row[x-channels] if x >= channels else 0
            b = previous[x]; c = previous[x-channels] if x >= channels else 0
            if kind == 1: predictor = a
            elif kind == 2: predictor = b
            elif kind == 3: predictor = (a+b)//2
            elif kind == 4:
                p = a+b-c; distances = (abs(p-a), abs(p-b), abs(p-c))
                predictor = (a,b,c)[distances.index(min(distances))]
            elif kind == 0: predictor = 0
            else: raise ValueError('Unsupported PNG filter')
            row[x] = (row[x]+predictor) & 255
        rows.append(row)
    def chunk(kind, body):
        return struct.pack('>I',len(body))+kind+body+struct.pack('>I',zlib.crc32(kind+body))
    result = []
    for size in (16,32,48,64,128,256):
        # Box filtering retains readable edges when shrinking the source icon.
        scale = w/size; pixels = bytearray()
        for y in range(size):
            pixels.append(0)
            for x in range(size):
                samples = [rows[sy][sx*channels:sx*channels+channels]
                           for sy in range(int(y*scale),max(int(y*scale)+1,int((y+1)*scale)))
                           for sx in range(int(x*scale),max(int(x*scale)+1,int((x+1)*scale)))]
                pixels.extend(round(sum(pixel[c] for pixel in samples)/len(samples)) for c in range(channels))
        header = struct.pack('>IIBBBBB',size,size,8,color,0,0,0)
        png = b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',header)+chunk(b'IDAT',zlib.compress(pixels))+chunk(b'IEND',b'')
        result.append((size,png))
    return result


def prepare():
    for name, expected in SIZES.items():
        data = (ART / name).read_bytes()
        if name.endswith('.jpg'):
            offset = 2
            if data[:2] != b'\xff\xd8': raise ValueError('switch.jpg must be a baseline RGB JPEG')
            while offset < len(data):
                if data[offset] != 255: raise ValueError('Malformed Switch JPEG')
                marker = data[offset+1]; length = struct.unpack_from('>H',data,offset+2)[0]
                if marker == 0xc0:
                    depth, h, w, channels = struct.unpack_from('>BHHB',data,offset+4)
                    if (w,h) != expected or channels != 3 or depth != 8:
                        raise ValueError('switch.jpg must be 256x256 baseline RGB JPEG')
                    break
                offset += 2+length
            else: raise ValueError('switch.jpg must be a baseline RGB JPEG')
            continue
        if data[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack_from('>II', data, 16) != expected:
            raise ValueError(f'{ART / name} must be a {expected[0]}x{expected[1]} PNG')
    generated = ART / 'generated'
    generated.mkdir(exist_ok=True)
    # PNG-compressed ICO and ICNS keep preparation dependency-free.
    png = (ART / 'windows.png').read_bytes()
    variants = icon_variants(png)
    ico = struct.pack('<HHH', 0, 1, len(variants)); offset = 6 + 16*len(variants)
    for size, data in variants:
        ico += struct.pack('<BBBBHHII', size%256, size%256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    ico += b''.join(data for size,data in variants)
    (generated / 'windows.ico').write_bytes(ico)
    png = (ART / 'macos.png').read_bytes()
    (generated / 'macos.icns').write_bytes(b'icns' + struct.pack('>I', len(png) + 16) + b'ic10' + struct.pack('>I', len(png) + 8) + png)
    print('Validated branding artwork and prepared ICO/ICNS', flush=True)


# What Windows shows for the game: in the firewall question, the task manager and the file's details.
WINDOWS_NAME = 'Medal Of Honor Heroes: Renewed'
WINDOWS_PUBLISHER = 'EA (Fan project)'


def version_resource(version=(0, 1, 0, 0)):
    """A VERSIONINFO block with the game's name in place of the engine's; the engine's copyright line stays."""
    def block(key, value=b'', text=False, children=()):
        body = key.encode('utf-16le') + b'\0\0'
        body += b'\0' * (-(6 + len(body)) % 4) + value
        for child in children:
            body += b'\0' * (-(6 + len(body)) % 4) + child
        return struct.pack('<HHH', 6 + len(body), len(value) // 2 if text else len(value), int(text)) + body
    number = '.'.join(map(str, version))
    strings = {'CompanyName': WINDOWS_PUBLISHER, 'FileDescription': WINDOWS_NAME, 'FileVersion': number,
               'InternalName': WINDOWS_NAME, 'ProductName': WINDOWS_NAME, 'ProductVersion': number,
               'LegalCopyright': 'Godot Engine: Copyright (c) 2007-2023 Juan Linietsky, Ariel Manzur and contributors'}
    high, low = version[0] << 16 | version[1], version[2] << 16 | version[3]
    fixed = struct.pack('<13I', 0xFEEF04BD, 0x10000, high, low, high, low, 0x3F, 0, 0x40004, 1, 0, 0, 0)
    table = block('040904b0', text=True, children=[block(k, (v + '\0').encode('utf-16le'), True) for k, v in strings.items()])
    return block('VS_VERSION_INFO', fixed, children=[block('StringFileInfo', text=True, children=[table]),
        block('VarFileInfo', text=True, children=[block('Translation', struct.pack('<HH', 0x409, 1200))])])


def brand_windows(executable):
    """Update the exported PE's icon and name using Windows' own resource API."""
    import os
    if os.name != 'nt':
        print('The Windows program keeps the engine\'s icon: only Windows can change it')
        return
    import ctypes
    from ctypes import wintypes
    api = ctypes.WinDLL('kernel32', use_last_error=True)
    api.BeginUpdateResourceW.argtypes = [wintypes.LPCWSTR,wintypes.BOOL]
    api.BeginUpdateResourceW.restype = wintypes.HANDLE
    api.UpdateResourceW.argtypes = [wintypes.HANDLE,ctypes.c_void_p,ctypes.c_void_p,wintypes.WORD,ctypes.c_void_p,wintypes.DWORD]
    api.UpdateResourceW.restype = wintypes.BOOL
    api.EndUpdateResourceW.argtypes = [wintypes.HANDLE,wintypes.BOOL]
    api.EndUpdateResourceW.restype = wintypes.BOOL
    api.LoadLibraryExW.argtypes = [wintypes.LPCWSTR,wintypes.HANDLE,wintypes.DWORD]
    api.LoadLibraryExW.restype = wintypes.HANDLE
    api.FreeLibrary.argtypes = [wintypes.HANDLE]
    names_callback = ctypes.WINFUNCTYPE(wintypes.BOOL,wintypes.HANDLE,ctypes.c_void_p,ctypes.c_void_p,ctypes.c_ssize_t)
    languages_callback = ctypes.WINFUNCTYPE(wintypes.BOOL,wintypes.HANDLE,ctypes.c_void_p,ctypes.c_void_p,wintypes.WORD,ctypes.c_ssize_t)
    api.EnumResourceNamesW.argtypes = [wintypes.HANDLE,ctypes.c_void_p,names_callback,ctypes.c_ssize_t]
    api.EnumResourceLanguagesW.argtypes = [wintypes.HANDLE,ctypes.c_void_p,ctypes.c_void_p,languages_callback,ctypes.c_ssize_t]
    groups = []
    @names_callback
    def read_name(module, kind, name, context):
        stored_name = name if name <= 65535 else ctypes.wstring_at(name)
        @languages_callback
        def read_language(module, kind, name, language, context):
            groups.append((stored_name,language))
            return True
        api.EnumResourceLanguagesW(module,14,name,read_language,0)
        return True
    module = api.LoadLibraryExW(str(executable),None,2)
    if not module: raise ctypes.WinError(ctypes.get_last_error())
    try: api.EnumResourceNamesW(module,14,read_name,0)
    finally: api.FreeLibrary(module)
    if not groups: groups = [(1,0x409)]
    ico = (ART/'generated/windows.ico').read_bytes()
    count = struct.unpack_from('<H',ico,4)[0]
    handle = api.BeginUpdateResourceW(str(executable),False)
    if not handle: raise ctypes.WinError(ctypes.get_last_error())
    try:
        group = ico[:6]
        for index in range(count):
            entry = ico[6+index*16:22+index*16]
            size, offset = struct.unpack_from('<II',entry,8)
            payload = ico[offset:offset+size]
            for language in set(language for name,language in groups):
                if not api.UpdateResourceW(handle,3,index+1,language,payload,len(payload)):
                    raise ctypes.WinError(ctypes.get_last_error())
            group += entry[:12]+struct.pack('<H',index+1)
        for name,language in groups:
            resource_name = name if isinstance(name,int) else ctypes.cast(ctypes.c_wchar_p(name),ctypes.c_void_p)
            if not api.UpdateResourceW(handle,14,resource_name,language,group,len(group)):
                raise ctypes.WinError(ctypes.get_last_error())
        info = version_resource()
        if not api.UpdateResourceW(handle,16,1,0x409,info,len(info)):
            raise ctypes.WinError(ctypes.get_last_error())
    except Exception:
        api.EndUpdateResourceW(handle,True)
        raise
    if not api.EndUpdateResourceW(handle,False): raise ctypes.WinError(ctypes.get_last_error())


def finish_vita(path, display_title=None, short_title=None, runtime=None):
    """Set the exact display title without passing a colon to the exporter filename.

    `runtime` (tools/vita_runtime.load()) replaces the template's stock eboot.bin with the
    project runtime (bigger shader-compiler heap, ENet) and records it in enet_runtime.json."""
    import json
    artwork = vita_artwork()
    with zipfile.ZipFile(path) as source:
        entries = [(info, source.read(info.filename)) for info in source.infolist()]
    result = []
    for info, data in entries:
        if runtime and info.filename == 'eboot.bin':
            data = runtime['eboot']
        if info.filename in artwork:
            data = artwork[info.filename]
        if info.filename == 'sce_sys/param.sfo':
            data = bytearray(data)
            magic, version, keys, values, count = struct.unpack_from('<5I', data)
            if magic != 0x46535000:
                raise ValueError('Invalid Vita SFO')
            for index in range(count):
                offset = 20 + index * 16
                key, fmt, length, capacity, value = struct.unpack_from('<HHIII', data, offset)
                name = bytes(data[keys + key:]).split(b'\0', 1)[0]
                if name in (b'TITLE', b'STITLE'):
                    title = ((display_title or TITLE) if name == b'TITLE' else (short_title or 'Heroes Renewed')).encode() + b'\0'
                    if len(title) > capacity:
                        raise ValueError('Vita SFO title capacity too small')
                    data[values + value:values + value + capacity] = title.ljust(capacity, b'\0')
                    struct.pack_into('<I', data, offset + 4, len(title))
            data = bytes(data)
        result.append((info, data))
    temporary = path.with_suffix('.branding.tmp')
    with zipfile.ZipFile(temporary, 'w') as output:
        for info, data in result:
            output.writestr(info, data)
        for name, data in artwork.items():
            if not any(info.filename == name for info, _ in result):
                output.writestr(name,data)
        if runtime and not any(info.filename == 'enet_runtime.json' for info, _ in result):
            output.writestr('enet_runtime.json', json.dumps(runtime['metadata'], indent=2))
    with zipfile.ZipFile(temporary) as output:
        validate_vita_assets(output)
    temporary.replace(path)


if __name__ == '__main__':
    prepare()
