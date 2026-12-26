"""Blender sculpt, paint, rig, Cycles portrait and GLB export. Run via Scripts/render.sh."""
import sys, math, bpy, bmesh, numpy as np
from pathlib import Path
from math import sin, cos, pi, sqrt, radians
from mathutils import Vector, Matrix
here = Path(__file__).resolve().parent
sys.path.insert(0,str(here))
from glb import Material, Bone, Mesh, write_glb
from roster import roster

art=here.parents[1] / 'Art/Blender'
out=here.parents[1] / 'Sources/HiDinosaurCore/Resources/ModelsHD'
def rgb(h):
    return np.array(list(bytes.fromhex(h)))/255.

def paint():
    """UV atlas. Rings run from back seam through chest, bottom to top."""
    global image
    base,ink,accent=map(rgb,palette.split())
    cream=rgb('FFF0BD')
    colors=[base,base,base,base,ink,accent,cream,rgb('FFF9E4'),
            rgb('30192B'),rgb('FF697B'),rgb('1B1626'),rgb('FFFFFF'),
            rgb('9A4C24'),rgb('F88364'),rgb('893443'),rgb('493750')]
    pixels=np.ones((1024,1024,4),np.float32)
    y,x=np.mgrid[0:256,0:256]/255
    u,v=(x-.025)/.95,(y-.025)/.95
    f=abs(u-.5)*2
    rng=np.random.default_rng(list(roster).index(name)+31)
    for k,c in enumerate(colors):
        tile=np.broadcast_to(c,(256,256,3)).copy()
        def wash(color,a):
            a=np.clip(a,0,1)[:,:,None]
            tile[:]=tile*(1-a)+color*a
        def dot(color,a,b,r,s,power=1):
            wash(color,(1.05-((f-a)/r)**2-((v-b)/s)**2)*14*power if power==1 else np.clip((1-((f-a)/r)**2-((v-b)/s)**2)*8,0,1)*power)
        if k<4:
            wash(ink, .33*(1-v)**2+.08*f)
            wash(cream, .14*v*(1-f))
            if k==0: # skull, temple spots and forehead stripes
                wave=np.cos(f*16+.45)*.065
                wash(ink, np.clip((v-.84+wave+.19*f)*42,0,1)*.58)
                for i in range(17):
                    dot(cream if i%3 else ink,rng.uniform(.43,.95),rng.uniform(.32,.76),rng.uniform(.009,.026),rng.uniform(.017,.046),.48)
                for a,b,r in [(.13,.385,.017),(.175,.36,.012),(.10,.35,.010)]:
                    dot(cream,a,b,r,r*1.49,.56)
            if k==1:
                wash(ink,np.clip((f-.68+.12*np.sin(v*22))*28,0,1)*.77)
                for i in range(14):
                    dot(cream if i%2 else ink, rng.uniform(.3,.56),rng.uniform(.2,.75),rng.uniform(.01,.03),rng.uniform(.015,.04),.6)
                bib=(.252-.19*(v-.42)**2-f)*110
                wash(cream*(.97+.03*np.cos(v*46))[:,:,None],bib)
            if k==2:
                wash(ink,np.clip((np.cos(31*v+f*3)+.26)*8,0,1)*.68)
                wash(cream,(f-.74)*55)
            if k==3:
                wash(ink,np.clip((np.cos(18*v+f*4)-.2)*9,0,1)*.42*np.clip((f-.4)*5,0,1))
            # Fine grain and a subtle pebbled hide.
            tile+=rng.normal(0,.006,(256,256,1))
            tile+=.009*(np.cos(u*222+np.cos(v*151))*np.cos(v*129))[:,:,None]
        if k in (4,5,6,7):
            wash(c*.62,.8*(1-v)**2)
            wash(rgb('FFF5B1'),.35*v**3)
        if k==12:
            wash(colors[10],np.clip(v*2-.2,0,1))
        j,i=divmod(k,4)
        pixels[j*256:(j+1)*256,i*256:(i+1)*256,:3]=np.clip(tile,0,1)
    image=bpy.data.images.new(name+' • Painted hide',1024,1024,alpha=False)
    image.pixels.foreach_set(pixels.ravel())
    image.filepath_raw=str(art/(name+'.png'))
    image.file_format='PNG'
    image.save()
    image.pack()

def bco(p):
    return p[0],-p[2],p[1]

def bone(label,point,parent='body'):
    pivots[label]=Vector(point)
    parents[label]=parent

def point(p,role):
    if role=='head' or parents.get(role)=='head':
        slim={'wing':.67,'bary':.55,'spino':.45,'galli':.37,'raptor':.25,'ovi':.2,'tri':.2,'styra':.2,'pachyr':.2}.get(kind,0)
        narrow=1-slim*max(0,min(1,(p[2]-1.25)*1.7))*max(0,min(1,(2.66-p[1])*6))
        return Vector((p[0]*width*narrow,p[1]-2.1,p[2]-.50))*hs+neck
    return Vector(p)

def patch(role,k,n,m,fn):
    off=len(verts)
    for j in range(m+1):
        for i in range(n+1):
            a,t=i/n,j/m
            verts.append(bco(point(fn(a,t),role)))
            UV.append(((k%4+.025+.95*a)/4,(k//4+.025+.95*t)/4))
            groups[role].append(len(verts)-1)
            if i*j:
                b=off+j*(n+1)+i
                faces.append((b-n-2,b-n-1,b,b-1))

def oval(role,k,c,r,rx=0,rz=0,ry=0,n=20,m=13):
    rot=Matrix.Rotation(rx,3,'X')@Matrix.Rotation(ry,3,'Y')@Matrix.Rotation(rz,3,'Z')
    def sample(a,t):
        h=(t-.5)*3.14
        l=(a-.5)*2*pi
        return Vector(c)+rot@Vector((r[0]*cos(h)*sin(l),r[1]*sin(h),r[2]*cos(h)*cos(l)))
    patch(role,k,n,m,sample)

def spline(points,t):
    z=t*(len(points)-1)
    j=min(int(z),len(points)-2)
    f=z-j
    a,b,c,d=[points[max(0,min(len(points)-1,j+i))] for i in (-1,0,1,2)]
    return b+.5*f*(c-a+f*(2*a-5*b+4*c-d+f*(-a+3*b-3*c+d)))

def loft(role,k,rows,smile=0,n=48,power=1):
    rows=list(map(Vector,rows))
    def sample(a,t):
        h,w,d,z=spline(rows,t)
        th=(a-.5)*2*pi
        x=math.copysign(abs(sin(th))**power,sin(th))
        q=math.copysign(abs(cos(th))**power,cos(th))
        return w*x,h+smile*x**4*(max(0,1-t*1.8) if role=='head' else t),z+d*q
    patch(role,k,n,(len(rows)-1)*4,sample)

def tube(role,k,rows,flat=1,n=16):
    rows=list(map(Vector,rows))
    def sample(a,t):
        p=spline(rows,t)
        vec=(spline(rows,min(1,t+.0001))-spline(rows,max(0,t-.0001))).xyz.normalized()
        side=vec.cross(axis).normalized()
        norm=side.cross(vec)
        angle=(a-.5)*2*pi
        return p.xyz+(norm*cos(angle)+side*sin(angle)*flat)*max(.0001,p.w)
    tangent=(rows[-1]-rows[0]).xyz.normalized()
    axis=Vector((0,1,0)) if abs(tangent.y)<.65 else Vector((0,0,1))
    patch(role,k,n,(len(rows)-1)*4,sample)

def horn(role,k,b,t,r,bend=(0,0,0),flat=1):
    start,tip=Vector(b),Vector(t)
    path=[(*start.lerp(tip,i)+Vector(bend)*sin(i*pi),r*f) for i,f in [(-.15,.01),(0,.92),(.2,1),(.7,.53),(.94,.22),(1,.001)]]
    tube(role,k,path,flat,12)

def face():
    bone('head',neck-Vector((0,0,.32 if kind in ('tri','styra','pachyr') else 0)))
    bone('jaw',point((0,2.09,.675),'head'),'head')
    # The continuous skull broadens into a soft rectangular muzzle.
    d=length
    beak=kind in ('wing','ovi','claw','galli','micro','tri','styra','pachyr')
    nose=.65 if beak else (.74 if kind in ('bary','spino') else .98)
    l=1.0+d*.78
    slim=kind in ('wing','bary','spino','galli','raptor')
    w=.75*nose
    loft('head',0,[(2.08,.001,.001,.8),(2.075,w*.86,(l-.04)/2,.5*l),
        (2.11,.72,l/2,l/2-.093),(2.235,.839,l/2+.085,l/2-.114),
        (2.401,.864,l/2+.14,l/2-.16),(2.518,.81,.835,.605),
        (2.57,.81,.75,.46),(2.83,.79,.70,.43),(3.05,.68,.56,.43),
        (3.22,.42,.34,.43),(3.28,.001,.001,.43)],.13,n=64,power=.87)
    # Rounded nose bridge, sockets, tongue and parted lips.
    end=l-.06
    loft('jaw',6,[(1.76,.002,.002,1.04),(1.81,.412*nose,.35*d,1.04),(1.9,w*.88,.47*d+.1,1.04),
        (2.005,w*.913,.60*d+.045,1.04),(2.025,w*.86,.60*d,1.04),(1.99,.001,.001,1.04)],.113,power=.89)
    loft('jaw',8,[(1.96,.002,.002,1),(2.018,w*.84,.59*d+.035,1.04),(2.05,w*.835,.59*d+.02,1.04),(2.06,.001,.001,1)],.106,power=.9)
    oval('head',8,(0,2.09,1.05),(w*.96,.06,d*.655),n=32)
    oval('jaw',14,(0,2.089,.879),(.52,.177,.288))
    oval('jaw',9,(0,2.084,1.222),(.45*nose,.105,.35*d),n=32)
    if beak:
        oval('head',5,(0,2.238,l-.18),(.50,.185,.35),rx=.12,n=32)
    if kind in ('rex','compy','spino','bary','allo','dilo','cerato','carno','raptor','draco','micro'):
        for s in [-1,1]:
            for j,a in enumerate([.19,.47,.76,1.08,1.4]):
                x=s*w*.862*sin(a)
                z=1.04+d*.595*cos(a)
                h=2.079+.09*sin(a)**4
                horn('head',7,(x,h,z),(x,h-(.17 if j==2 else .119),z-.035),.074)
    for s,side in [(1,'L'),(-1,'R')]:
        eye='eye'+side
        c=Vector((s*.466,2.744,1.007))
        for part in [eye,'lidU'+side,'lidL'+side,'brow'+side]:
            bone(part,point(c,'head'),'head')
        oval('head',3,c+Vector((s*.013,.022,-.099)),(.353,.347,.261),n=36,m=20)
        oval(eye,11,c,(.27,.27,.27),n=32,m=20)
        # Spherical iris inlays have a fixed clearance above the sclera. The
        # lids can travel over both, including the glints, without z fighting.
        for k,r,span in [(10,.274,.835),(12,.278,.762),(10,.282,.61)]:
            def iris(a,t):
                angle=(a-.5)*2*pi
                lat=span*(1-t*.999)
                local=Vector((sin(lat)*sin(angle),sin(lat)*cos(angle),cos(lat)))
                return c+Matrix.Rotation(.123*s,3,'Y')@local*r
            patch(eye,k,40,9,iris)
        for x,y,z,r in [(-.028,.087,.27,.054),(.10,-.049,.284,.022)]:
            oval(eye,11,c+Vector((s*.035+x,y,z-.017)),(r,r,r),n=14,m=10)
        for vert,sign,angle in [('U',1,66),('L',-1,63)]:
            def shell(a,t):
                lon=(a-.5)*pi*.93
                lat=radians(angle+100*t)*sign
                return c+Vector((sin(lon),cos(lon)*sin(lat),cos(lon)*cos(lat)))*.309
            patch('lid'+vert+side,0,28,14,shell)
        tube('brow'+side,4,[(s*.269,3.035,1.02,.001),(s*.32,3.082,1.01,.04),(s*.44,3.114,.96,.052),(s*.56,3.068,.915,.037),(s*.59,3.033,.904,.001)],n=12)
        # Nostrils and little peach cheeks.
        if not beak:
            oval('head',4,(s*.256,2.442,l-.079),(.062,.047,.025),rx=-.40,ry=s*.30)
            oval('head',15,(s*.256,2.448,l-.065),(.044,.032,.017),rx=-.40,ry=s*.30)
        oval('head',13,(s*.786,2.410,1.063),(.16,.068,.060),ry=s*1.11)
        for j in range(3):
            oval('head',6,(s*(.804+j*.018),2.46+(j%2)*.055,.80-.102*j),(.031,.036,.037),n=10,m=7)

def anatomy():
    bone('body',(0,1,0),None)
    bone('tail',(0,.93,-.56))
    quad=kind in ('tri','styra','pachyr','brach','diplo','amarg','stego','kentro','anky','edmon')
    swim=kind=='flipper'
    long=kind in ('brach','diplo','amarg','flipper','galli')
    z=.43 if quad else .05
    bulk=1.13 if quad else 1
    loft('body',1,[(.37,.001,.002,0),(.42,.38,.52*bulk,0),(.66,.66,.78*bulk,-.03),
        (1,.735,.87*bulk,-.066),(1.33,.675,.79*bulk,0),(1.61,.54,.604*bulk,.11),
        (1.93,.395,.39,.30),(2.135,.002,.002,.43)],n=56)
    tube('body',3,[(0,1.31,.2,.36),(0,1.68,.264+z*.46,.405),(0,neck.y-.07,neck.z-.07,.33 if long else .376),(0,neck.y+.16,neck.z,.17)])
    tube('tail',2,[(0,.97,-.36,.27),(0,.95,-.67,.494),(.04,.81,-1.17,.36),(.18,.72,-1.72,.22),(.38,.86,-2.22,.139),(.56,1.092,-2.56,.065),(.603,1.22,-2.62,.002)],n=32)
    for s,side in [(1,'L'),(-1,'R')]:
        leg,arm='leg'+side,'arm'+side
        x=s*.51
        bone(leg,(x,.865,-z))
        bone(arm,(s*.548,1.33,.39+z*.41))
        if swim:
            for role,p in [(leg,-.55),(arm,.50)]:
                tube(role,3,[(x,1,p,.10),(s*.825,.8,p-.14,.34),(s*1.30,.61,p-.53,.26),(s*1.53,.584,p-.93,.001)],flat=.26)
            continue
        oval(leg,3,(x,.701,-z),(.372,.49,.419),n=32,m=18)
        oval(leg,3,(x,.371,-.044-z),(.27,.34,.27),n=24)
        for r,f,q in [(leg,.20-z,x)]+([(arm,.78,s*.49)] if quad else []):
            oval(r,3,(q,.2,f),(.364,.221,.46),n=28)
            for j in range(-1,2):
                oval(r,7,(q+.185*j,.135,f+.393-.045*abs(j)),(.099,.12,.163),rx=.25)
        if quad:
            tube(arm,3,[(s*.411,1.39,.45,.11),(x,1.09,.54,.311),(x,.7,.52,.266),(x,.27,.595,.247),(x,.13,.63,.02)])
        elif kind=='wing':
            tube(arm,5,[(s*.48,1.26,.29,.04),(s*.84,1.38,.1,.50),(s*1.35,1.6,.08,.45),(s*1.82,1.74,-.19,.35),(s*2.08,1.77,-.62,.008)],.14)
            tube(arm,3,[(s*.45,1.39,.38,.10),(s*.94,1.47,.51,.14),(s*1.43,1.63,.488,.115),(s*1.87,1.78,.048,.066),(s*2.08,1.77,-.62,.002)])
        else:
            tube(arm,3,[(s*.47,1.42,.31,.044),(s*.632,1.335,.427,.207),(s*.80,1.088,.517,.165),(s*.86,1.034,.729,.145),(s*.877,.966,.841,.112),(s*.866,.94,.90,.004)],n=22)
            for j in [-1,1] if kind in ('rex','carno') else [-1,0,1]:
                size=.51 if kind=='claw' else (.28 if kind in ('bary','igu') and j==-1 else .125)
                a=s*(.88+.078*j)
                horn(arm,7,(a,.973,.824),(a+s*size*.23,.90-size,.9+size*.52),.069,(0,.033,.048))
    face()

def details():
    if kind in ('rex','carno','cerato','compy','igu','galli','draco'):
        for j in range(5):
            h=3.24-.054*j*j
            z=.56-.20*j
            horn('head',5,(0,h-.08,z),(0,h+.195,z-.126),.136,flat=.76)
        for j in range(6):
            a=j/5
            horn('tail',5,(.36*a,[1.28,1.11,.91,.81,.80,.885][j],-.71-1.53*a),(.36*a,[1.7,1.47,1.29,1.16,1.10,1.13][j],-.83-1.53*a),.14-.073*a,flat=.58)

    if kind in ('tri','styra','pachyr'):
        # Scalloped frill with an inset, curved arc of perimeter studs.
        oval('head',4,(0,2.763,-.062),(1.075,1.088,.243),rx=-.34,n=54,m=32)
        oval('head',5,(0,2.766,-.007),(1.015,1.01,.245),rx=-.34,n=54,m=32)
        for j in range(-6,7):
            a=j*pi/10
            x,y,z=sin(a),cos(a),-.30*cos(a)
            if kind=='styra':
                horn('head',7,(x*.953,2.76+.92*y,z-.08),(1.41*x,2.76+1.54*y,z-.34),.128)
            else:
                oval('head',7 if j%2 else 5,(x*1.02,2.76+.99*y,z-.058),(.135,.131,.109))
            oval('head',4,(x*.88,2.77+.83*y,z+.155),(.075,.089,.064))
        if kind=='tri':
            for s in [-1,1]:
                horn('head',7,(.46*s,3.10,.69),(.57*s,3.804,1.15),.167,(s*.055,0,-.05))
        if kind=='pachyr':
            oval('head',5,(0,2.54,1.47),(.33,.225,.224))
            for s in [-1,1]:
                horn('head',4,(s*.31,3.42,.02),(s*.2,3.985,.52),.143)
        else:
            horn('head',7,(0,2.41,1.53),(0,2.81 if kind=='tri' else 3.16,1.79),.137)
    if kind in ('stego','kentro','spino','amarg','diplo','bary'):
        for j in range(9):
            a=j/8
            height=[1.96,1.78,1.65,1.46,1.28,1.08,.93,.85,.857][j]
            size=[.34,.48,.56,.62,.56,.45,.36,.25,.18][j]
            z=.1-.28*j
            role='tail' if j>=4 else 'body'
            x=.025*max(0,j-3)**1.56
            if kind in ('stego','spino','bary'):
                size*=1.48 if kind=='spino' else .57 if kind=='bary' else 1
                if kind=='spino':
                    oval(role,4,(x,height+size*.36,z),(.10,size*.98,.33),rx=-.3)
                oval(role,5,(x,height+size*.34,z),(.122,size*(1.18 if kind=='spino' else .95),.317 if j<7 else .165),rx=-.34,n=20)
            elif kind=='diplo':
                horn(role,5,(x,height-.1,z),(x,height+.153,z-.128),.09)
            else:
                for s in [-1,1]:
                    horn(role,5,(x+s*.079,height-.095,z),(x+s*size*.757,height+size,z-.21),.115)
        if kind in ('kentro','stego'):
            for s in [-1,1]:
                for a in [0,.225]:
                    horn('tail',7,(.398+a*.7,.9+a*.94,-2.26-a),(s*.394+.41+a*.6,1.213+a,-2.39-a),.088)
        if kind=='amarg':
            for j in range(5):
                for s in [-1,1]:
                    horn('body',5,(s*.159,1.64+j*.155,.18+j*.142),(s*.325,2.03+j*.166,-.49+j*.15),.108)
    if kind in ('anky','edmon'):
        oval('body',4,(0,1.29,-.276),(.846,.57,1.03),rx=.23,n=38,m=18)
        for j in range(-2,3):
            for i in range(-2,3):
                a=i*.503
                f=1-j*j*.052
                z=-.26+j*.327
                x=.8*sin(a)*f
                y=1.26+.578*cos(a)*f+.088*j
                oval('body',5 if (j+i)%2 else 3,(x,y,z),(.202,.121,.226),rz=-a,rx=.22,n=14,m=9)
                if kind=='edmon' or abs(i)==2:
                    horn('body',7,(x,y,z),(x*1.54,y+.28,z-.12),.115)
        if kind=='anky':
            for s in [-1,1]:
                oval('tail',4,(.53+s*.12,1.075,-2.53),(.224,.192,.298))
        for s in [-1,1]:
            horn('head',6,(s*.7,2.83,.31),(s*1.02,3.09,-.012),.168)
            horn('head',6,(s*.71,2.32,.485),(s*1.064,2.325,.22),.114)
    if kind in ('carno','allo','draco'):
        for s in [-1,1]:
            tip=(s*1.1,3.449,.455) if kind=='carno' else (s*.79,3.304,.985)
            horn('head',5,(s*.517,3.024,.59),tip,.203,(s*.062,.043,-.033))
            if kind=='draco':
                for j in range(4):
                    horn('head',7,(s*.68,2.52+j*.173,.245),(s*(1.05-j*.051),2.48+j*.357,-.285),.138)
    if kind=='cerato':
        horn('head',5,(0,2.46,1.497),(0,2.91,1.641),.159,flat=.74)
    if kind=='dome':
        oval('head',5,(0,3.08,.379),(.65,.556,.66),n=36,m=22)
        for j in range(16):
            a=j*pi/8
            oval('head',6,(.667*sin(a),3.125,.377+.68*cos(a)),(.117,.119,.107),n=14)
    if kind in ('ovi','cory','dilo','wing','para','brach','flipper'):
        if kind=='para':
            tube('head',5,[(0,3.067,.839,.14),(0,3.266,.525,.225),(0,3.254,-.12,.209),(0,3.02,-.84,.153),(0,2.91,-1.02,.003)],n=25)
            tube('head',6,[(0,3.28,.59,.03),(0,3.43,.43,.082),(0,3.415,-.16,.054),(0,3.114,-.818,.02)])
        if kind=='cory':
            oval('head',5,(0,3.15,.308),(.264,.68,.703),n=32,m=22)
            oval('head',4,(0,3.229,.308),(.293,.415,.4))
        if kind=='ovi':
            oval('head',5,(0,3.102,.511),(.244,.536,.464),rx=-.43)
        if kind=='brach':
            oval('head',3,(0,3.15,.492),(.428,.335,.4))
            for s in [-1,1]:
                oval('head',4,(s*.139,3.38,.734),(.059,.048,.056))
        if kind=='dilo':
            for s in [-1,1]:
                oval('head',5,(s*.275,3.21,.481),(.119,.447,.638),rz=-s*.25,rx=-.263,n=26,m=16)
        if kind=='wing':
            horn('head',5,(0,3.044,.433),(0,3.64,-1.066),.269,flat=.65)
        if kind=='flipper':
            for s in [-1,1]:
                for j in range(3):
                    oval('head',5,(s*.783,2.505+j*.16,.159),(.345,.129,.175),rz=.448*s,ry=s*.59)
    if kind in ('raptor','micro','galli','claw','compy','ovi'):
        for j in range(-2,3):
            size=.428 if kind=='compy' else .27 if kind=='ovi' else .656
            oval('head',5 if j%2==0 else 4,(j*.20,3.195-abs(j)*.06,.249),(.121,.157,size-.076*abs(j)),rx=.584,ry=-j*.24)
        for s,side in [(1,'L'),(-1,'R')]:
            if kind in ('raptor','micro'):
                horn('leg'+side,15,(s*.299,.153,.486),(s*.305,.502,.72),.093,(0,-.053,.092))
            if kind in ('micro','claw','ovi'):
                for j in range(6):
                    oval('arm'+side,5 if j%2 else 4,(s*(.85+j*.035),1.315-j*.095,.296+j*.046),(.106,.103,.57-j*.038),rx=-.31,ry=-s*.48)

def build():
    global obj
    mesh=bpy.data.meshes.new(name)
    mesh.from_pydata(verts,[],faces)
    mesh.update()
    obj=bpy.data.objects.new(name,mesh)
    scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active=obj
    obj.select_set(True)
    layer=mesh.uv_layers.new(name="Hide")
    for loop in mesh.loops:
        layer.data[loop.index].uv=UV[loop.vertex_index]
    for role,indices in groups.items():
        obj.vertex_groups.new(name=role).add(indices,1,'REPLACE')
    bm=bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.remove_doubles(bm,verts=list(bm.verts),dist=.00003)
    edges=[e for e in bm.edges if e.is_boundary]
    bmesh.ops.holes_fill(bm,edges=edges,sides=80)
    bmesh.ops.recalc_face_normals(bm,faces=list(bm.faces))
    for f in bm.faces: f.smooth=True
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()
    mat=bpy.data.materials.new('Sherbet • '+name)
    mat.use_nodes=True
    tree=mat.node_tree
    bsdf=next(n for n in tree.nodes if n.type=='BSDF_PRINCIPLED')
    bsdf.inputs['Roughness'].default_value=.42
    tex=tree.nodes.new('ShaderNodeTexImage')
    tex.image=image
    tex.location=(-420,290)
    tree.links.new(tex.outputs[0],bsdf.inputs['Base Color'])
    mesh.materials.append(mat)
    rig=bpy.data.armatures.new('Puppet')
    arm=bpy.data.objects.new('Puppet',rig)
    scene.collection.objects.link(arm)
    bpy.context.view_layer.objects.active=arm
    bpy.ops.object.mode_set(mode='EDIT')
    bones=[]
    for role,p in pivots.items():
        b=rig.edit_bones.new(role)
        b.head=bco(p)
        b.tail=b.head+Vector((0,0,.2))
        parent=parents[role]
        if parent: b.parent=rig.edit_bones[parent]
        bones.append(Bone(role,list(pivots).index(parent) if parent else None,p-pivots.get(parent,Vector((0,0,0)))))
    bpy.ops.object.mode_set(mode='OBJECT')
    obj.modifiers.new('Pose','ARMATURE').object=arm
    # Preserve UV seams while sharing smooth normals across them.
    mesh.calc_loop_triangles()
    verts2=[]; normals=[]; uvs=[]; indices=[]; weights=[]; joints=[]
    lookup={}
    uv=mesh.uv_layers.active.data
    for tri in mesh.loop_triangles:
        for i in tri.loops:
            v=mesh.vertices[mesh.loops[i].vertex_index]
            u,w=uv[i].uv
            key=(v.index,u,w)
            if key not in lookup:
                lookup[key]=len(verts2)
                verts2.append((v.co.x,v.co.z,-v.co.y))
                normals.append((v.normal.x,v.normal.z,-v.normal.y))
                uvs.append((u,1-w))
                role=obj.vertex_groups[v.groups[0].group].name
                joints.append((list(pivots).index(role),0,0,0))
                weights.append((1.,0.,0.,0.))
            indices.append(lookup[key])
    glb=Mesh(name,verts2,normals,indices,uvs=uvs,joints=joints,weights=weights)
    skin=Material(name,roughness=.51,texture=((art/(name+'.png')).read_bytes(),'image/png'))
    write_glb(out/('gen-'+name+'.glb'),[glb],bones,[skin],generator='HiDinosaur • Blender '+bpy.app.version_string,
        extras=dict(lidCloseDegreesUpper=67,lidCloseDegreesLower=64,jawOpenDegrees=28))
    print(name,len(verts2),len(indices)//3,flush=True)
    return arm

def light(pt,color,power,size):
    data=bpy.data.lights.new('Softbox','AREA')
    data.energy=power
    data.color=color
    data.shape='DISK'
    data.size=size
    o=bpy.data.objects.new('Softbox',data)
    scene.collection.objects.link(o)
    o.location=pt
    o.rotation_euler=(Vector((0,0,1.5))-o.location).to_track_quat('-Z','Y').to_euler()

def render(arm):
    world=bpy.data.worlds.new('Daylight')
    world.use_nodes=True
    world.node_tree.nodes.get('Background').inputs[0].default_value=(.35,.39,.52,1)
    scene.world=world
    light((-3,-5,7),(1,.92,.76),440,4.4)
    light((4,-3,4),(.72,.88,1),130,3.5)
    light((2,3,5),(1,.85,.55),610,2.7)
    light((-3,0,1),(.51,.84,1),56,2.5)
    scene.render.engine='CYCLES'
    scene.view_settings.view_transform='Khronos PBR Neutral'
    scene.cycles.samples=16
    scene.cycles.use_denoising=True
    scene.cycles.max_bounces=4
    scene.render.film_transparent=True
    scene.render.resolution_x=scene.render.resolution_y=960
    scene.render.resolution_percentage=100
    scene.render.image_settings.file_format='PNG'
    scene.render.image_settings.color_mode='RGBA'
    cam=bpy.data.objects.new('Portrait',bpy.data.cameras.new('Portrait'))
    scene.collection.objects.link(cam)
    scene.camera=cam
    cam.data.type='ORTHO'
    cam.location=(6.6,-8.2,3.24)
    cam.rotation_euler=(Vector((0,0,1.54))-cam.location).to_track_quat('-Z','Y').to_euler()
    def pose(part,x=0,y=0,z=0):
        p=arm.pose.bones[part]
        p.rotation_mode='XYZ'
        p.rotation_euler=tuple(map(radians,(x,y,z)))
    pose('jaw',16 if kind!='wing' else 10)
    pose('head',-4,11,-3)
    pose('tail',0,9)
    if kind in ('rex','carno','dilo','ovi','claw','compy','galli','raptor','micro','cerato','allo','bary','draco'):
        pose('armL',-32,5,18)
        pose('armR',-27,-12,-13)
        pose('legR',-9)
    bpy.context.view_layer.update()
    # Frame the posed mesh, including the tallest horns and the tip of the tail.
    evaluated=obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    inv=cam.matrix_world.inverted()
    bounds=np.array([tuple(inv@v.co)[:2] for v in evaluated.data.vertices])
    low,high=bounds.min(0),bounds.max(0)
    cam.data.ortho_scale=max(high-low)*1.055
    center=(high+low)*.5
    cam.location+=cam.matrix_world.to_3x3()@Vector((center[0],center[1],0))
    scene.render.filepath=str(out/('gen-'+name+'.png'))
    bpy.ops.wm.save_as_mainfile(filepath=str(art/(name+'.blend')),compress=True)
    bpy.ops.render.render(write_still=True)

if __name__=='__main__':
    from collections import defaultdict
    for name in (sys.argv[sys.argv.index('--')+1:] or roster):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.context.preferences.filepaths.save_version=0
        scene=bpy.context.scene
        kind,palette,length,width,hs=roster[name]
        verts=[]; faces=[]; UV=[]; groups=defaultdict(list)
        pivots={}; parents={}
        neck=Vector((0,{'brach':2.87,'diplo':2.64,'amarg':2.49,'flipper':2.69,'galli':2.55,'stego':1.76,'anky':1.76,'edmon':1.76,'kentro':1.78}.get(kind,2.10),
                        .98 if kind in ('brach','diplo','amarg','tri','styra','stego','anky','edmon','kentro','pachyr') else .49))
        paint()
        anatomy()
        details()
        render(build())
