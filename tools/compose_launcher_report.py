"""Reconstruct the full bank-qualified Bazooka event; retain untouched source WAVs.

119 and123 share the same launch slot: they overlap, rather than being report
variants. The old119->121 crossfade omitted123 and the other event layers.
The descriptor slot-to-seconds scale remains provisional (60Hz) until a clean
original-game launcher recording is available. All assumptions are catalogued.
"""
from pathlib import Path
import array, hashlib, json, math, struct, wave
from recover_reference_audio import SOURCE, patch
from export_h1_audio_review import read_aliases, parse_uber
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'assets/audio/recovered'
RATE=22050

def read(path):
    with wave.open(str(path),'rb') as source:
        rate=source.getframerate();channels=source.getnchannels()
        pcm=array.array('h',source.readframes(source.getnframes()))
    return pcm,rate,channels

def compose(alias, filename, descriptors, data, bank):
    layers=[]
    for record in descriptors:
        index=record['sample_index'];at=record['descriptor_offset']
        slot,end_slot=struct.unpack_from('<HH',data,at+12)
        gain_low,gain_high=data[at+41:at+43]
        pitch_low,pitch_high=struct.unpack_from('<HH',data,at+6)
        pitch=(pitch_low+pitch_high)/8192.0
        if not 0.1 <= pitch <= 4.0: raise ValueError('Invalid descriptor pitch range')
        _,fields=patch(bank,index)
        path=OUT/f'1_101_{index:04d}.wav'
        samples,rate,channels=read(path)
        start=max(0,slot-1)/60.0
        gain=fields.get(6,100)/100.0*(gain_low+gain_high)/200.0
        layers.append(dict(patch=index,path=path.name,sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
            descriptor_offset=at,source_slot=[slot,end_slot],start_seconds=start,gain=gain,
            rate=rate*pitch,channels=channels,samples=samples,pitch=pitch,pitch_range=[pitch_low/4096.0,pitch_high/4096.0]))
    duration,gain=render(layers,filename)
    launch=[x for x in layers if x['patch'] in [119,120]]
    body=[x for x in layers if x['patch'] not in [119,120]]
    launch_file='report_Bazooka_launch.wav'
    body_file=filename.replace('.wav','_body.wav')
    launch_duration,launch_gain=render(launch,launch_file)
    render(body,body_file,gain)
    components=[{k:v for k,v in layer.items() if k not in ['samples','rate','channels']} for layer in layers]
    return dict(path='res://assets/audio/recovered/'+filename,components=components,duration=duration,gain=gain,
        launch_path='res://assets/audio/recovered/'+launch_file,body_path='res://assets/audio/recovered/'+body_file,launch_duration=launch_duration,launch_gain=launch_gain,
        playback='Separate full-level launch voice; body retains previous event gain. No duplicated launch components.',
        attack_patch=119,decay_patch=121,source_alias=alias,source_bank_sha256=hashlib.sha256(bank).hexdigest(),
        status='All six original event layers; shared launch slots overlap. Pitch (Q12) and gain ranges use descriptor midpoint. 60Hz slot timing remains provisional, not verified original playback parity.')

def render(layers,filename,gain_override=None):
    frames=max(round(x['start_seconds']*RATE)+round(len(x['samples'])/x['channels']*RATE/x['rate']) for x in layers)
    output=[0.0]*(frames*2)
    for layer in layers:
        pcm=layer['samples'];channels=layer['channels'];count=len(pcm)//channels
        offset=round(layer['start_seconds']*RATE)
        for i in range(round(count*RATE/layer['rate'])):
            at=i*layer['rate']/RATE;left=min(int(at),count-1);right=min(left+1,count-1);fraction=at-left
            for channel in range(2):
                c=channel if channels==2 else 0
                sample=pcm[left*channels+c]*(1-fraction)+pcm[right*channels+c]*fraction
                output[(offset+i)*2+channel]+=sample*layer['gain']
    peak=max(abs(x) for x in output);gain=min(1.0,32112/max(1,peak)) if gain_override is None else gain_override
    target=OUT/filename
    with wave.open(str(target),'wb') as destination:
        destination.setparams((2,2,RATE,0,'NONE','not compressed'))
        destination.writeframes(array.array('h',(round(x*gain) for x in output)).tobytes())
    return frames/RATE,gain

def main():
    source=SOURCE/'data/1/1_101/sound/audio.ubr';data=source.read_bytes()
    _,_,_,descriptors=parse_uber(source)
    aliases={x['alias']:x['hash'] for x in read_aliases(SOURCE/'data/globalalias.txt')}
    bank=(SOURCE/'data/1/1_101/sound/scr.abk').read_bytes()
    path=OUT/'report_composites.json';catalog=json.loads(path.read_text())
    for alias,filename in [('WpnFire_PC_Bazooka','report_Bazooka.wav'),('WpnFire_NPC_Bazooka','report_Bazooka_NPC.wav')]:
        catalog[alias]=compose(alias,filename,descriptors[aliases[alias]],data,bank)
        print(alias,catalog[alias]['duration'],catalog[alias]['gain'])
    path.write_text(json.dumps(catalog,indent=2)+'\n')
if __name__=='__main__': main()
