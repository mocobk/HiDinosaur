"""Render a small, bounded loop from each rig's portrait pose for the selection carousel."""
import bpy, sys, math
from pathlib import Path
from mathutils import Vector, Matrix
root=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(Path(__file__).parent))
from roster import roster
out=root / 'Sources/HiDinosaurCore/Resources/ModelsHD/Swivel'
out.mkdir(exist_ok=True)
for name in (sys.argv[sys.argv.index('--')+1:] or roster):
    bpy.ops.wm.open_mainfile(filepath=str(root/'Art/Blender'/(name+'.blend')))
    scene=bpy.context.scene
    scene.render.resolution_x=scene.render.resolution_y=240
    scene.cycles.samples=4
    scene.cycles.max_bounces=2
    scene.render.use_persistent_data=True
    cam=scene.camera
    rest=cam.matrix_world.copy()
    for i in range(18):
        theta=math.radians(-27+32*i/17)
        cam.matrix_world=Matrix.Rotation(theta,4,'Z')@rest
        cam.data.ortho_scale=max(4.32,cam.data.ortho_scale)
        scene.render.filepath=str(out/(name+'-%02d.png'%i))
        bpy.ops.render.render(write_still=True)
