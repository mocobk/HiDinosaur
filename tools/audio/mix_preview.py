"""Offline accompaniment using the music changes and roar cues from --play-preview."""
from pathlib import Path
import json
import numpy as np
import soundfile as sf
import subprocess

root=Path(__file__).resolve().parents[2]
samples=root/'Sources/HiDinosaurCore/Resources/Sounds'
work=root/'e2e-output'
cues=json.loads((work/'cues.json').read_text())
sr=44100
t=np.arange(20*sr)/sr
music=np.zeros((len(t),2))
voice=np.zeros(len(t))
effects=np.zeros_like(music)
gain=np.full(len(t),.32)
def ramp(x): return np.clip(x,0,1)
for event in cues:
    a=event['time']
    start=round(a*sr)
    if event['name'].startswith('roar-'):
        samplesIn,rate=sf.read(samples/(event['name']+'.wav'))
        assert sr==rate
        end=min(len(t),start+len(samplesIn))
        voice[start:end]+=samplesIn[:end-start]*event['level']*.74
        envelope=ramp((t-a)/.045)*ramp((end/sr+.62-t)/.62)
        gain=np.minimum(gain,.32-envelope*.265)
    elif event['name'].startswith('bgm-'):
        raw=subprocess.check_output(['ffmpeg','-v','error','-i',str(samples/(event['name']+'.m4a')),'-t','5.4','-ar',str(sr),'-f','f32le','-'])
        x=np.frombuffer(raw,dtype=np.float32).reshape(-1,2)
        n=min(len(x),len(t)-start)
        u=t[start:start+n]-a
        music[start:start+n]+=x[:n]*(ramp(u/.44)*ramp((5.36-u)/.36))[:,None]
def channel(name):
    return 'particles' if name in ('fx-christmas','fx-petals','fx-rain','fx-snow','fx-hearts','fx-bubbles','fx-fireworks') else 'motion'

for i,e in enumerate(cues):
    name=e['name']
    if not name.startswith('fx-'): continue
    a=e['time']
    start=round(a*sr)
    stop=next((u['time'] for u in cues[i+1:] if u['name']=='clear' or
               (u['name'].startswith('fx-') and channel(u['name'])==channel(name))),20)
    clip,rate=sf.read(samples/(name+'.wav'))
    assert rate==sr
    n=min(len(clip),len(t)-start,round((stop-a+.15)*sr))
    u=t[start:start+n]
    normal,duck=(.49,.11) if channel(name)=='particles' else (.52,.16)
    vol=duck+(normal-duck)*ramp((gain[start:start+n]-.055)/.265)
    vol*=ramp((stop+.15-u)/.15)
    if name in ('fx-snow','fx-rain'): vol*=ramp((u-a)/.24)
    effects[start:start+n]+=clip[:n]*vol[:,None]
final=(music*gain[:,None]+voice[:,None]+effects)*ramp((20-t)/.38)[:,None]
assert np.max(abs(final)) < 1
sf.write(work/'score.wav',final,sr)
subprocess.run(['ffmpeg','-v','error','-y','-i',str(work/'stage-mute.mp4'),'-i',str(work/'score.wav'),
                '-c:v','copy','-c:a','aac','-b:a','192k','-movflags','+faststart',str(root/'docs/play.mp4')],check=True)
