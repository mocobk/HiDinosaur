"""Measure the decoded audio that ships, including AAC encoder delay and peaks."""
import hashlib,json,subprocess
from pathlib import Path
import numpy as np
import pyloudnorm as pyln
import soundfile as sf

root=Path(__file__).resolve().parents[2]
folder=root/'Sources/HiDinosaurCore/Resources/Sounds'
meter=pyln.Meter(44100)
calls=sorted(folder.glob('roar-*.wav'))
songs=sorted(p for p in folder.glob('bgm-*.m4a') if p.stem!='bgm-menu')
effects=sorted(folder.glob('fx-*.wav'))
assert len(calls)==30 and len(songs)==9 and len(effects)==14
rows=[]
heard=[]
for f in calls+songs+effects:
    if f.suffix=='.wav':
        x,r=sf.read(f)
        assert r==44100
    else:
        raw=subprocess.check_output(['ffmpeg','-v','error','-i',str(f),'-ar','44100','-ac','2','-f','f32le','-'])
        x=np.frombuffer(raw,'<f4').reshape(-1,2).astype(float)
    row=dict(name=f.stem,duration=round(len(x)/44100,3),lufs=round(float(meter.integrated_loudness(x)),2),
             peak=round(float(abs(x).max()),4),sha256=hashlib.sha256(x.tobytes()).hexdigest())
    assert row['peak'] < 1 and row['lufs'] > (-29 if f in effects else -24), row
    rows.append(row)
    print(row['name'],row['duration'],row['lufs'],row['peak'],flush=True)
    if f in calls:
        heard.extend([x,np.zeros(int(.32*44100))])
assert len({r['sha256'] for r in rows})==53
(root/'docs/verification/audio.json').write_text(json.dumps(rows,indent=2)+'\n')
sf.write(root/'build/voices.wav',np.concatenate(heard),44100)
subprocess.run(['ffmpeg','-v','error','-y','-i',str(root/'build/voices.wav'),'-b:a','160k',str(root/'docs/voices.m4a')],check=True)

# Audition the new cues in isolation, in the order listed in docs/AUDIO.md.
reel=[]
for name in ['rain','snow','fireworks','bubbles','petals','hearts','jump','dance',
             'spin','grow','shrink','guests','christmas','photo']:
    x,r=sf.read(folder/('fx-'+name+'.wav'))
    assert x.ndim==2 and x.shape[1]==2
    if len(x)>3*r:
        x=x[:3*r]
        x[-8820:]*=np.linspace(1,0,8820)[:,None]
    reel.extend([x,np.zeros((11025,2))])
sf.write(root/'build/effects.wav',np.concatenate(reel),44100)
subprocess.run(['ffmpeg','-v','error','-y','-i',str(root/'build/effects.wav'),'-b:a','192k',
                str(root/'docs/effects.m4a')],check=True)
