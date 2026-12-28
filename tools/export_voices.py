"""The soldiers' voices and the objective sound of Heroes 1.

A sound record whose sixth word is 0x80000000 is not in the level's own bank but in data/sound/us/str.ast, an archive of 212
EA MicroTalk recordings in the order of their numbers. recover_missing() took those numbers for the bank's: soldiers in pain
played whatever effect had the same number. vgmstream decodes them: python tools/export_voices.py <vgmstream-cli>
"""
from pathlib import Path
import hashlib, json, struct, subprocess, sys, tempfile
from export_h1_audio_review import read_aliases, parse_uber
import recover_reference_audio as base

ROOT, SOURCE = base.ROOT, base.SOURCE
OUT = ROOT / 'assets/audio/voices'
STREAMED = 0x80000000
# Heroes 2's own (speech_oneclass_psp.abk, 483 recordings) lie in the alphabetical order of the lines' names in mohh2_speech.csi;
# where one line ends and the next begins was heard. The numbers of takes agree with Heroes 1's. Left out: directions, snipers.
H2_BANK = Path('D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data/audio/speech/english/speech_oneclass_psp.abk')
H2_TAKES = 6 # enough of one line
H2_LINES = {'US': dict(AKLD=(47, 59), ALKE=(60, 75), DETH=(81, 90), EKLD=(118, 132), ESPT=(133, 148), FITH=(149, 168), GDST=(176, 193),
                       GRNR=(205, 235), HITS=(255, 271), LDMG=(272, 277), MCIN=(278, 290), MCRS=(291, 301), MESP=(302, 313),
                       RALY=(332, 337), REGN=(338, 344), RLOD=(345, 362)),
            'GE': dict(DETH=(392, 411), EKLD=(415, 420), ESPT=(424, 427), FITH=(432, 434), GDST=(435, 437), GRNR=(444, 448),
                       HITS=(452, 458), LDMG=(459, 461), MCIN=(462, 465), MCRS=(466, 467), MESP=(468, 470), RALY=(474, 476), RLOD=(477, 479))}


def archive(data):
    count, at = struct.unpack_from('>I', data, 8)[0], 16
    for _ in range(count):
        start, size = struct.unpack_from('>II', data, at)
        end = data.index(b'\0', at + 8)
        at = end + 1
        if data[start:start + 4] == b'SCHl': yield data[start:start + size]


def main(decoder):
    OUT.mkdir(parents=True, exist_ok=True)
    file = SOURCE / 'data/sound/us/str.ast'
    clips = list(archive(file.read_bytes()))
    uber = SOURCE / 'data/1/1_101/sound/audio.ubr'
    raw = uber.read_bytes()
    _, _, _, records = parse_uber(uber)
    catalog_path = base.OUT / 'catalog.json'
    catalog = json.loads(catalog_path.read_text())
    lines, wanted = {}, set()
    for alias in read_aliases(SOURCE / 'data/globalalias.txt'):
        numbers = sorted({r['sample_index'] for r in records.get(alias['hash'], [])
                          if struct.unpack_from('<I', raw, r['descriptor_offset'] + 20)[0] == STREAMED})
        if numbers:
            lines[alias['alias']] = numbers
            wanted.update(numbers)
    with tempfile.TemporaryDirectory() as folder:
        for n in sorted(wanted):
            clip = Path(folder) / 'clip.asf'
            clip.write_bytes(clips[n])
            subprocess.run([decoder, '-o', str(OUT / ('h1_%03d.wav' % n)), str(clip)], check=True, stdout=subprocess.DEVNULL)
    digest = hashlib.sha256(file.read_bytes()).hexdigest()
    for name, numbers in lines.items():
        catalog['cues'][name] = [dict(path='res://assets/audio/voices/h1_%03d.wav' % n, patch=n, source=str(file), source_sha256=digest,
                                      output_sha256=hashlib.sha256((OUT / ('h1_%03d.wav' % n)).read_bytes()).hexdigest()) for n in numbers]
    digest = hashlib.sha256(H2_BANK.read_bytes()).hexdigest()
    for side, lines2 in H2_LINES.items():
        for line, (first, last) in lines2.items():
            count = last - first + 1
            takes = range(first, last + 1) if count <= H2_TAKES else [first + i * (count - 1) // (H2_TAKES - 1) for i in range(H2_TAKES)]
            entries = []
            for n in takes:
                target = OUT / ('h2_%03d.wav' % n)
                subprocess.run([decoder, '-s', str(n), '-o', str(target), str(H2_BANK)], check=True, stdout=subprocess.DEVNULL)
                entries.append(dict(path='res://assets/audio/voices/' + target.name, patch=n, source=str(H2_BANK), source_sha256=digest,
                                    output_sha256=hashlib.sha256(target.read_bytes()).hexdigest()))
            catalog['cues']['H2_%s_OFC_%s' % (side, line)] = entries
    known = {a['alias']: a['hash'] for a in reversed(read_aliases(SOURCE / 'data/globalalias.txt'))}
    for name in ('Objective_Added', 'Objective_Completed'):
        number = records[known[name]][0]['sample_index']
        catalog['cues'][name] = [base.recover(SOURCE / 'data/1/1_101/sound/scr.abk', number, 'objective')]
    catalog_path.write_text(json.dumps(catalog, indent=2) + '\n')
    print(len(lines), 'lines,', len(wanted), 'recordings')


if __name__ == '__main__':
    main(sys.argv[1])
