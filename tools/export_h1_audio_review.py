"""Export auditable MOH Heroes 1 audio cue candidates for review.

Resolves globalalias.txt CRCs through bounded 48-byte UBER descriptors and
writes the referenced VAG samples under research/audio_h1_review. It never
changes runtime assets/audio files.
"""
from pathlib import Path
import argparse
import hashlib
import json
import re
import struct
import sys
import wave

VAG_COEFF = ((0.0, 0.0), (60.0 / 64.0, 0.0),
             (115.0 / 64.0, -52.0 / 64.0), (98.0 / 64.0, -55.0 / 64.0),
             (122.0 / 64.0, -60.0 / 64.0))
UBER_HEADER = 0x20
UBER_RECORD_SIZE = 48
UBER_SAMPLE_INDEX = 16
UBER_ALIAS_HASH = 24
VAG_START = 0x2C30
ASSUMED_RATE = 22050


def read_aliases(path):
    aliases = []
    for line_number, line in enumerate(path.read_text(encoding='utf-8', errors='replace').splitlines(), 1):
        match = re.match(r'^\s*(.*?)\s+([0-9A-Fa-f]{6,8})\s*$', line)
        if match:
            aliases.append({'alias': match.group(1), 'hash': int(match.group(2), 16),
                            'line': line_number})
    return aliases


def parse_uber(path):
    data = path.read_bytes()
    if data[:4] != b'UBER' or len(data) < UBER_HEADER:
        raise ValueError(f'{path} is not a supported UBER descriptor table')
    count, record_size = struct.unpack_from('<II', data, 0x14)
    if record_size != UBER_RECORD_SIZE or count > 100000:
        raise ValueError(f'Unsupported UBER layout: count={count}, record_size={record_size}')
    end = UBER_HEADER + count * record_size
    if end > len(data):
        raise ValueError('UBER descriptor table exceeds file bounds')
    by_hash = {}
    for index in range(count):
        start = UBER_HEADER + index * record_size
        alias_hash = struct.unpack_from('<I', data, start + UBER_ALIAS_HASH)[0]
        sample_index = struct.unpack_from('<I', data, start + UBER_SAMPLE_INDEX)[0]
        if alias_hash:
            by_hash.setdefault(alias_hash, []).append({
                'descriptor_index': index,
                'sample_index': sample_index,
                'descriptor_offset': start,
            })
    return data, count, record_size, by_hash


def scan_vag_samples(bank, start):
    """Find terminated VAG blocks using PSP frame end flags, bounded to bank."""
    if start < 0 or start >= len(bank) or start % 16:
        raise ValueError(f'Invalid VAG stream start {start:#x}')
    samples, sample_start, pos = [], start, start
    while pos + 16 <= len(bank):
        frame = bank[pos:pos + 16]
        flags = frame[1]
        if flags in (1, 3, 7):
            end = pos + 16
            while end + 16 <= len(bank) and bank[end:end + 16] == bytes(16):
                end += 16
            if end > sample_start:
                samples.append((sample_start, end))
            sample_start = end
            pos = end
        else:
            pos += 16
    if sample_start < len(bank):
        samples.append((sample_start, len(bank)))
    return samples


def decode_vag(payload):
    if not payload or len(payload) % 16:
        raise ValueError('VAG range must contain complete 16-byte frames')
    pcm = []
    hist1 = hist2 = 0.0
    for offset in range(0, len(payload), 16):
        frame = payload[offset:offset + 16]
        shift, predictor = frame[0] & 15, frame[0] >> 4
        if shift > 12 or predictor >= len(VAG_COEFF):
            raise ValueError(f'Invalid VAG frame header {frame[0]:02x} at {offset:#x}')
        c1, c2 = VAG_COEFF[predictor]
        for byte in frame[2:]:
            for nibble in (byte & 15, byte >> 4):
                if nibble >= 8:
                    nibble -= 16
                value = (nibble << 12) / float(1 << shift) + hist1 * c1 + hist2 * c2
                hist2, hist1 = hist1, value
                pcm.append(max(-32768, min(32767, int(round(value)))))
        if frame[1] in (1, 3, 7):
            break
    return pcm


def write_wav(path, pcm):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), 'wb') as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(ASSUMED_RATE)
        out.writeframes(struct.pack(f'<{len(pcm)}h', *pcm))


def export(source, output):
    source, output = source.resolve(), output.resolve()
    if not source.is_dir():
        raise ValueError(f'Source directory does not exist: {source}')
    if output == source or source in output.parents or output in source.parents:
        raise ValueError('Output and source must be separate directory trees')
    aliases_path = source / 'data' / 'globalalias.txt'
    uber_path = source / 'data' / '1' / '1_101' / 'sound' / 'audio.ubr'
    bank_path = source / 'data' / '1' / '1_101' / 'sound' / 'scr.abk'
    aliases = read_aliases(aliases_path)
    uber, count, record_size, by_hash = parse_uber(uber_path)
    bank = bank_path.read_bytes()
    sample_ranges = scan_vag_samples(bank, VAG_START)
    source_hashes = {str(p.relative_to(source).as_posix()): hashlib.sha256(p.read_bytes()).hexdigest()
                     for p in (aliases_path, uber_path, bank_path)}
    output.mkdir(parents=True, exist_ok=True)
    matched, unmatched, invalid = [], [], []
    unique = {}
    for entry in aliases:
        descriptors = by_hash.get(entry['hash'], [])
        # Category/bus aliases can hash-match in other fields; only the hash
        # at record byte 24 is a cue alias in this UBER layout.
        descriptors = [d for d in descriptors if struct.unpack_from('<I', uber,
                       UBER_HEADER + d['descriptor_index'] * record_size + UBER_ALIAS_HASH)[0] == entry['hash']]
        if not descriptors:
            unmatched.append({'alias': entry['alias'], 'hash': f"{entry['hash']:08X}", 'line': entry['line']})
            continue
        for descriptor in descriptors:
            index = descriptor['sample_index']
            if index >= len(sample_ranges):
                invalid.append({'alias': entry['alias'], 'descriptor_index': descriptor['descriptor_index'],
                                'sample_index': index, 'reason': 'sample index exceeds detected VAG sample count'})
                continue
            start, end = sample_ranges[index]
            if index not in unique:
                try:
                    pcm = decode_vag(bank[start:end])
                    if not pcm:
                        raise ValueError('empty decoded sample')
                    filename = f'sample_{index:04d}.wav'
                    write_wav(output / 'samples' / filename, pcm)
                    unique[index] = {'path': f'samples/{filename}', 'source_start': start,
                                    'source_end': end, 'decoded_samples': len(pcm),
                                    'duration_seconds': round(len(pcm) / ASSUMED_RATE, 6),
                                    'pcm_sha256': hashlib.sha256(struct.pack(f'<{len(pcm)}h', *pcm)).hexdigest()}
                except (ValueError, struct.error) as error:
                    invalid.append({'alias': entry['alias'], 'descriptor_index': descriptor['descriptor_index'],
                                    'sample_index': index, 'reason': str(error)})
                    continue
            matched.append({'alias': entry['alias'], 'alias_hash': f"{entry['hash']:08X}",
                            'alias_line': entry['line'], 'descriptor_index': descriptor['descriptor_index'],
                            'descriptor_offset': descriptor['descriptor_offset'], 'sample_index': index,
                            **unique[index]})
    catalog = {
        'title': 'MOH Heroes 1 cue review candidates',
        'source': 'Read-only extracted PSP data; candidates are not runtime assets.',
        'source_hashes_sha256': source_hashes,
        'format': {'container': 'UBER 48-byte descriptors + raw BNKl/VAG stream',
                   'codec': 'Sony VAG ADPCM', 'sample_rate_hz': ASSUMED_RATE,
                   'sample_rate_status': 'Assumed from existing project export; confirm against PSP playback.'},
        'descriptor_layout': {'header_offset': UBER_HEADER, 'record_size': record_size,
                              'record_count': count, 'alias_hash_offset': UBER_ALIAS_HASH,
                              'sample_index_offset': UBER_SAMPLE_INDEX},
        'bank_stream_start': VAG_START, 'detected_sample_count': len(sample_ranges),
        'matched_alias_count': len(matched), 'unique_sample_count': len(unique),
        'matched_aliases': matched, 'unmatched_aliases': unmatched, 'invalid': invalid,
    }
    (output / 'catalog.json').write_text(json.dumps(catalog, indent=2), encoding='utf-8')
    (output / 'README.md').write_text(
        '# MOH Heroes 1 audio review candidates\n\n'
        'These files are isolated review exports. They do not replace or feed the game runtime. '
        'Open `catalog.json` to map each original alias/hash to its descriptor, bank sample index, '
        'source byte range, and decoded WAV. Repeated aliases can share one sample file. The current '
        'extractor assumes 22,050 Hz; compare the WAVs to PPSSPP/original PSP before adopting them. '
        'Unmatched aliases are preserved in the catalog.\n', encoding='utf-8')
    return catalog


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR'))
    parser.add_argument('--output', type=Path, default=Path(__file__).resolve().parents[1] / 'research' / 'audio_h1_review')
    args = parser.parse_args()
    catalog = export(args.source, args.output)
    print(f"Matched {catalog['matched_alias_count']} aliases to {catalog['unique_sample_count']} unique samples; "
          f"{len(catalog['unmatched_aliases'])} unmatched, {len(catalog['invalid'])} invalid.")

if __name__ == '__main__':
    main()

