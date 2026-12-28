"""Read-only source inspection/extraction for MOH Heroes PSP assets.

Writes only to an explicitly separate output directory. Uses Python stdlib.
The BIG and animation-bank layouts are validated against the supplied game files.
Model/animation conversion is deliberately separate from container extraction.
"""
from pathlib import Path, PurePosixPath
import argparse
import collections
import hashlib
import json
import re
import struct


def u32(data, offset):
    return struct.unpack_from('<I', data, offset)[0]


def refpack(data):
    """Decode a RefPack stream, validating every source/output bound."""
    if len(data) < 5 or data[1] != 0xFB or data[0] not in (0x10, 0x90):
        return data, False
    size_len = 4 if data[0] & 0x80 else 3
    expected = int.from_bytes(data[2:2 + size_len], 'big')
    if expected > 128 * 1024 * 1024:
        raise ValueError('RefPack output exceeds research limit')
    pos = 2 + size_len
    out = bytearray()
    while True:
        if pos >= len(data):
            raise ValueError('RefPack missing end marker')
        t = data[pos]
        pos += 1
        distance = length = 0
        if t < 0x80:
            if pos + 1 > len(data):
                raise ValueError('Truncated RefPack short command')
            b = data[pos]
            pos += 1
            literals = t & 3
            length = ((t & 0x1C) >> 2) + 3
            distance = ((t & 0x60) << 3) + b + 1
        elif t < 0xC0:
            if pos + 2 > len(data):
                raise ValueError('Truncated RefPack medium command')
            b, c = data[pos:pos + 2]
            pos += 2
            literals = b >> 6
            length = (t & 0x3F) + 4
            distance = ((b & 0x3F) << 8) + c + 1
        elif t < 0xE0:
            if pos + 3 > len(data):
                raise ValueError('Truncated RefPack long command')
            b, c, d = data[pos:pos + 3]
            pos += 3
            literals = t & 3
            length = ((t & 0x0C) << 6) + d + 5
            distance = ((t & 0x10) << 12) + (b << 8) + c + 1
        elif t < 0xFC:
            literals = ((t & 0x1F) << 2) + 4
        else:
            literals = t & 3
        if pos + literals > len(data) or len(out) + literals + length > expected:
            raise ValueError('RefPack command exceeds declared bounds')
        out.extend(data[pos:pos + literals])
        pos += literals
        if length:
            if not 0 < distance <= len(out):
                raise ValueError('RefPack invalid back-reference')
            for _ in range(length):
                out.append(out[-distance])
        if t >= 0xFC:
            break
    if len(out) != expected:
        raise ValueError(f'RefPack size mismatch {len(out)} != {expected}')
    return bytes(out), True


def big_members(data):
    if data[:4] not in (b'BIGF', b'BIG4'):
        raise ValueError('Not a BIGF/BIG4 container')
    count, directory_end = struct.unpack_from('>II', data, 8)
    if count > 100000 or not 16 <= directory_end <= len(data):
        raise ValueError('Invalid BIG directory')
    pos = 16
    records = []
    for _ in range(count):
        offset, size = struct.unpack_from('>II', data, pos)
        pos += 8
        end = data.index(b'\0', pos, directory_end)
        name = data[pos:end].decode('ascii')
        pos = end + 1
        if offset < directory_end or offset + size > len(data):
            raise ValueError(f'Invalid BIG member bounds: {name}')
        records.append((name, offset, size))
    return records


def safe_target(root, name):
    normalized = PurePosixPath(name.replace('\\', '/'))
    if normalized.is_absolute() or '..' in normalized.parts or ':' in name:
        raise ValueError(f'Unsafe member path: {name}')
    target = root.joinpath(*normalized.parts).resolve()
    if not target.is_relative_to(root.resolve()):
        raise ValueError('Member escaped output directory')
    return target


def elf_summary(data):
    if data[:7] != b'\x7fELF\x01\x01\x01':
        return None
    h = struct.unpack_from('<16sHHIIIIIHHHHHH', data)
    shoff, shentsize, shnum, shstrndx = h[6], h[11], h[12], h[13]
    if shentsize != 40 or shoff + shnum * 40 > len(data):
        return {'error': 'Unsupported or invalid ELF sections'}
    sections = [struct.unpack_from('<10I', data, shoff + i * 40) for i in range(shnum)]
    if shstrndx >= len(sections):
        return {'error': 'Invalid ELF section-name table'}
    s = sections[shstrndx]
    strings = data[s[4]:s[4] + s[5]]
    result = []
    for s in sections:
        name = strings[s[0]:].split(b'\0', 1)[0].decode('ascii', 'replace')
        result.append({'name': name, 'type': s[1], 'address': s[3], 'offset': s[4], 'size': s[5], 'link': s[6], 'info': s[7], 'entry_size': s[9]})
    return {'machine': h[2], 'type': h[1], 'sections': result}


def extract_archives(source, output):
    manifest = []
    for archive in sorted(source.rglob('*')):
        if not archive.is_file() or archive.suffix.lower() not in ('.big', '.viv'):
            continue
        data = archive.read_bytes()
        entry = {'archive': str(archive.relative_to(source)), 'members': []}
        try:
            for name, offset, size in big_members(data):
                payload, compressed = refpack(data[offset:offset + size])
                target = safe_target(output / 'archives' / archive.relative_to(source), name)
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(payload)
                info = {'name': name, 'stored_size': size, 'decoded_size': len(payload), 'refpack': compressed, 'sha256': hashlib.sha256(payload).hexdigest(), 'output': str(target.relative_to(output))}
                elf = elf_summary(payload)
                if elf:
                    info['elf'] = elf
                entry['members'].append(info)
        except (ValueError, IndexError, struct.error) as error:
            entry['error'] = str(error)
        manifest.append(entry)
    (output / 'archive_manifest.json').write_text(json.dumps(manifest, indent=2), encoding='utf8')
    return manifest


def extract_animation_bank(bank, output):
    data = bank.read_bytes()
    count = u32(data, 8)
    table_end = 12 + count * 8
    if count > 100000 or table_end > len(data):
        raise ValueError('Invalid animation bank count')
    records = [struct.unpack_from('<II', data, 12 + i * 8) for i in range(count)]
    if records[0][1] != table_end or any(not table_end <= offset < len(data) for _, offset in records):
        raise ValueError('Animation offsets not validated')
    if [o for _, o in records] != sorted(o for _, o in records):
        raise ValueError('Animation offsets not sorted')
    names = {}
    for name, crc in re.findall(r'^([^\s=]+)\s*=\s*0x([0-9a-fA-F]+)', bank.with_name('animcrc.txt').read_text(), re.M):
        names.setdefault(int(crc, 16), []).append(name)
    output.mkdir(parents=True, exist_ok=True)
    manifest = []
    for i, (crc, offset) in enumerate(records):
        end = records[i + 1][1] if i + 1 < count else len(data)
        matching = sorted(set(names.get(crc, [])))
        label = re.sub(r'[^a-zA-Z0-9_.-]', '_', matching[0]) if matching else f'{crc:08x}'
        target = output / f'{i:04d}_{label}.animraw'
        target.write_bytes(data[offset:end])
        manifest.append({'index': i, 'crc': f'{crc:08x}', 'names': matching, 'offset': offset, 'size': end - offset, 'file': target.name, 'header_hex': data[offset:offset + 24].hex(' ')})
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2), encoding='utf8')
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Extracted PSP_GAME/USRDIR')
    parser.add_argument('output', type=Path, help='Separate working directory')
    args = parser.parse_args()
    source, output = args.source.resolve(), args.output.resolve()
    if output.is_relative_to(source) or source.is_relative_to(output):
        parser.error('Source and output must be separate directory trees')
    output.mkdir(parents=True, exist_ok=True)
    inventory = [{'path': str(f.relative_to(source)), 'size': f.stat().st_size} for f in sorted(source.rglob('*')) if f.is_file()]
    (output / 'source_inventory.json').write_text(json.dumps(inventory, indent=2), encoding='utf8')
    archives = extract_archives(source, output)
    print('Archives:', len(archives), 'members:', sum(len(a['members']) for a in archives))
    print('Archive errors:', [(a['archive'], a['error']) for a in archives if 'error' in a])
    for relative in ('data/1/1_101/anim.bnk', 'data/2/2_115/anim.bnk'):
        records = extract_animation_bank(source / relative, output / 'animation_banks' / Path(relative).parent.name)
        print(relative, 'records:', len(records), 'named:', sum(bool(r['names']) for r in records))


if __name__ == '__main__':
    main()
