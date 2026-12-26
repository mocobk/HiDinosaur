import Foundation
import AppKit
import SceneKit
import simd
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

// Rig probe: builds the re-rigged dinosaur and renders verification images.
//
// usage: hidinosaur-probe <species-id> [output-dir]
//
// Outputs per species:
//   <id>-rest-*.png    rest pose
//   <id>-pose-*.png    a test pose exercising every controllable bone
//   <id>-roles-*.png   every vertex coloured by the rig role it is bound to

let args = Array(CommandLine.arguments.dropFirst())

// Icon mode: hidinosaur-probe --icon <output.png>
if args.first == "--icon" {
    let outPath = args.count > 1 ? args[1] : "./AppIcon.png"
    guard let trex = DinosaurCatalog.species(id: "gen-trex"),
          let rig = try? DinosaurRig(species: trex),
          let offscreen = OffscreenRenderer(size: CGSize(width: 1024, height: 1024)) else {
        FileHandle.standardError.write(Data("无法生成图标\n".utf8))
        exit(1)
    }
    let scene = SCNScene()
    scene.rootNode.addChildNode(rig.node)
    scene.background.contents = NSColor(srgbRed: 0.16, green: 0.55, blue: 0.62, alpha: 1)
    let ambient = SCNNode()
    let al = SCNLight()
    al.type = .ambient
    al.intensity = 350
    ambient.light = al
    scene.rootNode.addChildNode(ambient)
    let sun = SCNNode()
    let sl = SCNLight()
    sl.type = .directional
    sl.intensity = 600
    sun.light = sl
    sun.position = SCNVector3(4, 8, 9)
    sun.look(at: SCNVector3(0, 1, 0))
    scene.rootNode.addChildNode(sun)
    let cam = SCNNode()
    let camera = SCNCamera()
    camera.fieldOfView = 30
    cam.camera = camera
    cam.position = SCNVector3(1.6, 1.5, 4.4)
    cam.look(at: SCNVector3(0.1, 1.05, 0.3))
    scene.rootNode.addChildNode(cam)
    var pose = DinosaurPose()
    pose.jawOpen = 0.55
    pose.smile = 0.8
    pose.armRaiseLeft = 0.7
    rig.apply(pose)
    guard let image = offscreen.snapshot(scene: scene, pointOfView: cam) else {
        FileHandle.standardError.write(Data("渲染图标失败\n".utf8))
        exit(1)
    }
    try? OffscreenRenderer.write(image, to: URL(fileURLWithPath: outPath))
    print("icon written to \(outPath)")
    exit(0)
}

guard let target = args.first else {
    FileHandle.standardError.write(Data("usage: hidinosaur-probe <species-id> [output-dir]\n".utf8))
    exit(2)
}
let outDir = URL(fileURLWithPath: args.count > 1 && !args[1].hasPrefix("--") ? args[1] : "./probe-out")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

guard let species = DinosaurCatalog.species(id: target) else {
    FileHandle.standardError.write(Data("未知物种 \(target)，可选：\(DinosaurCatalog.all.map(\.id).joined(separator: ", "))\n".utf8))
    exit(1)
}

let rig = try DinosaurRig(species: species)
let analysis = rig.parts
print("== \(species.id) (\(species.nameEn)) ==")
print("verts=\(rig.restPositions.count) parts=\(rig.parts.count) bones=\(rig.bones.keys.map(\.rawValue).sorted().joined(separator: ","))")
print("normalizationScale=\(rig.normalizationScale)  jaw=\(rig.hasJaw) eyes=\(rig.hasEyes) arms=\(rig.hasArms)")
if !rig.warnings.isEmpty { print("warnings: \(rig.warnings)") }

print("part roles:")
for p in rig.parts {
    let role = rig.partRoles[p.index] ?? .body
    print("  #\(String(format: "%02d", p.index)) v=\(p.vertexCount) \(p.originalOwner) -> \(role.rawValue)")
}

// MARK: - Scene

let scene = SCNScene()
scene.rootNode.addChildNode(rig.node)
let ambient = SCNNode()
let al = SCNLight()
al.type = .ambient
al.intensity = 350
ambient.light = al
scene.rootNode.addChildNode(ambient)
let sun = SCNNode()
let sl = SCNLight()
sl.type = .directional
sl.intensity = 600
sun.light = sl
sun.position = SCNVector3(5, 9, 10)
sun.look(at: SCNVector3(0, 1, 0))
scene.rootNode.addChildNode(sun)
scene.background.contents = NSColor(calibratedWhite: 0.93, alpha: 1)

let cam = SCNNode()
let camera = SCNCamera()
camera.fieldOfView = 30
cam.camera = camera
scene.rootNode.addChildNode(cam)

let height: CGFloat = CGFloat(DinosaurRig.targetHeight)
let halfHeight: CGFloat = height / 2
func place(_ yawDeg: Float, _ pitchDeg: Float, _ distance: Float = 6.4) {
    let yaw: Float = yawDeg * Float.pi / 180
    let pitch: Float = pitchDeg * Float.pi / 180
    let x: Float = distance * sin(yaw) * cos(pitch)
    let y: Float = distance * sin(pitch)
    let z: Float = distance * cos(yaw) * cos(pitch)
    cam.position = SCNVector3(CGFloat(x), halfHeight + CGFloat(y), CGFloat(z))
    cam.look(at: SCNVector3(0, halfHeight, 0))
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
            try? OffscreenRenderer.write(img, to: outDir.appendingPathComponent("\(species.id)-\(suffix)-\(name).png"))
        }
    }
}

// 1. Rest pose
rig.apply(.neutral)
render("rest")

// 2. Test pose: everything at once
var pose = DinosaurPose()
pose.headYaw = 0.45
pose.headPitch = 0.25
pose.headRoll = 0.2
pose.jawOpen = 1.0
pose.blinkLeft = 1.0
pose.browLeft = 1.0
pose.browRight = 0.5
pose.armRaiseLeft = 1.0
pose.armRaiseRight = 0.6
pose.armSwingLeft = 0.8
pose.armSwingRight = -0.4
pose.tailSwing = 0.8
pose.bodyBounce = 0.6
pose.bodyLean = 0.5
pose.smile = 0.7
rig.apply(pose)
render("pose")

// 3. Role colouring (current pose, CPU skinned)
let roleColors: [RigRole: NSColor] = [
    .body: .systemGray, .tail: .systemGreen, .head: .systemBlue, .jaw: .systemRed,
    .eyeL: .white, .eyeR: .white, .browL: .systemYellow, .browR: .systemYellow,
    .armL: .systemOrange, .armR: .systemOrange,
    .legFL: .systemTeal, .legFR: .systemTeal, .legBL: .systemPurple, .legBR: .systemPurple,
]
let skinned = rig.skinnedPositions()

let positions = skinned.flatMap { [$0.x, $0.y, $0.z] }
let normals = rig.restNormals.flatMap { [$0.x, $0.y, $0.z] }
let sources: [SCNGeometrySource] = [
    SCNGeometrySource(data: positions.withUnsafeBufferPointer { Data(buffer: $0) },
                      semantic: .vertex, vectorCount: skinned.count,
                      usesFloatComponents: true, componentsPerVector: 3,
                      bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
    SCNGeometrySource(data: normals.withUnsafeBufferPointer { Data(buffer: $0) },
                      semantic: .normal, vectorCount: rig.restNormals.count,
                      usesFloatComponents: true, componentsPerVector: 3,
                      bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
]
var elements: [SCNGeometryElement] = []
var materials: [SCNMaterial] = []
for role in RigRole.allCases {
    var tris = [UInt32]()
    for t in stride(from: 0, to: rig.triangleIndices.count - 2, by: 3) {
        let a = Int(rig.triangleIndices[t])
        if rig.vertexRoles[a] == role {
            tris.append(rig.triangleIndices[t])
            tris.append(rig.triangleIndices[t + 1])
            tris.append(rig.triangleIndices[t + 2])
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
roleNode.scale = rig.root.scale
roleNode.position = rig.root.position
rig.node.addChildNode(roleNode)
rig.meshNode.isHidden = true
render("roles")

print("\nrenders written to \(outDir.path)")
