"""Nine original 16-bar seamless instrumental loops. Circular mixing also wraps the reverb."""
from pathlib import Path
import subprocess,sys
import numpy as np
from scipy import signal
import pyloudnorm as pyln

out=Path(__file__).resolve().parents[2]/'Sources/HiDinosaurCore/Resources/Sounds'
sr=44100
# root, bpm, progression in semitones, mode, melodic degrees, lead, percussion
score={
 'jungle': (60,108,[0,5,9,7,0,2,5,7],0,[0,2,4,2,5,4,2,1,0,2,4,7,5,4,2,4],'wood',.90),
 'volcano': (57,100,[0,0,8,10,0,3,5,7],1,[0,4,3,4,2,0,1,2,4,5,4,3,1,3,2,0],'pluck',1),
 'desert': (62,96,[0,1,0,5,0,8,1,0],2,[4,5,4,2,1,0,1,2,3,5,4,1,2,1,0,4],'reed',.66),
 'night': (59,68,[0,8,3,10,5,8,3,7],1,[7,4,2,1,0,2,4,6,5,4,2,4,3,1,2,0],'glass',.10),
 'ocean': (65,92,[0,7,9,5,0,5,2,7],0,[2,4,5,4,2,1,2,0,4,7,6,5,4,2,1,4],'steel',.57),
 'ice': (62,78,[0,5,4,9,5,0,2,7],0,[4,7,8,7,5,4,2,1,2,4,5,8,7,4,2,0],'bell',.23),
 'savanna': (55,83,[0,4,5,7,9,4,5,0],0,[2,0,4,5,7,4,5,2,4,1,2,5,4,3,2,0],'reed',.47),
 'meadow': (64,112,[0,9,5,7,0,4,5,7],0,[4,2,0,1,2,4,5,7,8,7,4,5,2,1,2,4],'pluck',.52),
 'christmas': (62,116,[0,9,5,7,4,9,2,7],0,[4,7,5,4,2,4,2,0,5,4,2,0,1,2,4,7],'bell',.48)
}
def note(k,p,d):
    t=np.arange(round(d*sr))/sr
    f=440*2**((p-69)/12)
    phase=2*np.pi*f*t
    if k=='sleigh':
        sound=sum(np.sin(phase*mult)*np.exp(-t*decay) for mult,decay in [(1,21),(1.51,28),(2.31,61),(2.97,34)])
        return (sound+rng.normal(0,.58,len(t))*np.exp(-21*t))*np.minimum(t*1100,1)*np.minimum((d-t)*40,1)
    if k=='pad':
        y=np.sin(phase)+.52*np.sin(phase*1.004)+.24*np.sin(phase*1.993)
        return y*(1-np.exp(-4*t))*np.sin(np.pi*t/d)**1.5
    if k in ('kick','tick','skin'):
        if k=='tick':
            y=signal.sosfilt(signal.butter(2,0.39,btype='highpass',output='sos'),rng.normal(size=len(t)))
            return y*np.exp(-t*45)*np.minimum(1,t*800)
        return np.sin(phase+14*(1-np.exp(-52*t)))*np.exp(-t*13)*np.minimum(1,t*500)
    if k=='reed':
        phase+=np.sin(34*t)*np.minimum(t,.26)*.75
        y=np.sin(phase)+.23*np.sin(phase*2)+.09*np.sin(phase*3)+rng.normal(0,.035,len(t))
        y=signal.sosfilt(signal.butter(2,.14,output='sos'),y)
        return y*np.minimum(t*10,1)*np.minimum((d-t)*5,1)*np.exp(-1.6*t/d)*.65
    color,decay,attack={
      'wood':([1,4.01,9.7],4.8,.005),'glass':([1,2.01,3.99,5.41],1.85,.035),
      'steel':([1,2,3.03,4.92],3.5,.009),'bell':([1,2.75,4.11,5.42],2.5,.012),
      'pluck':([1,2,3,4,6],4.4,.006),'bass':([1,2,3],2.34,.022)
    }[k]
    y=sum(np.sin(phase*a+0.17*np.sin(phase*1.01)*np.exp(-12*t))*
          np.exp(-t*decay*(1+i*.76))/(i+1)**1.44 for i,a in enumerate(color))
    return y*np.minimum(1,t/attack)*np.minimum(1,(d-t)*9)

for idx,(key,(base,bpm,chords,mode,melody,lead,rhythm)) in enumerate(score.items()):
    if len(sys.argv)>1 and key not in sys.argv[1:]: continue
    rng=np.random.default_rng(45+idx)
    scale=[[0,2,4,5,7,9,11],[0,2,3,5,7,8,10],[0,1,3,5,7,8,10]][mode]
    count=round(sr*60/bpm*64/1024)*1024
    beat=count/64/sr
    mix=np.zeros((count,2))
    def play(at,k,p,d,g,pan=0):
        y=note(k,p,d*beat)*g*rng.uniform(.88,1.08)
        start=round((at*beat+rng.normal(0,.008))*sr)%count
        stereo=y[:,None]*np.sqrt([(1-pan)/2,(1+pan)/2])
        n=min(len(y),count-start)
        mix[start:start+n]+=stereo[:n]
        if n<len(y):mix[:len(y)-n]+=stereo[n:]
    for bar in range(16):
        t=bar*4
        if key=='christmas':
            for k in range(8):
                play(t+.5*k,'sleigh',95+int(rng.integers(0,4)),.55,.033 if k%2==0 else .015,(-1)**k*.43)
        r=chords[bar%8]
        third=4 if (r+4)%12 in scale else 3
        fifth=7 if (r+7)%12 in scale else 6
        chord=[base+r,base+r+third,base+r+fifth,base+r+12]
        for j,p in enumerate(chord[:3]):
            play(t,'pad',p-12,5.4,.118,(-.6,.2,.66)[j])
        play(t,'bass',chord[0]-24 if base+r>61 else chord[0]-12,2.1,.41)
        play(t+2.5,'bass',chord[2]-24 if base+r>61 else chord[2]-12,1.42,.28)
        for j,when in enumerate([[.5,1.5,2.5,3.5],[.0,.75,1.5,2.5,3.25],[.5,1,2.5,3]][idx%3]):
            play(t+when,'wood' if idx in (0,1,4,6) else 'pluck',chord[(j+bar//4)%4],1.45,.18,-.36)
        for j,when in enumerate(([0,1.5,2,3.25] if idx in (0,1,4,7) else [0,1.5,2.75])):
            if (bar%4==3 and j>1) or (bar in (5,12,13) and j%2==1):continue
            deg=melody[(bar%4*4+j+4*(bar//4%2))%16]
            if bar>=8 and j==1:deg+=2
            if bar==15:deg=(2,0)[j]
            pitch=base+scale[deg%7]+12*(deg//7)+(12 if lead in ('glass','bell','wood') else 0)
            play(t+when,lead,pitch,2.7 if lead in ('glass','bell') else (1.23 if j==0 else .91),.32,.22)
        for when in (0,2 if idx%2 else 2.5):play(t+when,'kick',36,.64,rhythm*.34)
        for when in (1.5,3):play(t+when,'skin',51+bar%2*5,.53,rhythm*.20,.45)
        for j in range(8):
            if rng.random()<.79:play(t+.5*j,'tick',60,.25,(.028 if j%2==0 else .063)*rhythm,-.35)
    # Offset early stereo reflections, circular indexing preserves tails at the loop point.
    dry=mix.copy()
    for dt,g in [(0.053,.1),(.143,.13),(beat*.75,.16),(beat*1.5,.059)]:
        mix+=g*np.roll(dry[:,::-1],int(dt*sr),axis=0)
    for ch in range(2):
        t=np.arange(sr*2)/sr
        ir=rng.normal(size=len(t))*np.exp(-t*3.8)*np.minimum(t*16,1)
        ir=signal.sosfilt(signal.butter(2,.22,output='sos'),ir)
        ir/=np.linalg.norm(ir)
        mix[:,ch]+=.13*np.fft.irfft(np.fft.rfft(ir,n=count)*np.fft.rfft(dry[:,ch]))
    mix*=10**((-21.5-pyln.Meter(sr).integrated_loudness(mix))/20)
    mix*=min(1,.86/abs(mix).max())
    subprocess.run(['ffmpeg','-v','error','-y','-f','f32le','-ar',str(sr),'-ac','2','-i','-',
                    '-c:a','aac','-b:a','160k',str(out/f'bgm-{key}.m4a')],input=mix.astype('<f4').tobytes(),check=True)
    print(key,round(count/sr,2),flush=True)
