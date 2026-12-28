"""Bounded extractor for the Burger resource archives in MOH Heroes PSP."""
from pathlib import Path, PurePosixPath
import argparse
import hashlib
import json
import struct


def lzss(data, expected):
    out = bytearray()
    pos = 0
    while len(out) < expected:
        if pos >= len(data):
            raise ValueError('Missing LZSS flags')
        flags = data[pos]
        pos += 1
        for bit in range(8):
            if len(out) == expected:
                break
            if flags & (1 << bit):
                if pos >= len(data):
                    raise ValueError('Truncated literal')
                out.append(data[pos])
                pos += 1
            else:
                if pos + 2 > len(data):
                    raise ValueError('Truncated copy command')
                low, high = data[pos:pos + 2]
                pos += 2
                length = (high >> 4) + 3
                distance = 4096 - (low | ((high & 15) << 8))
                if not 0 < distance <= len(out) or len(out) + length > expected:
                    raise ValueError('LZSS copy exceeds bounds')
                for _ in range(length):
                    out.append(out[-distance])
    if pos != len(data):
        raise ValueError(f'Unconsumed compressed bytes: {len(data) - pos}')
    return bytes(out)


def rle(data, expected):
    out=bytearray();pos=0
    while pos<len(data):
        control=data[pos];pos+=1
        if control<128:
            count=control+1
            if pos+count>len(data):raise ValueError('Truncated RLE literal')
            out.extend(data[pos:pos+count]);pos+=count
        else:
            # Burger's PackBits variant treats 0x80 as a 129-byte run.
            count=257-control
            if pos>=len(data):raise ValueError('Truncated RLE run')
            out.extend(bytes([data[pos]])*count);pos+=1
        if len(out)>expected:raise ValueError('RLE output exceeds declared size')
    if len(out)!=expected:raise ValueError('RLE output size mismatch')
    return bytes(out)


def extract(source, output):
    data = source.read_bytes()
    if data[:4] != b'BRGR' or data[12:24] != b'LZSSRLE NONE':
        raise ValueError('Unexpected archive header')
    groups, header_size = struct.unpack_from('<2I', data, 4)
    pos = 24
    records = []
    for _ in range(groups):
        base, count = struct.unpack_from('<2I', data, pos)
        pos += 8
        for index in range(count):
            offset, size, flags, stored_size = struct.unpack_from('<4I', data, pos)
            pos += 16
            name_offset = 24 + (flags & 0x7FFFF)
            end = data.index(b'\0', name_offset, 24 + header_size)
            original_name = data[name_offset:end].decode('ascii')
            normalized = original_name.replace('\\', '/')
            marker = normalized.lower().index('/data/')
            relative = PurePosixPath(normalized[marker + 1:])
            target = output.joinpath(*relative.parts).resolve()
            if not target.is_relative_to(output.resolve()) or '..' in relative.parts:
                raise ValueError('Unsafe resource path')
            if offset < 24 + header_size or offset + stored_size > len(data):
                raise ValueError('Resource exceeds archive')
            codec = (flags >> 19) & 3
            compressed = data[offset:offset + stored_size]
            if codec == 1:
                payload = lzss(compressed, size)
            elif codec == 2:
                payload = rle(compressed, size)
            elif codec == 0:
                payload = compressed
                if len(payload) != size:
                    raise ValueError('Raw resource size mismatch')
            else:
                raise ValueError(f'Unsupported codec {codec}')
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(payload)
            records.append({'resource_id': base + index, 'name': original_name, 'file': str(target.relative_to(output)), 'bytes': len(payload), 'sha256': hashlib.sha256(payload).hexdigest()})
    output.mkdir(parents=True, exist_ok=True)
    (output / 'manifest.json').write_text(json.dumps(records, indent=2))
    return records


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    print('Extracted', len(extract(args.source, args.output)), 'resources')
