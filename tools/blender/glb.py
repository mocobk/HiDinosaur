"""Minimal glTF 2.0 binary (.glb) writer.

Supports what the generated dinosaurs need: multiple mesh primitives, PBR materials with
embedded textures, vertex colours, a skin with inverse bind matrices, and morph targets.

No third-party dependency — the file is assembled by hand so that the exact set of features
used here is always in sync with `GLTFLoader` on the Swift side.
"""

import json
import struct

import numpy as np

# glTF component types
_FLOAT = 5126
_UNSIGNED_BYTE = 5121
_UNSIGNED_SHORT = 5123
_UNSIGNED_INT = 5125


class _Buffer:
    def __init__(self):
        self.data = bytearray()
        self.views = []
        self.accessors = []

    def _align(self, n=4):
        pad = (-len(self.data)) % n
        if pad:
            self.data.extend(b"\x00" * pad)

    def add_view(self, raw, target=None, stride=None):
        self._align()
        offset = len(self.data)
        self.data.extend(raw)
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(raw)}
        if target is not None:
            view["target"] = target
        if stride is not None:
            view["byteStride"] = stride
        self.views.append(view)
        return len(self.views) - 1

    def add_accessor(self, array, component_type, type_, target=None, minmax=False,
                     normalized=False):
        arr = np.ascontiguousarray(array)
        raw = arr.tobytes()
        stride = None
        if target is not None and arr.ndim == 2:
            stride = arr.shape[1] * arr.dtype.itemsize
        view = self.add_view(raw, target=target, stride=stride)
        acc = {
            "bufferView": view,
            "componentType": component_type,
            "count": int(arr.shape[0]),
            "type": type_,
        }
        if normalized:
            acc["normalized"] = True
        if minmax:
            flat = arr.reshape(arr.shape[0], -1)
            acc["min"] = [float(x) for x in flat.min(axis=0)]
            acc["max"] = [float(x) for x in flat.max(axis=0)]
        self.accessors.append(acc)
        return len(self.accessors) - 1


def _quat_from_euler_xyz(rx, ry, rz):
    cx, sx = np.cos(rx / 2), np.sin(rx / 2)
    cy, sy = np.cos(ry / 2), np.sin(ry / 2)
    cz, sz = np.cos(rz / 2), np.sin(rz / 2)
    # glTF quaternion order is (x, y, z, w)
    return [
        sx * cy * cz + cx * sy * sz,
        cx * sy * cz - sx * cy * sz,
        cx * cy * sz + sx * sy * cz,
        cx * cy * cz - sx * sy * sz,
    ]


class Mesh:
    """One primitive: geometry plus material and optional morph targets."""

    def __init__(self, name, positions, normals, indices, material=0,
                 uvs=None, colors=None, joints=None, weights=None, targets=None,
                 target_names=None):
        self.name = name
        self.positions = np.asarray(positions, dtype=np.float32)
        self.normals = np.asarray(normals, dtype=np.float32)
        self.indices = np.asarray(indices, dtype=np.uint32).reshape(-1)
        self.material = material
        self.uvs = None if uvs is None else np.asarray(uvs, dtype=np.float32)
        self.colors = None if colors is None else np.asarray(colors, dtype=np.float32)
        self.joints = None if joints is None else np.asarray(joints, dtype=np.uint8)
        self.weights = None if weights is None else np.asarray(weights, dtype=np.float32)
        # targets: list of (positions [N,3], normals [N,3] or None)
        self.targets = targets or []
        self.target_names = target_names or []


class Bone:
    def __init__(self, name, parent=None, translation=(0, 0, 0), rotation=(0, 0, 0, 1)):
        self.name = name
        self.parent = parent
        self.translation = [float(x) for x in translation]
        self.rotation = [float(x) for x in rotation]


class Material:
    def __init__(self, name, base_color=(1, 1, 1, 1), roughness=0.7, metallic=0.0,
                 texture=None, emissive=(0, 0, 0), double_sided=False,
                 normal_texture=None, mr_texture=None, normal_scale=1.0):
        self.name = name
        self.base_color = [float(x) for x in base_color]
        self.roughness = float(roughness)
        self.metallic = float(metallic)
        self.texture = texture              # (bytes, mime) base colour, or None
        self.normal_texture = normal_texture  # (bytes, mime) tangent-space normal, or None
        self.normal_scale = float(normal_scale)
        self.mr_texture = mr_texture        # (bytes, mime) G=roughness B=metalness, or None
        self.emissive = [float(x) for x in emissive]
        self.double_sided = double_sided


def write_glb(path, meshes, bones, materials, mesh_bone=None, generator="HiDinosaur dino-gen",
              extras=None):
    """Writes a skinned glTF.

    `mesh_bone` maps a mesh index to the node index that carries it (usually the armature
    root); every mesh is skinned to the same skeleton.

    `extras` is an optional dict written to the scene's `extras`, used to carry rig metadata
    (eyelid close angles, jaw range) so the runtime does not have to hardcode them.
    """
    buf = _Buffer()
    gltf = {
        "asset": {"version": "2.0", "generator": generator},
        "scene": 0,
        "scenes": [{"name": "Scene", "nodes": []}],
        "nodes": [],
        "meshes": [],
        "materials": [],
        "accessors": [],
        "bufferViews": [],
        "buffers": [],
    }
    images, textures, samplers = [], [], []

    # ---- materials
    for m in materials:
        pbr = {
            "baseColorFactor": m.base_color,
            "roughnessFactor": m.roughness,
            "metallicFactor": m.metallic,
        }
        entry = {"name": m.name, "pbrMetallicRoughness": pbr, "doubleSided": m.double_sided}
        if m.emissive != [0, 0, 0]:
            entry["emissiveFactor"] = m.emissive
        def add_image(raw, mime, label):
            view = buf.add_view(raw)
            images.append({"bufferView": view, "mimeType": mime, "name": f"{m.name}_{label}"})
            if not samplers:
                samplers.append({"magFilter": 9729, "minFilter": 9987,
                                 "wrapS": 10497, "wrapT": 10497})
            textures.append({"source": len(images) - 1, "sampler": 0})
            return len(textures) - 1

        if m.texture is not None:
            raw, mime = m.texture
            pbr["baseColorTexture"] = {"index": add_image(raw, mime, "base")}
        if m.mr_texture is not None:
            raw, mime = m.mr_texture
            pbr["metallicRoughnessTexture"] = {"index": add_image(raw, mime, "mr")}
        if m.normal_texture is not None:
            raw, mime = m.normal_texture
            scale = getattr(m, "normal_scale", 1.0)
            entry["normalTexture"] = {"index": add_image(raw, mime, "normal"),
                                      "scale": scale}
        gltf["materials"].append(entry)

    # ---- skeleton nodes
    node_index = {}
    for i, b in enumerate(bones):
        node = {"name": b.name, "translation": b.translation, "rotation": b.rotation}
        gltf["nodes"].append(node)
        node_index[i] = i
    for i, b in enumerate(bones):
        if b.parent is not None:
            gltf["nodes"][node_index[b.parent]].setdefault("children", []).append(i)

    # ---- meshes
    for mesh in meshes:
        attrs = {
            "POSITION": buf.add_accessor(mesh.positions, _FLOAT, "VEC3", target=34962,
                                         minmax=True),
            "NORMAL": buf.add_accessor(mesh.normals, _FLOAT, "VEC3", target=34962),
        }
        if mesh.uvs is not None:
            attrs["TEXCOORD_0"] = buf.add_accessor(mesh.uvs, _FLOAT, "VEC2", target=34962)
        if mesh.colors is not None:
            attrs["COLOR_0"] = buf.add_accessor(mesh.colors, _FLOAT, "VEC4", target=34962)
        if mesh.joints is not None:
            attrs["JOINTS_0"] = buf.add_accessor(mesh.joints, _UNSIGNED_BYTE, "VEC4",
                                                 target=34962)
        if mesh.weights is not None:
            attrs["WEIGHTS_0"] = buf.add_accessor(mesh.weights, _FLOAT, "VEC4", target=34962)
        prim = {"attributes": attrs, "material": mesh.material, "mode": 4}
        if mesh.indices.size:
            prim["indices"] = buf.add_accessor(mesh.indices, _UNSIGNED_INT, "SCALAR",
                                               target=34963)
        if mesh.targets:
            prim["targets"] = []
            for pos, nrm in mesh.targets:
                t = {"POSITION": buf.add_accessor(np.asarray(pos, np.float32), _FLOAT, "VEC3",
                                                  target=34962, minmax=True)}
                if nrm is not None:
                    t["NORMAL"] = buf.add_accessor(np.asarray(nrm, np.float32), _FLOAT, "VEC3",
                                                   target=34962)
                prim["targets"].append(t)
        entry = {"name": mesh.name, "primitives": [prim]}
        if mesh.target_names:
            entry["extras"] = {"targetNames": list(mesh.target_names)}
        gltf["meshes"].append(entry)

    # ---- skin
    joints = list(range(len(bones)))
    # World rest matrices are translations only (all bones are axis-aligned at rest), so the
    # inverse bind matrix of a bone is the inverse of its world translation.
    world = {}
    for i, b in enumerate(bones):
        t = np.array(b.translation, dtype=np.float64)
        if b.parent is not None:
            t = t + world[b.parent]
        world[i] = t
    ibm = np.zeros((len(bones), 16), dtype=np.float32)
    for i in range(len(bones)):
        m = np.eye(4, dtype=np.float32)
        m[0, 3], m[1, 3], m[2, 3] = -world[i]
        # glTF stores matrices column-major, so the row-major numpy array is transposed
        # before flattening. Getting this wrong collapses the mesh onto a plane.
        ibm[i] = m.T.reshape(-1)
    ibm_acc = buf.add_accessor(ibm, _FLOAT, "MAT4")
    gltf["skins"] = [{
        "name": "Armature",
        "joints": joints,
        "inverseBindMatrices": ibm_acc,
        "skeleton": 0,
    }]

    # ---- mesh nodes
    mesh_nodes = []
    for i, mesh in enumerate(meshes):
        gltf["nodes"].append({"name": mesh.name + "_node", "mesh": i, "skin": 0})
        mesh_nodes.append(len(gltf["nodes"]) - 1)
    gltf["scenes"][0]["nodes"] = [0] + mesh_nodes
    if extras:
        gltf["scenes"][0]["extras"] = extras

    # ---- assemble
    if images:
        gltf["images"] = images
        gltf["textures"] = textures
        gltf["samplers"] = samplers
    gltf["accessors"] = buf.accessors
    gltf["bufferViews"] = buf.views
    gltf["buffers"] = [{"byteLength": len(buf.data)}]

    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    json_bytes += b" " * ((-len(json_bytes)) % 4)
    bin_bytes = bytes(buf.data)
    bin_bytes += b"\x00" * ((-len(bin_bytes)) % 4)

    total = 12 + 8 + len(json_bytes) + 8 + len(bin_bytes)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total))
        f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
        f.write(json_bytes)
        f.write(struct.pack("<II", len(bin_bytes), 0x004E4942))
        f.write(bin_bytes)
    return total
