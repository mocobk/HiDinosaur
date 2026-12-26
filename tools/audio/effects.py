"""Original stereo stage cues. Sample timings follow StageEffects and StageScene."""
from pathlib import Path
import numpy as np
import soundfile as sf
from scipy.signal import butter, sosfilt
import pyloudnorm as pyln

out = Path(__file__).resolve().parents[2]/'Sources/HiDinosaurCore/Resources/Sounds'
rng = np.random.default_rng(7412)
sr = 44100
meter = pyln.Meter(sr)
rand = rng.uniform

def begin(length):
    global audio
    audio = np.zeros((round(length*sr), 2))

def add(at, samples, pan=0):
    ix = round(sr*at)
    if ix >= len(audio): return
    n = min(len(samples), len(audio)-ix)
    audio[ix:ix+n] += samples[:n,None]*np.sqrt([1-pan,1+pan])

def noise(at, length, lo, hi, vol, pan=0, attack=.003, fall=5):
    t = np.arange(round(length*sr))/sr
    x = sosfilt(butter(3,[lo,hi],fs=sr,btype='bandpass',output='sos'),rng.standard_normal(len(t)))
    env = (1-np.exp(-t/attack))*np.exp(-fall*t/length)*np.clip((length-t)/.015,0,1)
    add(at, vol*env*x/np.std(x), pan)

def tone(at, length, f, end, vol, pan=0, fall=5, attack=.002):
    t = np.arange(round(length*sr))/sr
    phase = 2*np.pi*(end*t+(f-end)*length/4*(1-np.exp(-t*4/length)))
    env = (1-np.exp(-t/attack))*np.exp(-fall*t/length)*np.clip((length-t)/.016,0,1)
    add(at,vol*env*np.sin(phase),pan)

def bell(at,f,vol,pan):
    for mult,amp in [(1,1),(2.004,.23),(3.97,.09)]:
        tone(at,1.28,mult*f,mult*f,vol*amp,pan,6,.008)

def save(name, lufs=-20, fade=.04):
    t = np.arange(len(audio))/sr
    audio[:] *= np.clip((t[-1]-t)/fade,0,1)[:,None]
    audio[:] *= min(.74/np.max(abs(audio)),10**((lufs-meter.integrated_loudness(audio))/20))
    print(name, round(meter.integrated_loudness(audio),2),round(abs(audio).max(),3))
    sf.write(out/('fx-'+name+'.wav'),audio,sr,subtype='PCM_16')

begin(12)
for side in (-.78,.78):
    noise(0,12,380,7600,.036,side,.29,0)
    noise(0,12,120,620,.038,side,.46,0)
for _ in range(2050):
    f, x, at = rand(840,6750),rand(-.97,.97),rand(0,12)
    noise(at,rand(.024,.12),f*.54,f*1.5,rand(.017,.121),x,.0004)
    if rand() < .09: tone(at,.063,f*.54,f*.99,.074,x,9)
save('rain',-24,.75)

begin(14)
for i in range(13):
    noise(rand(0,12),4.5,134,730,.021,rand(-.91,.91),.69,3)
    noise(rand(0,12),3.6,2900,7900,.008,rand(-.91,.91),.47,3)
for i in range(29):
    bell(rand(0,13),rng.choice([1175,1568,1760,2349,2637]),rand(.003,.018),rand(-.9,.9))
save('snow',-26,.86)

begin(6.7)
for wave in range(2):
    for i,side in enumerate([-.63,.63,.12]):
        t = 2.8*wave+i*.68
        pan = side*(-1)**wave
        noise(t,.45,850,5900,.12,pan,.06,1)
        tone(t,.44,450,1880,.22,pan,1,.09)
        a = t+.44
        noise(a,.15,150,6200,.94,pan,.0006,7)
        noise(a,.98,48,218,.83,pan*.45,.006,6)
        tone(a,.62,111,48,.68,pan*.45)
        for _ in range(75):
            u = rand(.037,1.09)
            noise(a+u,rand(.018,.088),890,9500,rand(.07,.48)*(1-u*.85),np.clip(pan+rand(-.48,.48),-.99,.99),.0003)
        noise(a+.19,1.55,70,650,.12,-pan,.065,5)
save('fireworks',-18,.4)

begin(10)
for _ in range(56):
    t,pan,f = rand(0,9.98),rand(-.9,.9),rand(280,1090)
    tone(t,.13,f*.62,f*2,.36,pan,6)
    tone(t,.07,f*1.2,f*3,.09,pan,7)
    noise(t,.032,800,4150,.043,pan)
save('bubbles',-21,.48)

for name, notes, length in [('petals',[1318,1175,988,880,659],9),('hearts',[659,830,988,1318],8)]:
    begin(length)
    for i in range(6):
        t,pan = i*1.37,(-1)**i*.61
        if name == 'petals':
            noise(t,2.1,700,7400,.033,pan,.38,3.3)
        else:
            for a in (t,t+.19): tone(a,.37,157,72,.21,pan*.4)
        for j,n in enumerate(notes): bell(t+.107*j,n,rand(.018,.058),pan*(1-j*.41))
    save(name,-24,.62)

begin(.41)
for i,level in [(0,.84),(.014,.44),(.087,1),(.109,.54),(.134,.31)]:
    noise(i,.078,650,8700,level,0,.0002,8)
    noise(i,.126,120,470,level*.77,0,.0004,9)
    tone(i,.064,1840,1180,level*.44)
noise(.017,.099,560,3400,.18,0,.007,1.5)
save('photo',-16)

begin(1.55)
noise(.005,.19,125,610,.26)
tone(.19,.53,124,702,.44,0,2)
noise(.19,.42,570,2900,.115)
for at,v in [(.89,1),(1.31,.53)]:
    noise(at,.28,64,315,.56*v)
    tone(at,.34,127,54,.59*v)
    noise(at,.08,680,3250,.17*v)
save('jump',-18)

begin(2.15)
for t in np.arange(0,1.65,.07):
    pan = np.sin(t/2.15*2*np.pi)*.9
    noise(t,.58,280,1260+1200*np.sin(t/2.15*np.pi),.17,pan,.093,4)
bell(1.72,1318,.19,0)
save('spin')
for name, notes in [('grow',[262,392,523,784]),('shrink',[784,523,392,262]),
                    ('dance',[440,554,659,880]),('guests',[523,659,784,1047])]:
    begin(2.2)
    for i,n in enumerate(notes):
        at = i*(.26 if name=='guests' else .111)
        pan = (-1)**(i+1)*.49
        bell(at,n,.24,pan)
        if name=='guests': noise(at,.21,90,370,.21,pan)
        if name=='dance': noise(at,.075,2100,8600,.14,pan)
    if name in ('grow','shrink'): tone(.004,.62,notes[0]/2,notes[-1]/2,.39)
    save(name,-21)

# Three bright cascades answering the falling parcels.
begin(10)
for j in range(3):
    for i,n in enumerate([587,740,880,1175,1480,1760]):
        at = .04+3.09*j+i*.12
        pan = (-1)**j*(i/5-.5)
        bell(at,n,.16,pan)
        noise(at,.14,3800,11300,.034,pan)
    for i in range(24):
        at = 1+j*3.09+i*.074
        pan = rand(-.87,.87)
        tone(at,.24,rand(1650,2150),rand(2100,3100),.063,pan,7)
        noise(at,.14,3500,9100,.016,pan)
save('christmas',-21,.63)
