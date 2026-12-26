"""Re-open every source in Blender and check it against the exact shipped data."""
import bpy, sys, struct, json, hashlib
from pathlib import Path

root=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(Path(__file__).parent))
from roster import roster

art=root/'Art/Blender'
assets=root/'Sources/HiDinosaurCore/Resources/ModelsHD'
assert len(roster)==len(list(assets.glob('*.glb')))==len(list(art.glob('*.blend')))==30
rows=[]
for name in roster:
    bpy.ops.wm.open_mainfile(filepath=str(art/(name+'.blend')))
    obj=bpy.data.objects[name]
    rig=obj.modifiers['Pose'].object
    assert rig.type=='ARMATURE' and obj.data.uv_layers.active
    tex=next(n.image for n in obj.active_material.node_tree.nodes if n.type=='TEX_IMAGE')
    paint=(art/(name+'.png')).read_bytes()
    assert tex.packed_file and list(tex.size)==[1024,1024] and tex.packed_file.data==paint
    model=(assets/f'gen-{name}.glb').read_bytes()
    magic,v,size,n,kind=struct.unpack_from('<4s4I',model)
    assert magic==b'glTF' and size==len(model) and v==2
    g=json.loads(model[20:20+n])
    binary=model[28+n:]
    def read(index):
        view=g['bufferViews'][index]
        start=view['byteOffset']
        return binary[start:start+view['byteLength']]
    assert read(g['images'][0]['bufferView'])==paint
    primitive=g['meshes'][0]['primitives'][0]
    at=primitive['attributes']
    vertices=g['accessors'][at['POSITION']]['count']
    assert vertices>=20000 and all(g['accessors'][at[key]]['count']==vertices for key in ('NORMAL','TEXCOORD_0','JOINTS_0','WEIGHTS_0'))
    assert {g['nodes'][i]['name'] for i in g['skins'][0]['joints']} == set(rig.data.bones.keys())
    png=(assets/f'gen-{name}.png').read_bytes()
    assert struct.unpack_from('>II',png,16)==(960,960)
    previews=list((assets/'Swivel').glob(name+'-*.png'))
    assert len(previews)==len({hashlib.sha256(f.read_bytes()).hexdigest() for f in previews})==18
    rows.append(dict(name=name, vertices=vertices, triangles=g['accessors'][primitive['indices']]['count']//3,
                     bones=len(rig.data.bones),geometrySHA256=hashlib.sha256(read(g['accessors'][at['POSITION']]['bufferView'])).hexdigest(),
                     atlasSHA256=hashlib.sha256(paint).hexdigest()))
assert len({r['geometrySHA256'] for r in rows})==len({r['atlasSHA256'] for r in rows})==30
(root/'docs/asset-audit.json').write_text(json.dumps(rows,indent=2)+'\n')
print('Validated all',len(rows),'sources, skin textures, rigs, models, portraits and 540 frames')
