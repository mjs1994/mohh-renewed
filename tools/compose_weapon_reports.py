"""Join bounded original attack/decay buffers without modifying recovered WAVs."""
from pathlib import Path
import hashlib, json, wave
import numpy as np
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'assets/audio/recovered'
PAIRS={'Kar98':(38,39),'M1_Garand':(62,64),'Enfield_Sniper':(62,64),'Shotgun':(133,135)}
def read(path):
    with wave.open(str(path),'rb') as w:
        rate=w.getframerate(); channels=w.getnchannels()
        data=np.frombuffer(w.readframes(w.getnframes()),'<i2').astype(float).reshape(-1,channels)/32768.0
    return data,rate
def main():
    catalog_path=OUT/'report_composites.json'
    reports=json.loads(catalog_path.read_text()) if catalog_path.exists() else {}
    for name,(attack_index,decay_index) in PAIRS.items():
        a_path=OUT/('1_101_%04d.wav'%attack_index);b_path=OUT/('1_101_%04d.wav'%decay_index)
        attack,rate=read(a_path);decay,other_rate=read(b_path)
        if other_rate!=rate:
            frames=int(round(len(decay)*rate/other_rate))
            decay=np.stack([np.interp(np.arange(frames)*other_rate/rate,np.arange(len(decay)),decay[:,c]) for c in range(decay.shape[1])],axis=1)
        if decay.shape[1]==1 and attack.shape[1]==2:decay=np.repeat(decay,2,axis=1)
        overlap=min(int(rate*.040),len(attack),len(decay))
        start=len(attack)-overlap
        output=np.zeros((start+len(decay),attack.shape[1]))
        output[:len(attack)]=attack
        phase=np.linspace(0,np.pi/2,overlap)
        output[start:len(attack)]*=np.cos(phase)[:,None]
        decay[:overlap]*=np.sin(phase)[:,None]
        output[start:]+=decay
        # Preserve the complete decay and remove only its final 10 ms edge.
        fade=min(int(rate*.010),len(output));output[-fade:]*=np.linspace(1,0,fade)[:,None]
        peak=float(abs(output).max());gain=min(1.0,.98/max(peak,1e-9));output*=gain
        target=OUT/('report_'+name+'.wav')
        with wave.open(str(target),'wb') as w:
            w.setparams((output.shape[1],2,rate,0,'NONE','not compressed'))
            w.writeframes(np.rint(output*32767).astype('<i2').tobytes())
        reports['WpnFire_PC_'+name]=dict(path='res://'+target.relative_to(ROOT).as_posix(),
            components=[dict(path=p.name,sha256=hashlib.sha256(p.read_bytes()).hexdigest()) for p in [a_path,b_path]],
            attack_patch=attack_index,decay_patch=decay_index,overlap_seconds=.040,duration=len(output)/rate,
            gain=gain,status='Audition reconstruction: original attack/decay buffers, equal-power join; original mixer timing not decoded')
    (OUT/'report_composites.json').write_text(json.dumps(reports,indent=2)+'\n')
    print({k:round(v['duration'],3) for k,v in reports.items()})
if __name__=='__main__':main()
