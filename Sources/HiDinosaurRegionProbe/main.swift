import Foundation
import AppKit
import SceneKit
import simd
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

// Region-rig probe: verifies that the geometric region segmentation of a single-shell
// high-detail model actually lands on the right anatomy.
//
// usage: hidinosaur-region-probe <glb-path> <out-dir>
//                                --head "minx,miny,minz;maxx,maxy,maxz"
//                                [--jaw "..."] [--tail "..."]
//                                [--eye "x,y,z"] [--eye2 "x,y,z"]
//                                [--brow "x,y,z"] [--brow2 "x,y,z"]
//                                [--arm "x,y,z"] [--arm2 "x,y,z"]
//                                [--eye-radius 0.08] [--brow-radius 0.09]
//                                [--arm-radius 0.12] [--blend 0.05]
//
// All coordinates are fractions of the model bounding box (0,0,0 = min corner,
// 1,1,1 = max corner; +Y up, +Z forward).
//
// Outputs:
//   rest-*.png    rest pose, textured
//   roles-*.png   every vertex coloured by the dominant region
//   pose-*.png    head turn + jaw open + blink, to check for tearing

setvbuf(stdout, nil, _IONBF, 0)

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: hidinosaur-region-probe <glb> <out-dir> --head \"min;max\" [...]\n".utf8))
    exit(2)
}
let glbPath = args[0]
let outDir = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func parseVec(_ s: String) -> SIMD3<Float>? {
    let parts = s.split(separator: ",").compactMap { Float($0) }
    guard parts.count == 3 else { return nil }
    return SIMD3(parts[0], parts[1], parts[2])
}
func parseBox(_ s: String) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
    let halves = s.split(separator: ";")
    guard halves.count == 2, let a = parseVec(String(halves[0])), let b = parseVec(String(halves[1])) else {
        return nil
    }
    return (min: a, max: b)
}

var headBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
var jawBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
var tailBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
var eyeL: SIMD3<Float>?, eyeR: SIMD3<Float>?
var browL: SIMD3<Float>?, browR: SIMD3<Float>?
var armL: SIMD3<Float>?, armR: SIMD3<Float>?
var eyeRadius: Float = 0.08
var browRadius: Float = 0.09
var armRadius: Float = 0.12
var blend: Float = 0.05

var i = 2
while i < args.count {
    let key = args[i]
    let value = i + 1 < args.count ? args[i + 1] : ""
    switch key {
    case "--head": headBox = parseBox(value)
    case "--jaw": jawBox = parseBox(value)
    case "--tail": tailBox = parseBox(value)
    case "--eye": eyeL = parseVec(value)
    case "--eye2": eyeR = parseVec(value)
    case "--brow": browL = parseVec(value)
    case "--brow2": browR = parseVec(value)
    case "--arm": armL = parseVec(value)
    case "--arm2": armR = parseVec(value)
    case "--eye-radius": eyeRadius = Float(value) ?? eyeRadius
    case "--brow-radius": browRadius = Float(value) ?? browRadius
    case "--arm-radius": armRadius = Float(value) ?? armRadius
    case "--blend": blend = Float(value) ?? blend
    default: break
    }
    i += 2
}

guard let headBox else {
    FileHandle.standardError.write(Data("必须提供 --head \"minx,miny,minz;maxx,maxy,maxz\"\n".utf8))
    exit(2)
}

let hints = RegionHints(
    headBox: headBox,
    jawBox: jawBox,
    tailBox: tailBox,
    eyeCentres: eyeL.flatMap { l in eyeR.map { r in (left: l, right: r) } },
    eyeRadiusFraction: eyeRadius,
    browCentres: browL.flatMap { l in browR.map { r in (left: l, right: r) } },
    browRadiusFraction: browRadius,
    armCentres: armL.flatMap { l in armR.map { r in (left: l, right: r) } },
    armRadiusFraction: armRadius,
    blendFraction: blend)

let loaded = try GLTFLoader.load(contentsOf: URL(fileURLWithPath: glbPath))
let result = try RegionRigBuilder.build(loaded: loaded, hints: hints)

print("verts=\(result.vertexCount) bones=\(result.bones.keys.map(\.rawValue).sorted().joined(separator: ","))")
if !result.warnings.isEmpty { print("warnings: \(result.warnings)") }

// Region statistics.
var counts: [RigRole: Int] = [:]
for r in result.vertexRoles { counts[r, default: 0] += 1 }
for role in RigRole.allCases where counts[role] != nil {
    print("  \(role.rawValue): \(counts[role]!) verts")
}
// Weight sanity: every vertex must sum to 1.
var bad = 0
for v in 0..<result.vertexCount {
    let s = result.jointWeights[v * 4] + result.jointWeights[v * 4 + 1]
        + result.jointWeights[v * 4 + 2] + result.jointWeights[v * 4 + 3]
    if abs(s - 1) > 0.01 { bad += 1 }
}
print("weight-sum violations: \(bad)")

// MARK: - Scene

let scene = SCNScene()
let holder = SCNNode()
holder.addChildNode(result.root)
scene.rootNode.addChildNode(holder)

let ambient = SCNNode()
let al = SCNLight()
al.type = .ambient
al.intensity = 700
ambient.light = al
scene.rootNode.addChildNode(ambient)
let sun = SCNNode()
let sl = SCNLight()
sl.type = .directional
sl.intensity = 1000
sun.light = sl
sun.position = SCNVector3(4, 8, 9)
sun.look(at: SCNVector3(0, 0, 0))
scene.rootNode.addChildNode(sun)
scene.background.contents = NSColor(calibratedWhite: 0.93, alpha: 1)

let cam = SCNNode()
let camera = SCNCamera()
camera.fieldOfView = 30
cam.camera = camera
scene.rootNode.addChildNode(cam)

// Model bounds for framing.
guard let vertexSource = result.meshNode.geometry?.sources(for: .vertex).first else { exit(1) }
var bmin = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
var bmax = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
vertexSource.data.withUnsafeBytes { ptr in
    let src = ptr.bindMemory(to: Float.self)
    for v in 0..<vertexSource.vectorCount {
        let p = SIMD3(src[v * 3], src[v * 3 + 1], src[v * 3 + 2])
        bmin = simd_min(bmin, p)
        bmax = simd_max(bmax, p)
    }
}
let centre = (bmin + bmax) / 2
let extent = simd_length(bmax - bmin)
print("bounds min=\(bmin) max=\(bmax) extent=\(extent)")

func place(_ yawDeg: Float, _ pitchDeg: Float) {
    let distance = extent * 2.6
    let yaw = yawDeg * Float.pi / 180
    let pitch = pitchDeg * Float.pi / 180
    let x = distance * sin(yaw) * cos(pitch)
    let y = distance * sin(pitch)
    let z = distance * cos(yaw) * cos(pitch)
    cam.position = SCNVector3(CGFloat(centre.x + x), CGFloat(centre.y + y), CGFloat(centre.z + z))
    cam.look(at: SCNVector3(CGFloat(centre.x), CGFloat(centre.y), CGFloat(centre.z)))
}

guard let offscreen = OffscreenRenderer(size: CGSize(width: 1000, height: 760)) else {
    FileHandle.standardError.write(Data("无法创建离屏渲染器\n".utf8))
    exit(1)
}
let views: [(String, Float, Float)] = [("front", 0, 6), ("three-quarter", 38, 12), ("side", 90, 4)]

func render(_ suffix: String) {
    for (name, yaw, pitch) in views {
        place(yaw, pitch)
        if let img = offscreen.snapshot(scene: scene, pointOfView: cam) {
            try? OffscreenRenderer.write(img, to: outDir.appendingPathComponent("\(suffix)-\(name).png"))
        }
    }
}

render("rest")

// MARK: - Role colouring

let roleColors: [RigRole: NSColor] = [
    .body: .systemGray, .tail: .systemGreen, .head: .systemBlue, .jaw: .systemRed,
    .eyeL: .white, .eyeR: .white, .browL: .systemYellow, .browR: .systemYellow,
    .armL: .systemOrange, .armR: .systemOrange,
]

guard let geometry = result.meshNode.geometry else { exit(1) }
var positions = [Float](repeating: 0, count: result.vertexCount * 3)
vertexSource.data.withUnsafeBytes { ptr in
    let src = ptr.bindMemory(to: Float.self)
    for v in 0..<result.vertexCount {
        positions[v * 3] = src[v * 3]
        positions[v * 3 + 1] = src[v * 3 + 1]
        positions[v * 3 + 2] = src[v * 3 + 2]
    }
}
let normalSource = geometry.sources(for: .normal).first
var normals = [Float](repeating: 0, count: result.vertexCount * 3)
if let normalSource {
    normalSource.data.withUnsafeBytes { ptr in
        let src = ptr.bindMemory(to: Float.self)
        for v in 0..<result.vertexCount {
            normals[v * 3] = src[v * 3]
            normals[v * 3 + 1] = src[v * 3 + 1]
            normals[v * 3 + 2] = src[v * 3 + 2]
        }
    }
} else {
    for v in 0..<result.vertexCount { normals[v * 3 + 1] = 1 }
}

var triangles = [UInt32]()
for element in geometry.elements {
    let count = element.primitiveCount * 3
    element.data.withUnsafeBytes { ptr in
        if element.bytesPerIndex == 4 {
            let src = ptr.bindMemory(to: UInt32.self)
            for k in 0..<count { triangles.append(src[k]) }
        } else {
            let src = ptr.bindMemory(to: UInt16.self)
            for k in 0..<count { triangles.append(UInt32(src[k])) }
        }
    }
}

var sources: [SCNGeometrySource] = [
    SCNGeometrySource(data: positions.withUnsafeBufferPointer { Data(buffer: $0) },
                      semantic: .vertex, vectorCount: result.vertexCount,
                      usesFloatComponents: true, componentsPerVector: 3,
                      bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
    SCNGeometrySource(data: normals.withUnsafeBufferPointer { Data(buffer: $0) },
                      semantic: .normal, vectorCount: result.vertexCount,
                      usesFloatComponents: true, componentsPerVector: 3,
                      bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
]
var elements: [SCNGeometryElement] = []
var materials: [SCNMaterial] = []
for role in RigRole.allCases {
    var tris = [UInt32]()
    for t in stride(from: 0, to: triangles.count - 2, by: 3) {
        if result.vertexRoles[Int(triangles[t])] == role {
            tris.append(triangles[t]); tris.append(triangles[t + 1]); tris.append(triangles[t + 2])
        }
    }
    guard !tris.isEmpty else { continue }
    elements.append(SCNGeometryElement(data: tris.withUnsafeBufferPointer { Data(buffer: $0) },
                                       primitiveType: .triangles,
                                       primitiveCount: tris.count / 3, bytesPerIndex: 4))
    let m = SCNMaterial()
    m.lightingModel = .blinn
    m.diffuse.contents = roleColors[role] ?? .magenta
    m.isDoubleSided = true
    materials.append(m)
}
let roleGeometry = SCNGeometry(sources: sources, elements: elements)
roleGeometry.materials = materials
let roleNode = SCNNode()
roleNode.geometry = roleGeometry
result.root.addChildNode(roleNode)
result.meshNode.isHidden = true
render("roles")
result.meshNode.isHidden = false
roleNode.removeFromParentNode()

// MARK: - Pose test

func rotateBone(_ role: RigRole, axis: SIMD3<Float>, degrees: Float) {
    guard let bone = result.bones[role] else { return }
    BonePose.rotate(BonePose.rotation(axis: axis, degrees: degrees), bone: bone, modelRoot: result.root)
}
rotateBone(.head, axis: SIMD3(0, 1, 0), degrees: 28)
rotateBone(.jaw, axis: SIMD3(1, 0, 0), degrees: 26)
if let eyeL = result.bones[.eyeL] {
    BonePose.scale(SIMD3(1, 0.12, 1), bone: eyeL, modelRoot: result.root)
}
render("pose")

print("renders written to \(outDir.path)")
