"""Recover bank-qualified H1 cues using BNKl relative patch pointers.

Original files are read only. Unlike the historical VAG scan ordinal, a UBER
sample index identifies a BNKl patch, including embedded RIFF/ATRAC streams.
"""
from pathlib import Path
import hashlib
import json
import math
import struct
import subprocess
import sys
import wave

from export_h1_audio_review import read_aliases, parse_uber, decode_vag

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path('D:/Emulation/PSP/MOH_HEROES/PSP_GAME/USRDIR')
OUT = ROOT / 'assets/audio/recovered'


def patch(data, index):
    count = struct.unpack_from('<H', data, 6)[0]
    if data[:4] != b'BNKl' or not 0 <= index < count:
        raise ValueError('Invalid BNKl patch index')
    # Every offset is relative to its OWN table entry, not the table start.
    entry = 20 + index * 4
    at = entry + struct.unpack_from('<I', data, entry)[0]
    if data[at:at + 4] != b'PT\x0a\x00':
        raise ValueError(f'Invalid PT header at {at:#x}')
    fields = {}
    pos = at + 4
    while data[pos] != 255:
        tag = data[pos]
        pos += 1
        if tag == 253:  # platform section separator
            continue
        size = data[pos]
        pos += 1
        if size > 4 or pos + size > len(data):
            raise ValueError('Unsupported patch field')
        fields[tag] = int.from_bytes(data[pos:pos + size], 'big')
        pos += size
    return at, fields


def recover(bank_path, index, name):
    data = bank_path.read_bytes()
    at, fields = patch(data, index)
    start = fields[0x88]
    if not 0 <= start < len(data):
        raise ValueError('Sample pointer outside bank')
    target = OUT / (name + '.wav')
    target.parent.mkdir(parents=True, exist_ok=True)
    codec = fields.get(0xA0)
    if data[start:start + 4] == b'RIFF':
        end = start + 8 + struct.unpack_from('<I', data, start + 4)[0]
        if end > len(data):
            raise ValueError('RIFF exceeds bank')
        raw = ROOT / 'research/audio_descriptor_review' / (name + '.atrac.wav')
        raw.parent.mkdir(parents=True, exist_ok=True)
        raw.write_bytes(data[start:end])
        subprocess.run(['ffmpeg', '-v', 'error', '-i', str(raw), '-c:a', 'pcm_s16le', '-y', str(target)], check=True)
    elif codec == 5:
        count = fields[0x85]
        end = start + ((count + 27) // 28) * 16
        if end > len(data):
            raise ValueError('VAG exceeds bank')
        pcm = decode_vag(data[start:end])[:count]
        channels = fields.get(0x82, 1)
        if channels == 2:
            right_start = fields[0x89]
            right_end = right_start + ((count + 27) // 28) * 16
            if right_end > len(data):
                raise ValueError('Right channel exceeds bank')
            right = decode_vag(data[right_start:right_end])[:count]
            if len(right) != len(pcm):
                raise ValueError('Stereo channel lengths differ')
            pcm = [sample for pair in zip(pcm, right) for sample in pair]
            end = max(end, right_end)
        with wave.open(str(target), 'wb') as output:
            output.setparams((channels, 2, fields.get(0x84, 22050), 0, 'NONE', 'not compressed'))
            output.writeframes(struct.pack('<%dh' % len(pcm), *pcm))
    else:
        raise ValueError(f'Unsupported codec {codec}')
    with wave.open(str(target), 'rb') as output:
        rate, frames, channels = output.getframerate(), output.getnframes(), output.getnchannels()
    return dict(path='res://' + target.relative_to(ROOT).as_posix(), patch=index,
                patch_offset=at, fields={hex(k): v for k, v in fields.items()},
                source=str(bank_path), source_sha256=hashlib.sha256(data).hexdigest(),
                source_range=[start, end], sample_rate=rate, frames=frames,
                channels=channels, duration=frames / rate,
                output_sha256=hashlib.sha256(target.read_bytes()).hexdigest())


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    aliases = read_aliases(SOURCE / 'data/globalalias.txt')
    uber_source = SOURCE / 'data/1/1_101/sound/audio.ubr'
    uber_data = uber_source.read_bytes()
    _, _, _, descriptors = parse_uber(uber_source)
    bank = SOURCE / 'data/1/1_101/sound/scr.abk'
    cues = {}
    failures = {}
    prefixes = ('WpnFire_PC_', 'WpnFire_NPC_', 'WpnReload_PC_', 'WpnDryFire_PC_', 'ProjType_Bullet',
                'WpnSwap_PC_', 'Mvmt_Crouch_', 'WhizBy_Generic', 'Wpn_PC_Scope_LP', 'ProjType_Helmet_',
                'explo_grenade', 'ProjType_Weapon_', 'PC_ProjType_Weapon_', 'Wpn_Grenade_Bounce_')
    for alias in aliases:
        name = alias['alias']
        if not name.startswith(prefixes):
            continue
        entries = descriptors.get(alias['hash'], [])
        if not entries:
            continue
        results = []
        for record in entries:
            index = record['sample_index']
            try:
                result = recover(bank, index, '1_101_%04d' % index)
                result['descriptor_offset'] = record['descriptor_offset']
                if not any(v['patch'] == index for v in results):
                    results.append(result)
            except (ValueError, KeyError) as error:
                failures[name + ':' + str(index)] = str(error)
        if results:
            if name.startswith('Wpn_Grenade_Bounce_'):
                event=[]
                for record in entries:
                    at=record['descriptor_offset'];low,high=struct.unpack_from('<HH',uber_data,at+6)
                    event.append(dict(group=uber_data[at+38],pitch_min=low/4096.0,pitch_max=high/4096.0,gain=(uber_data[at+41]+uber_data[at+42])/200.0,descriptor_offset=at))
                results[0]['event_descriptors']=event
            cues[name] = results
    alias = next(a for a in aliases if a['alias'] == 'EXT_Bridge')
    _, _, _, descriptors = parse_uber(SOURCE / 'data/1/1_205/sound/audio.ubr')
    ambient = recover(SOURCE / 'data/1/1_205/sound/scr.abk',
                      descriptors[alias['hash']][0]['sample_index'], 'holland_bridge_ambience')
    music_source = SOURCE / 'audio/fe_theme.wav'
    music_target = OUT / 'fe_theme.ogg'
    subprocess.run(['ffmpeg', '-v', 'error', '-i', str(music_source), '-c:a', 'libvorbis', '-q:a', '5', '-y', str(music_target)], check=True)
    music = dict(path='res://' + music_target.relative_to(ROOT).as_posix(), source=str(music_source),
                 source_sha256=hashlib.sha256(music_source.read_bytes()).hexdigest(),
                 output_sha256=hashlib.sha256(music_target.read_bytes()).hexdigest())
    (OUT / 'catalog.json').write_text(json.dumps(dict(format='BNKl relative PT pointers + UBER aliases',
            cues=cues, holland_ambience=ambient, menu_music=music, unsupported=failures), indent=2) + '\n')
    print('Recovered', len(cues), 'cues;', len(failures), 'unsupported;', 'Holland', ambient['duration'], 'seconds')


def recover_missing():
    """Add every cue the game still resolved through the old splitter, without touching cues already in the catalogue.

    The old splitter cut the bank at end flags (457 pieces) and used the UBER index as a position in that list. The bank has
    286 patches and the index names a patch, so footsteps, falls, impacts, drops and reload foley played unrelated sounds.
    """
    from export_h1_runtime_audio import EXTRA_ALIAS_BANKS
    catalog_path = OUT / 'catalog.json'
    catalog = json.loads(catalog_path.read_text(encoding='utf-8'))
    old_aliases = json.loads((ROOT / 'assets/audio/h1_aliases.json').read_text(encoding='utf-8'))['aliases']
    hashes = {a['alias']: a['hash'] for a in read_aliases(SOURCE / 'data/globalalias.txt')}
    tables, recovered, added, failures = {}, {}, [], {}
    for name in sorted(old_aliases):
        # EXT_ beds are exported per map; the MP40 loops were chosen by ear.
        if name in catalog['cues'] or name.startswith('EXT_') or name not in hashes:
            continue
        level, source_alias = EXTRA_ALIAS_BANKS.get(name, ('1_101', name))
        sound = SOURCE / 'data/1' / level / 'sound'
        if level not in tables:
            tables[level] = parse_uber(sound / 'audio.ubr')[3]
        entries = []
        for record in tables[level].get(hashes[source_alias], []):
            index = record['sample_index']
            if any(e['patch'] == index for e in entries):
                continue
            key = '%s_%04d' % (level, index)
            try:
                if key not in recovered:
                    recovered[key] = recover(sound / 'scr.abk', index, key)
                entries.append(dict(recovered[key], descriptor_offset=record['descriptor_offset']))
            except (ValueError, KeyError) as error:
                failures[name + ':' + str(index)] = str(error)
        if entries:
            catalog['cues'][name] = entries
            added.append(name)
    catalog.setdefault('unsupported', {}).update(failures)
    catalog_path.write_text(json.dumps(catalog, indent=2) + '\n', encoding='utf-8')
    print('Added', len(added), 'cues from', len(recovered), 'sounds;', len(failures), 'unsupported', list(failures.items())[:5])


def recover_ambience():
    """Write every H1 map's looping background bed (and positioned layers) from the patch its EXT_* cue really names.

    The beds are ATRAC3plus streams. ffmpeg keeps the encoder padding, so playback starts at the fact chunk's offset plus the
    decoder's 368-sample delay; with that, all 14 recordings end exactly on their loop end. Only the loop itself is written, so
    the runtime loops the whole file. Imported as IMA ADPCM: a quarter of the memory, cheap to decode on the Vita.
    """
    from export_h1_runtime_audio import MAP_AMBIENCE, MAP_AMBIENCE_LAYERS
    hashes = {a['alias']: a['hash'] for a in read_aliases(SOURCE / 'data/globalalias.txt')}
    root = ROOT / 'assets/audio/map_ambience'
    written = {}

    def cue(map_id, level, alias):
        sound = SOURCE / 'data/1' / level / 'sound'
        uber = (sound / 'audio.ubr').read_bytes()
        bank = (sound / 'scr.abk').read_bytes()
        record = parse_uber(sound / 'audio.ubr')[3][hashes[alias]][0]
        name = 'ambience_%s_%s' % (level, alias)
        info = recover(sound / 'scr.abk', record['sample_index'], name)
        temporary = OUT / (name + '.wav')
        with wave.open(str(temporary), 'rb') as source:
            channels, rate = source.getnchannels(), source.getframerate()
            pcm = source.readframes(source.getnframes())
        temporary.unlink()
        fields = {int(k, 16): v for k, v in info['fields'].items()}
        start, end = info['source_range']
        skip = 0
        if bank[start:start + 4] == b'RIFF':
            skip = struct.unpack_from('<I', bank, bank.index(b'fact', start, end) + 12)[0] + 368
        first, last = skip + fields.get(0x86, 0), skip + fields.get(0x87, fields[0x85] - 1) + 1
        if last * channels * 2 > len(pcm):
            raise ValueError('Loop end outside the recording: ' + alias)
        pcm = pcm[first * channels * 2:last * channels * 2]
        digest = hashlib.sha256(pcm).hexdigest()
        if digest not in written:  # several maps share one recording
            target = root / map_id / (alias + '.wav')
            target.parent.mkdir(parents=True, exist_ok=True)
            with wave.open(str(target), 'wb') as output:
                output.setparams((channels, 2, rate, 0, 'NONE', 'not compressed'))
                output.writeframes(pcm)
            settings = target.with_name(target.name + '.import')
            if settings.exists():
                settings.write_text(settings.read_text(encoding='utf-8').replace('compress/mode=0', 'compress/mode=1'), encoding='utf-8', newline='\n')
            written[digest] = 'res://' + target.relative_to(ROOT).as_posix()
        at = record['descriptor_offset']
        gain = (uber[at + 41] + uber[at + 42]) / 200.0
        frames = last - first
        return dict(alias=alias, source_level=level, sample_index=record['sample_index'], path=written[digest],
                    loop=True, loop_begin=0, loop_end=frames, sample_rate=rate, channels=channels, source_gain=gain,
                    duration_seconds=round(frames / rate, 5), source_range=info['source_range'],
                    source_sha256=info['source_sha256'], ubr_sha256=hashlib.sha256(uber).hexdigest())

    catalog = {}
    for map_id, (level, alias) in MAP_AMBIENCE.items():
        bed = cue(map_id, level, alias)
        # -3 dB is the level accepted for Holland, whose source gain is 1.0; the others keep their original level relative to it.
        bed['volume_db'] = round(-3.0 + 20.0 * math.log10(bed['source_gain']), 2)
        bed['layers'] = []
        for layer_level, layer_alias, volume_db, max_distance in MAP_AMBIENCE_LAYERS.get(map_id, []):
            layer = cue(map_id, layer_level, layer_alias)
            placements = json.loads((ROOT / 'assets/mohh1/placements' / (map_id + '.json')).read_text(encoding='utf-8'))
            layer.update(volume_db=volume_db, max_distance=max_distance, positions=[
                e['position_godot'] for e in placements.get('entities', [])  # named Electricalbuzz, Electricalbuzz01, ...
                if str(e.get('instance_name', '')).rstrip('0123456789') == layer_alias
                and str(e.get('class_name', '')).startswith(('EXT_', 'SoundDefTrigger')) and 'position_godot' in e])
            if not layer['positions']:
                raise ValueError('No emitters found for ' + layer_alias)
            bed['layers'].append(layer)
        catalog[map_id] = bed
        path = ROOT / 'assets/maps' / map_id / 'map.json'
        if path.exists():
            metadata = json.loads(path.read_text(encoding='utf-8'))
            metadata['ambience'] = bed
            path.write_text(json.dumps(metadata, indent=2) + '\n', encoding='utf-8')
    used = {ROOT / c['path'][6:] for bed in catalog.values() for c in [bed] + bed['layers']}
    for path in root.glob('*/*.wav'):
        if path not in used:
            path.unlink()
            path.with_name(path.name + '.import').unlink(missing_ok=True)
    (root / 'catalog.json').write_text(json.dumps(dict(format='BNKl patch named by the UBER alias, trimmed to its loop', maps=catalog),
                                                  indent=2) + '\n', encoding='utf-8')
    print('Recovered', len(catalog), 'map beds from', len(written), 'recordings')
    return catalog


def recover_h2_menu_music():
    """Heroes 2 has its own menu music: 17 streams in fe_music.ast, played one after the other. The menu opens with the first."""
    source = Path('D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data/audio/fe_music.ast')
    data = source.read_bytes()
    riff, at, streams = b'', 0, 0
    while at + 8 <= len(data):
        kind = data[at:at + 4]
        if kind[:2] != b'SC':
            at += 4
            continue
        streams += kind == b'SCHl'
        if streams > 1:
            break
        if kind == b'SCDl':
            size = struct.unpack_from('<I', data, at + 20)[0]
            riff += data[at + 24:at + 24 + size]
        at += struct.unpack_from('<I', data, at + 4)[0]
    target = OUT / 'h2_menu.ogg'
    subprocess.run(['ffmpeg', '-v', 'error', '-i', 'pipe:0', '-c:a', 'libvorbis', '-q:a', '4', '-y', str(target)], input=riff, check=True)
    path = OUT / 'catalog.json'
    catalog = json.loads(path.read_text(encoding='utf-8'))
    catalog['menu_music_h2'] = dict(path='res://' + target.relative_to(ROOT).as_posix(), source=str(source), stream=0,
                                    source_sha256=hashlib.sha256(data).hexdigest(), output_sha256=hashlib.sha256(target.read_bytes()).hexdigest())
    path.write_text(json.dumps(catalog, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    if '--missing' in sys.argv:
        recover_missing()
    elif '--ambience' in sys.argv:
        recover_ambience()
    elif '--h2-music' in sys.argv:
        recover_h2_menu_music()
    else:
        main()
        recover_missing()
        recover_h2_menu_music()
