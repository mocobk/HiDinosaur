import Foundation
import AppKit
import SceneKit
import simd
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

// Verifies that the generated model's eyes and mouth animate *as geometry*:
// the eyelids slide over the eyeballs and the jaw rotates around its hinge.
//
// usage: hidinosaur-face-probe <glb> <out-dir>

setvbuf(stdout, nil, _IONBF, 0)

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: hidinosaur-face-probe <glb> <out-dir>\n".utf8))
    exit(2)
}
let glbPath = args[0]
let outDir = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let loaded = try GLTFLoader.load(contentsOf: URL(fileURLWithPath: glbPath))
print("nodes: \(loaded.nodes.compactMap(\.name).joined(separator: ", "))")

// Collect the skinned meshes and their bones by name.
var meshes: [SCNNode] = []
var bones: [String: SCNNode] = [:]
for node in loaded.nodes {
    if node.geometry != nil { meshes.append(node) }
    if let name = node.name, node.geometry == nil { bones[name] = node }
}
print("meshes=\(meshes.count) bones=\(bones.keys.sorted().joined(separator: ","))")

let container = loaded.root
let scene = SCNScene()
scene.rootNode.addChildNode(container)
scene.background.contents = NSColor(calibratedWhite: 0.93, alpha: 1)

let ambient = SCNNode()
let al = SCNLight(); al.type = .ambient; al.intensity = 650
ambient.light = al
scene.rootNode.addChildNode(ambient)
let key = SCNNode()
let kl = SCNLight(); kl.type = .directional; kl.intensity = 950
key.light = kl
key.position = SCNVector3(4, 8, 9)
key.look(at: SCNVector3(0, 1, 0))
scene.rootNode.addChildNode(key)
let rim = SCNNode()
let rl = SCNLight(); rl.type = .directional; rl.intensity = 400
rim.light = rl
rim.position = SCNVector3(-5, 4, -6)
rim.look(at: SCNVector3(0, 1, 0))
scene.rootNode.addChildNode(rim)

guard let off = OffscreenRenderer(size: CGSize(width: 1000, height: 800)) else {
    FileHandle.standardError.write(Data("no renderer\n".utf8)); exit(1)
}

let cam = SCNNode()
let camera = SCNCamera()
camera.fieldOfView = 26
cam.camera = camera
scene.rootNode.addChildNode(cam)

// Frame from the eye bones' world positions *including* the scene hierarchy.
func world(_ name: String) -> SIMD3<Float>? {
    guard let b = bones[name] else { return nil }
    var m = b.simdTransform
    var p = b.parent
    while let n = p { m = n.simdTransform * m; p = n.parent }
    return SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
}
guard let eyeL = world("eyeL"), let eyeR = world("eyeR") else {
    FileHandle.standardError.write(Data("missing eye bones\n".utf8)); exit(1)
}
let eyeMid = (eyeL + eyeR) / 2
let span = simd_distance(eyeL, eyeR)
print("eyeMid=\(eyeMid) span=\(span)")

func aim(_ distance: Float, _ yaw: Float, _ pitch: Float, _ drop: Float = 0) {
    let y = yaw * .pi / 180, p = pitch * .pi / 180
    let t = eyeMid - SIMD3(0, drop, 0)
    cam.position = SCNVector3(
        CGFloat(t.x + distance * sin(y) * cos(p)),
        CGFloat(t.y + distance * sin(p)),
        CGFloat(t.z + distance * cos(y) * cos(p)))
    cam.look(at: SCNVector3(CGFloat(t.x), CGFloat(t.y), CGFloat(t.z)))
}

func shot(_ name: String) {
    if let img = off.snapshot(scene: scene, pointOfView: cam) {
        try? OffscreenRenderer.write(img, to: outDir.appendingPathComponent("\(name).png"))
    }
}

// Rest pose.
aim(span * 7.5, 28, 8, span * 0.6)
shot("0-rest")

// Blink sequence: rotate the upper lid down and the lower lid up.
func setBlink(_ amount: Float) {
    // Coverage is 78 deg (upper) / 70 deg (lower) from each lid's own pole, and the pupil
    // sits 90 deg from it, so closing needs 22 / 30 deg of rotation to overlap by 12 deg.
    // The two eyes look outward along mirrored axes, so the right eye needs the opposite
    // sign for the upper lid and the same sign for the lower one.
    for (boneName, degrees) in [("lidUL", 24.0 as Float), ("lidUR", -24.0),
                                ("lidLL", -32.0), ("lidLR", 32.0)] {
        guard let bone = bones[boneName] else { continue }
        let a = amount * degrees * .pi / 180
        let c = cos(a), s = sin(a)
        let r = simd_float4x4(
            SIMD4(1, 0, 0, 0),
            SIMD4(0, c, s, 0),
            SIMD4(0, -s, c, 0),
            SIMD4(0, 0, 0, 1))
        bone.simdTransform = bone.simdTransform * r
    }
}

for (label, amount) in [("1-blink-50", 0.5 as Float), ("2-blink-100", 1.0)] {
    setBlink(amount)
    aim(span * 7.5, 28, 8, span * 0.6)
    shot(label)
}
setBlink(0)

// Jaw sequence.
func setJaw(_ amount: Float) {
    guard let jaw = bones["jaw"] else { return }
    let a = amount * 24 * .pi / 180
    let c = cos(a), s = sin(a)
    // Positive rotation about +X swings the front of the jaw downwards.
    let r = simd_float4x4(
        SIMD4(1, 0, 0, 0),
        SIMD4(0, c, s, 0),
        SIMD4(0, -s, c, 0),
        SIMD4(0, 0, 0, 1))
    jaw.simdTransform = jaw.simdTransform * r
}
for (label, amount) in [("3-jaw-50", 0.5 as Float), ("4-jaw-100", 1.0)] {
    setJaw(amount)
    aim(span * 7.5, 32, 6, span * 0.9)
    shot(label)
}

print("renders written to \(outDir.path)")

// --- full body turnaround ---
// The model stands on y = 0 and is about 2.3 tall, so aim at its middle from far enough
// that the whole silhouette fits.
func aimBody(_ yawDeg: Float, _ pitchDeg: Float) {
    let y = yawDeg * .pi / 180, p = pitchDeg * .pi / 180
    let d: Float = 9.5
    cam.position = SCNVector3(CGFloat(d * sin(y) * cos(p)),
                              CGFloat(1.05 + d * sin(p)),
                              CGFloat(d * cos(y) * cos(p)))
    cam.look(at: SCNVector3(0, 1.05, 0))
}
aimBody(0, 6); shot("body-front")
aimBody(45, 8); shot("body-three-quarter")
aimBody(90, 6); shot("body-side")
aimBody(150, 10); shot("body-back")

// --- hierarchy dump (diagnostic) ---
func dump(_ n: SCNNode, _ d: Int) {
    let t = n.simdTransform.columns.3
    print(String(repeating: "  ", count: d)
          + "\(n.name ?? "?") geo=\(n.geometry != nil) skin=\(n.skinner != nil) "
          + "T=(\(String(format: "%.2f", t.x)),\(String(format: "%.2f", t.y)),\(String(format: "%.2f", t.z)))")
    for c in n.childNodes { dump(c, d + 1) }
}
dump(loaded.root, 0)
if let m = loaded.nodes.first(where: { $0.name == "body_node" }), let sk = m.skinner {
    print("body skinner bones=\(sk.bones.count) skeleton=\(sk.skeleton?.name ?? "nil")")
    for b in sk.bones.prefix(5) {
        let w = b.composedWorldMatrix.columns.3
        print("  bone \(b.name ?? "?") world=(\(String(format: "%.2f", w.x)),\(String(format: "%.2f", w.y)),\(String(format: "%.2f", w.z)))")
    }
}

// --- unskinned render (isolates whether the flat look comes from skinning) ---
for m in meshes { m.skinner = nil }
aim(span * 7.5, 28, 8, span * 0.6)
shot("9-unskinned")
print("unskinned shot done")
