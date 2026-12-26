"""Render each call as a separate performance. Input recordings and credits in docs/AUDIO.md."""
from pathlib import Path
import numpy as np
from scipy import signal
import soundfile as sf
import pyloudnorm as pyln

here = Path(__file__).resolve().parent
out = here.parents[1]/'Sources/HiDinosaurCore/Resources/Sounds'
sr = 44100
# Vocal body, recording offset, playback rate, length, secondary vocal, offset, rate,
# relative level, entry time, vocal tract resonance, contour (speed change), answering call.
voices = {
'trex':            ('lion',4.81,.86,2.25,'spinosaurus',.04,1.06,.87,.06, 540,-.20,0),
'triceratops':      ('elk',.55,.56,2.38,'triceratops',.2,1.05,.71,.03, 390,-.13,0),
'stegosaurus':      ('wolf',.05,.67,1.96,'stegosaurus',.31,1.01,.72,0, 460,.07,0),
'spinosaurus':      ('spinosaurus',.01,.93,2.38,'lion',.34,.85,.76,.18, 680,-.18,0),
'ankylosaurus':     ('ankylosaurus',0,.77,1.02,'lion',5.16,.74,.72,.04, 305,-.19,.90),
'carnotaurus':      ('lion',.39,1.19,1.51,'carnotaurus',0,1.17,.88,.02, 930,-.21,0),
'pachycephalosaurus':('raven',3.55,.64,1.45,'pachycephalosaurus',.1,1.16,.91,0,680,-.23,1.28),
'oviraptor':        ('hawk',6.21,.85,1.62,'raven',.21,1.04,.67,.02, 1500,.13,0),
'pterodactylus':    ('hawk',13.04,.49,2.04,'pterosaur',.03,1.26,.73,.08, 1260,-.25,0),
'plesiosaurus':     ('wolf',9.8,.93,2.26,'elk',.53,.77,.78,.18, 740,.21,0),
'velociraptor':     ('raven',4.16,1.17,1.04,'carnotaurus',.25,1.43,.61,.03, 1650,-.16,.89),
'parasaurolophus':  ('elk',2.17,.45,2.55,'wolf',2.4,.74,.57,.02, 330,.14,0),
'brachiosaurus':    ('wolf',3.9,.47,2.76,'lion',.42,.78,.5,.09, 275,-.18,0),
'compsognathus':    ('hawk',.48,1.36,.83,'raven',3.07,1.88,.57,.04, 2200,-.14,.68),
'dilophosaurus':    ('hawk',13.8,.71,1.35,'pachycephalosaurus',1.58,1.05,.52,.06, 940,-.17,1.14),
'styracosaurus':    ('lion',5.33,.81,1.62,'elk',.96,.46,.78,.1, 495,.05,.0),
'diplodocus':       ('wolf',14.7,.53,2.82,'plesiosaur',2.36,.91,.65,0, 420,-.25,0),
'therizinosaurus':  ('raven',2.42,.58,1.98,'hawk',9.3,.39,.65,.17, 700,.16,0),
'allosaurus':       ('lion',.36,.93,1.97,'trex',.47,.94,.81,.07, 805,-.11,0),
'kentrosaurus':     ('elk',.57,.81,1.21,'ankylosaurus',.01,.99,.93,.08, 695,-.10,1.02),
'corythosaurus':    ('wolf',19.3,1.14,1.85,'elk',2.7,.64,.62,.02, 598,.16,0),
'amargasaurus':     ('wolf',1.24,.65,2.16,'raven',3.76,.53,.51,.11, 535,-.19,0),
'iguanodon':        ('raven',1.34,.60,1.47,'stegosaurus',.52,.96,.72,.14, 430,-.10,0),
'ceratosaurus':     ('carnotaurus',.08,1.04,1.42,'lion',5.10,1.21,.91,.04, 780,-.20,1.22),
'gallimimus':       ('hawk',7.12,1.07,1.47,'oviraptor',3.03,1.26,.58,.13, 1710,-.16,0),
'pachyrhinosaurus': ('lion',5.86,.58,1.56,'ankylosaurus',0,.61,.87,.09, 385,-.17,0),
'baryonyx':         ('spinosaurus',.66,1.3,1.7,'raven',3.73,.58,.65,.04, 901,-.28,0),
'edmontonia':       ('wolf',5.13,.79,1.6,'lion',.56,.79,.81,.03, 325,.04,1.40),
'microraptor':      ('raven',.2,1.56,.94,'hawk',10.18,1.51,.72,.07, 1780,.19,.74),
'dracorex':         ('raven',4.24,.78,1.64,'lion',.6,1.43,.64,.07, 1210,-.13,0),
}
meter=pyln.Meter(sr)
def filterband(x,low,high):
    return signal.sosfilt(signal.butter(3,[low,high],fs=sr,btype='bandpass',output='sos'),x)
def balance(x):return x/(np.sqrt(np.mean(x*x))+1e-9)
def layer(name,off,rate,length,curve):
    file = next((here/'raw').glob(name+'.*'),here/'raw'/('roar-'+name+'.wav'))
    x,r=sf.read(file)
    if x.ndim>1:x=x.mean(axis=1)
    t=np.arange(round(length*sr))/sr
    u=t/length
    # Brief onset, a lifted middle, then a curved release. Preserve the recording's vibrato.
    speed=rate*(1+curve*u+.115*np.sin(np.pi*u)+.012*np.sin(37*t))
    source=off+np.cumsum(speed)/sr
    x=signal.sosfilt(signal.butter(4,min(.95,.94/max(speed)),output='sos'),x)
    y=np.interp(source*r,np.arange(len(x)),x,right=0)
    y=filterband(y,54,7900)
    y*=np.minimum(1,t/.047)*np.minimum(1,(length-t)/(.24*length))**1.5
    return balance(y)
for name,(a,x,v,d,b,y,w,g,delay,f,c,reply) in voices.items():
    main=layer(a,x,v,d,c)
    other=layer(b,y,w,d-delay,-.25*c)
    main[-len(other):]+=other*g
    call=main+.66*balance(filterband(main,f*.72,f*1.35))
    call=np.tanh(balance(call)*.48)
    if reply:
        response=signal.resample_poly(call,59,103)
        start=round(sr*reply)
        call=np.pad(call,(0,start+len(response)-len(call)))
        call[start:]+=response*.61
    # Early reflections and a short, diffuse, filtered tail.
    dry=np.pad(call,(0,sr//3))
    wet=dry.copy()
    for t,gain in [(.039,.117),(.064,.077),(.091,.045),(.135,.036),(.224,.019)]:
        wet+=np.roll(dry,int(sr*t))*gain
    wet=filterband(wet,55,9000)
    wet*=10**((-16.8-meter.integrated_loudness(wet))/20)
    wet*=min(1,.91/abs(wet).max())
    sf.write(out/('roar-'+name.strip()+'.wav'),wet,sr,subtype='PCM_16')
