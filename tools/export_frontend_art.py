"""Decode recovered H1 frontend textures without modifying the research/source files."""
from pathlib import Path
import hashlib
import json
import sys
import xml.etree.ElementTree as ET
import struct

PROJECT = Path(__file__).resolve().parents[1]
RESEARCH = PROJECT.parent / 'moh-heroes-research'
sys.path.insert(0, str(RESEARCH))
from recover_roster import decode_image
from moh_assets import big_members, refpack


def main():
    source = RESEARCH / 'extracted/archives/gui/fecro.big'
    output = PROJECT / 'assets/ui/original/frontend'
    output.mkdir(parents=True, exist_ok=True)
    records = []
    standard = RESEARCH / 'extracted/archives/gui/fe.big/components/artwork/StdArt.big'
    data = standard.read_bytes()
    for name, offset, size in big_members(data):
        if not name.endswith('.msh'):
            continue
        dictionary, _ = refpack(data[offset:offset + size])
        for i in range(struct.unpack_from('<I', dictionary, 8)[0]):
            tag, at = struct.unpack_from('<4sI', dictionary, 16 + i * 8)
            if tag.strip() != b'39':
                continue
            word = struct.unpack_from('<I', dictionary, at)[0]
            payload = bytearray(dictionary[at:at + (word >> 8)])
            payload[0] = 0x44
            single = struct.pack('<4s2I4s4sI8s', b'SHPM', 32 + len(payload), 1, b'G359', tag, 32, b'00000000') + payload
            target = output / 'stdart39.png'
            dimensions = decode_image(single, target)
            records.append({'name': 'stdart39', 'source': str(standard.relative_to(RESEARCH)) + ':' + name + ':39',
                            'source_sha256': hashlib.sha256(dictionary[at:at + (word >> 8)]).hexdigest(),
                            'output': str(target.relative_to(PROJECT)), 'image': dimensions})
    backgrounds = RESEARCH / 'extracted/archives/gui/fe.big/components/artwork/backgrounds'
    for archive in sorted(backgrounds.glob('bg*.big')):
        data = archive.read_bytes()
        for name, offset, size in big_members(data):
            if not name.endswith('.msh'):
                continue
            blob, _ = refpack(data[offset:offset + size])
            target = output / (archive.stem + '.png')
            # Frontend background 0x45 records contain exactly one 8-byte
            # colour block per 4x4 pixels, unlike the 16-byte 0x45 records
            # accepted by the general research decoder. Normalize only the
            # temporary decode header after checking the exact payload size.
            at = struct.unpack_from('<I', blob, 20)[0]
            word, width, height = struct.unpack_from('<I2H', blob, at)
            payload_size = (word >> 8) - 16
            if word & 255 == 0x45 and payload_size == ((width + 3) // 4) * ((height + 3) // 4) * 8:
                temporary = bytearray(blob)
                temporary[at] = 0x44
                dimensions = decode_image(bytes(temporary), target)
                dimensions['source_kind'] = '0x45, 8-byte colour blocks'
            else:
                dimensions = decode_image(blob, target)
            records.append({'name': archive.stem, 'source': str(archive.relative_to(RESEARCH)) + ':' + name,
                            'source_sha256': hashlib.sha256(blob).hexdigest(),
                            'output': str(target.relative_to(PROJECT)), 'image': dimensions})
    for path in sorted(source.glob('*.msh')):
        if not path.stem.startswith(('logo', 'lgmd', 'lvmp', 'p_lvmp')):
            continue
        blob = path.read_bytes()
        target = output / (path.stem + '.png')
        dimensions = decode_image(blob, target)
        records.append({'name': path.stem, 'source': str(path.relative_to(RESEARCH)),
                        'source_sha256': hashlib.sha256(blob).hexdigest(),
                        'output': str(target.relative_to(PROJECT)), 'image': dimensions})
    (output / 'catalog.json').write_text(json.dumps(records, indent=2))
    # Content IDs come from the retail level table, not the prototype's labels.
    level_table = Path(r'D:\Emulation\PSP\MOH_HEROES\PSP_GAME\USRDIR\data\game.xml')
    previews = {}
    for level in ET.parse(level_table).getroot().iter('level'):
        audio = level.find('mpaudiopath')
        if audio is None:
            continue
        content_id = audio.get('value', '').rsplit('_', 1)[-1]
        image = output / ('lvmp' + content_id + '.png')
        if image.is_file():
            previews[level.get('name')] = 'res://' + image.relative_to(PROJECT).as_posix()
    (output / 'map_previews.json').write_text(json.dumps(previews, indent=2))
    (output / 'mapping_provenance.json').write_text(json.dumps({
        'source': str(level_table), 'sha256': hashlib.sha256(level_table.read_bytes()).hexdigest(),
        'method': 'lvmp + mpaudiopath content ID; card identity visually checked for Beachhead, Airfield and Holland Bridge; remaining mappings inferred from matching content IDs'
    }, indent=2))
    print(f'Decoded {len(records)} original frontend textures')


if __name__ == '__main__':
    main()
