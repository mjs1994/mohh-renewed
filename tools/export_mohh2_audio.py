"""Extract bounded PSP VAG samples from MOH Heroes 2 ABKC/BNKl banks.

This exporter reads the extracted Heroes 2 USRDIR and writes only into an
explicitly separate output tree. Each WAV keeps bank, event, codec, rate,
sample-count, source-range, and SHA-256 provenance in catalog.json.
"""
from pathlib import Path
import argparse
import hashlib
import json
import struct
import wave

VAG_COEFF = ((0.0, 0.0), (60.0 / 64.0, 0.0),
             (115.0 / 64.0, -52.0 / 64.0),
             (98.0 / 64.0, -55.0 / 64.0),
             (122.0 / 64.0, -60.0 / 64.0))
ABKC_BANK_OFFSET = 0x20
ABKC_BANK_SIZE = 0x24
BNK_OFFSETS = 0x14
PT_MAGIC = b'PT\x0a\x00'  # PSP platform table


def decode_vag_payload(payload, expected_samples):
    """Decode exactly the bounded VAG range; PT supplies the true sample count."""
    if len(payload) % 16:
        raise ValueError('VAG range is not a whole number of 16-byte frames')
    pcm = []
    history_1 = history_2 = 0.0
    for offset in range(0, len(payload), 16):
        block = payload[offset:offset + 16]
        shift, predictor = block[0] & 15, block[0] >> 4
        if predictor >= len(VAG_COEFF) or shift > 12:
            raise ValueError(f'Unsupported VAG frame header {block[0]:02x} at {offset:#x}')
        c1, c2 = VAG_COEFF[predictor]
        for byte in block[2:]:
            for nibble in (byte & 15, byte >> 4):
                if nibble >= 8:
                    nibble -= 16
                residual = (nibble << 12) / float(1 << shift)
                value = residual + history_1 * c1 + history_2 * c2
                history_2, history_1 = history_1, value
                pcm.append(max(-32768, min(32767, int(round(value)))))
    if not 0 < expected_samples <= len(pcm):
        raise ValueError(f'PT sample count {expected_samples} exceeds decoded frames {len(pcm)}')
    return pcm[:expected_samples]


def parse_pt(bank, offset, header_size):
    """Parse one PT platform record's one-byte tag/length/value stream."""
    if bank[offset:offset + 4] != PT_MAGIC:
        raise ValueError('Bad PSP PT marker')
    cursor = offset + 4
    fields = {}
    terminated = False
    while cursor < header_size:
        tag = bank[cursor]
        cursor += 1
        if tag == 0xff:
            terminated = True
            break
        if tag == 0xfd:  # EA control separator; it has no length or value.
            continue
        if cursor >= header_size:
            break
        length = bank[cursor]
        cursor += 1
        if cursor + length > header_size:
            break
        fields[tag] = int.from_bytes(bank[cursor:cursor + length], 'big')
        cursor += length
    if not terminated:
        raise ValueError('PT tag stream has no end marker')
    return fields


def read_samples(source_file):
    raw = source_file.read_bytes()
    if raw[:4] != b'ABKC' or len(raw) < 0x28:
        raise ValueError('Not a supported ABKC bank')
    bank_offset, bank_size = struct.unpack_from('<2I', raw, ABKC_BANK_OFFSET)
    if not 0 < bank_offset < len(raw) or bank_size < 0x20 or bank_offset + bank_size > len(raw):
        raise ValueError('ABKC sample-bank range exceeds source')
    bank = raw[bank_offset:bank_offset + bank_size]
    if bank[:4] != b'BNKl':
        raise ValueError('ABKC does not wrap a BNKl bank')
    version, table_count = struct.unpack_from('<HH', bank, 4)
    header_size, declared_data_size = struct.unpack_from('<2I', bank, 8)
    if version != 5 or table_count > 100000 or header_size < BNK_OFFSETS + table_count * 4 or header_size > len(bank):
        raise ValueError('Invalid BNKl header or offset table')
    offsets = [struct.unpack_from('<I', bank, BNK_OFFSETS + i * 4)[0] for i in range(table_count)]
    if any(offset >= header_size for offset in offsets) or offsets != sorted(offsets):
        raise ValueError('Invalid BNKl metadata offsets')
    entries = []
    cursor = 0
    while True:
        cursor = bank.find(PT_MAGIC, cursor, header_size)
        if cursor < 0:
            break
        entry_offset = cursor
        cursor += len(PT_MAGIC)
        try:
            fields = parse_pt(bank, entry_offset, header_size)
            data_start, data_end = fields.get(0x88), fields.get(0x89)
            sample_count = fields.get(0x85)
            sample_rate = fields.get(0x84, 22050)
            codec = fields.get(0x82)
            if data_start is None or data_end is None:
                entries.append({'pt_offset': entry_offset, 'event_code': fields.get(0x06),
                                'error': 'PT record has no explicit bounded sample range'})
                continue
            if codec != 2:
                raise ValueError(f'Unsupported PSP audio codec {codec!r}')
            if not header_size <= data_start < data_end <= len(bank):
                raise ValueError('PT sample range is outside its BNKl bank')
            if not 4000 <= sample_rate <= 96000 or not sample_count:
                raise ValueError('Invalid PT sample rate/count')
            payload = bank[data_start:data_end]
            pcm = decode_vag_payload(payload, sample_count)
            entries.append({
                'event_code': fields.get(0x06),
                'rate': sample_rate,
                'sample_count': sample_count,
                'data_start': data_start,
                'data_end': data_end,
                'codec': codec,
                'pt_offset': entry_offset,
                'loop_start': fields.get(0x86),
                'loop_end': fields.get(0x87),
                'pcm': pcm,
                'pcm_sha256': hashlib.sha256(struct.pack(f'<{len(pcm)}h', *pcm)).hexdigest(),
            })
        except (ValueError, struct.error) as error:
            entries.append({'pt_offset': entry_offset, 'error': str(error)})
    return raw, bank_offset, bank_size, table_count, header_size, declared_data_size, entries


def write_wav(path, pcm, rate):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), 'wb') as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(rate)
        out.writeframes(struct.pack(f'<{len(pcm)}h', *pcm))


def extract(source, output):
    source = source.resolve()
    output = output.resolve()
    if not source.is_dir():
        raise ValueError(f'Source directory not found: {source}')
    if output == source or source in output.parents or output in source.parents:
        raise ValueError('Source and output must be separate directory trees')
    output.mkdir(parents=True, exist_ok=True)
    manifest = []
    errors = []
    written = {}
    for path in sorted(source.rglob('*.abk')):
        relative = path.relative_to(source).as_posix()
        try:
            raw, bank_offset, bank_size, table_count, header_size, declared_size, entries = read_samples(path)
        except (OSError, ValueError, struct.error) as error:
            errors.append({'source': relative, 'error': str(error)})
            continue
        bank_id = Path(relative).with_suffix('').as_posix().replace('/', '__')
        source_hash = hashlib.sha256(raw).hexdigest()
        for entry in entries:
            if 'error' in entry:
                errors.append({'source': relative, 'pt_offset': entry['pt_offset'], 'error': entry['error']})
                continue
            filename = f"{bank_id}__event_{entry['event_code'] if entry['event_code'] is not None else 'na'}__{entry['data_start']:06x}.wav"
            wav_path = output / filename
            if filename not in written:
                write_wav(wav_path, entry.pop('pcm'), entry['rate'])
                written[filename] = len(manifest)
            else:
                entry.pop('pcm')
                manifest[written[filename]].setdefault('duplicate_pt_offsets', []).append(entry['pt_offset'])
                continue
            manifest.append({
                'name': filename[:-4],
                'path': filename,
                'source': relative,
                'source_sha256': source_hash,
                'abkc_bank_offset': bank_offset,
                'abkc_bank_size': bank_size,
                'bnkl_version': 5,
                'bnkl_table_entries': table_count,
                'bnkl_header_size': header_size,
                'bnkl_declared_data_size': declared_size,
                **entry,
                'duration_seconds': round(entry['sample_count'] / entry['rate'], 6),
            })
    (output / 'catalog.json').write_text(json.dumps(manifest, indent=2), encoding='utf8')
    (output / 'errors.json').write_text(json.dumps(errors, indent=2), encoding='utf8')
    return manifest, errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=Path(r'D:\Emulation\PSP\MOH_HEROES_2\PSP_GAME\USRDIR\data\audio'))
    parser.add_argument('--output', type=Path, default=Path(__file__).resolve().parents[1] / 'assets' / 'mohh2' / 'audio')
    args = parser.parse_args()
    manifest, errors = extract(args.source, args.output)
    print(f'Extracted {len(manifest)} PSP VAG samples; {len(errors)} unsupported or malformed records.')
    if errors:
        print(json.dumps(errors[:12], indent=2))


if __name__ == '__main__':
    main()
