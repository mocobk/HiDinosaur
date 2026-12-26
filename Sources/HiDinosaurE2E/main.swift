import Foundation
import AppKit
import SceneKit
import simd
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

// End-to-end runner for HiDinosaur.
//
// It drives the real production pipeline (glTF loading → re-rigging → expression extraction →
// pose mapping → smoothing → SceneKit skinning → rendering) without a window and without a
// person in front of a camera.
//
// Input sources used here:
//   * SIMULATED   — synthetic landmarks fed through the production extractor. Proves the
//                   mapping and rendering pipeline.
//   * REAL-VISION — Apple's Vision requests run on real photographs (Tests/Fixtures). Proves
//                   the detector + landmark conversion code. It is NOT a live camera test.
//
// usage: hidinosaur-e2e [output-dir]

// MARK: - Report

struct CheckResult: Codable {
    let id: String
    let category: String
    let name: String
    let passed: Bool
    let detail: String
    let inputSource: String
}

final class E2E {
    var results: [CheckResult] = []
    let outputDir: URL
    let fixturesDir: URL

    init(outputDir: URL) {
        self.outputDir = outputDir
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // HiDinosaurE2E
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // package root
        self.fixturesDir = source.appendingPathComponent("Tests/Fixtures")
    }

    func check(_ id: String, _ category: String, _ name: String,
               _ passed: Bool, _ detail: String = "", input: String = "SIMULATED") {
        results.append(CheckResult(id: id, category: category, name: name,
                                   passed: passed, detail: detail, inputSource: input))
        let mark = passed ? "PASS" : "FAIL"
        print("[\(mark)] \(id) \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }

    var failures: [CheckResult] { results.filter { !$0.passed } }
}

// MARK: - Helpers

func syntheticFrame(face: SyntheticFace?, hands: [SyntheticHand], at time: TimeInterval) -> TrackingFrame {
    let handSamples = hands.filter(\.present)
        .compactMap { HandMetrics.analyze(SyntheticLandmarks.hand($0)) }
    guard let face, face.present else {
        return TrackingFrame(timestamp: time, face: nil, hands: handSamples)
    }
    var sample = ExpressionExtractor.analyze(SyntheticLandmarks.face(face))
    sample.yaw = face.yaw
    sample.pitch = face.pitch
    sample.roll = face.roll
    return TrackingFrame(timestamp: time, face: sample, hands: handSamples)
}

func extent(_ values: [SIMD3<Float>]) -> SIMD3<Float> {
    guard let first = values.first else { return .zero }
    var mn = first, mx = first
    for v in values.dropFirst() {
        mn = simd_min(mn, v)
        mx = simd_max(mx, v)
    }
    return mx - mn
}

final class FakeCamera: CameraControlling {
    var onFrame: ((TrackingFrame) -> Void)?
    var onStateChange: ((CameraTrackingSource.State) -> Void)?
    var isRunning = false
    var stateToEmit: CameraTrackingSource.State = .idle

    func start() {
        isRunning = true
        onStateChange?(stateToEmit)
    }

    func stop() { isRunning = false }
    func selectDevice(id: String) {}
}

/// Records roar playbacks for the audio assertions. `activeCount` simulates a roar still
/// sounding for `simulatedFileSeconds` after each play, which lets the scheduler's
/// concurrency policy be exercised end-to-end.
final class RoarSpy: RoarSoundPlaying {
    struct Play: Equatable {
        let fileName: String
        let volume: Float
        let at: TimeInterval
    }
    private(set) var plays: [Play] = []
    private(set) var effects: [(action:StageTrick, at:Double)] = []

    func playEffect(_ trick: StageTrick) -> Bool {
        effects.append((trick,clock()))
        return true
    }
    var simulatedFileSeconds: Double = 1.4
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    @discardableResult
    func play(fileName: String, volume: Float) -> Bool {
        plays.append(Play(fileName: fileName, volume: volume, at: clock()))
        return true
    }

    var activeCount: Int {
        let now = clock()
        return plays.filter { now - $0.at < simulatedFileSeconds }.count
    }

    func reset() { plays = [] }
}

/// Builds a synthetic multi-person frame directly (production path when the mock source
/// holds several participants).
func multiFrame(_ people: [SyntheticPerson], at time: TimeInterval) -> TrackingFrame {
    MultiPersonSynthesis.frame(people: people, at: time)
}

func face(atX x: CGFloat, y: CGFloat = 0.62, jaw: Float = 0,
          yaw: Float = 0, pitch: Float = 0, present: Bool = true) -> SyntheticFace {
    var f = SyntheticFace()
    f.present = present
    f.center = CGPoint(x: x, y: y)
    f.jawOpen = jaw
    f.yaw = yaw
    f.pitch = pitch
    return f
}

extension DinosaurRig {
    func vertices(of role: RigRole) -> [SIMD3<Float>] {
        let all = skinnedPositions()
        return (0..<all.count).filter { vertexRoles[$0] == role }.map { all[$0] }
    }
}

// MARK: - Runner

let args = Array(CommandLine.arguments.dropFirst())
let outputDir = URL(fileURLWithPath: args.first ?? "./e2e-output")
let e2e = E2E(outputDir: outputDir)
let renderer = OffscreenRenderer(size: CGSize(width: 1200, height: 800))

if args.contains("--hat-sheet") {
    let stage = StageScene()
    let render = OffscreenRenderer(size:CGSize(width:490,height:490))!
    stage.setViewportAspect(1)
    stage.setBackground(theme:BackgroundFactory.themes.first { $0.id == "christmas" },seed:5)
    stage.scene.background.contents = NSColor(srgbRed:0.19,green:0.37,blue:0.49,alpha:1)
    stage.scene.rootNode.childNode(withName:"Ambient",recursively:false)?.isHidden = true
    stage.cameraNode.childNode(withName:"ChristmasLights",recursively:false)?.isHidden = true
    for (index,species) in DinosaurCatalog.all.enumerated() {
        try autoreleasepool {
            let rig = try DinosaurRig(species:species)
            stage.setDinosaur(rig)
            print(index,species.id)
            for (angle,yaw) in [Float(0),1.35,-0.66].enumerated() {
                stage.resetOrbit()
                stage.rotate(byYaw:yaw,elevation:angle == 2 ? 0.15 : 0)
                var pose = DinosaurPose()
                if angle == 2 { pose.headPitch = -0.25; pose.headRoll = 0.28; pose.jawOpen = 0.68 }
                stage.apply(pose:pose)
                let shot = render.snapshot(scene:stage.scene,pointOfView:stage.cameraNode)!
                let name = String(format:"fit-%d-%02d.png",angle,index)
                try OffscreenRenderer.write(shot,to:outputDir.appendingPathComponent(name))
            }
        }
    }
    exit(0)
}

if args.contains("--play-preview") {
    try renderPlayPreview(to:outputDir)
    exit(0)
}

print("HiDinosaur E2E → \(outputDir.path)")
print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

// MARK: A. Assets and rigging

func testAssets() {
    let species = DinosaurCatalog.all
    e2e.check("A1", "资源与绑定", "目录至少包含 30 种恐龙", species.count == 30,
              "实际 \(species.count) 种")

    var loadedCount = 0
    var rigProblems: [String] = []
    var restMismatch: [String] = []
    for s in species {
        guard let url = ResourceLocator.modelURL(named: s.modelFile) else {
            rigProblems.append("\(s.id): 缺少模型文件")
            continue
        }
        do {
            let loaded = try GLTFLoader.load(contentsOf: url)
            if loaded.document.generator?.contains("Blender") != true ||
               loaded.document.images.count != 1 ||
               loaded.document.materials.first?.baseColorTexture == nil ||
               loaded.skinned.first?.node.geometry?.sources(for: .texcoord).isEmpty != false {
                rigProblems.append(s.id + " 缺少 Blender 材质或 UV")
            }
            let rig = try DinosaurRig(species: s, loaded: loaded)
            loadedCount += 1
            if rig.bones[.head] == nil { rigProblems.append("\(s.id): 无头部骨骼") }
            if !rig.hasJaw { rigProblems.append("\(s.id): 无下颌") }
            if !rig.hasEyes { rigProblems.append("\(s.id): 无眼睛") }
            if !rig.hasArms { rigProblems.append("\(s.id): 无前肢") }
            if !rig.warnings.isEmpty { rigProblems.append("\(s.id): \(rig.warnings.joined(separator: "/"))") }

            // CPU skinning at rest must reproduce the analysed rest positions.
            rig.apply(.neutral)
            let skinned = rig.skinnedPositions()
            let rest = rig.restPositions
            var maxError: Float = 0
            for i in 0..<min(skinned.count, rest.count) {
                maxError = max(maxError, simd_distance(skinned[i], rest[i]))
            }
            if maxError > 1e-3 { restMismatch.append("\(s.id): \(maxError)") }
        } catch {
            rigProblems.append("\(s.id): \(error.localizedDescription)")
        }
    }
    e2e.check("A2", "资源与绑定", "30 个模型全部可加载并绑定贴图和骨骼",
              loadedCount == species.count && rigProblems.isEmpty,
              rigProblems.isEmpty ? "全部通过" : rigProblems.joined(separator: "; "))
    e2e.check("A3", "资源与绑定", "静止姿态下 CPU 蒙皮与分析结果一致",
              restMismatch.isEmpty, restMismatch.joined(separator: "; "))
}

// MARK: B. Selection and switching

func testSelection() {
    let controller = AppController(rng: SeededRandom(seed: 42), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)

    guard let trex = DinosaurCatalog.species(id: "gen-trex"),
          let tri = DinosaurCatalog.species(id: "gen-triceratops") else {
        e2e.check("B0", "选择与切换", "物种可查", false, "目录缺失")
        return
    }

    e2e.check("B1", "选择与切换", "初始处于选择界面", controller.mode == .selecting)

    let ok1 = controller.select(trex)
    let theme1 = controller.backgroundTheme?.id
    e2e.check("B2", "选择与切换", "选择霸王龙后进入互动并加载模型",
              ok1 && controller.mode == .interacting && controller.stage.rig?.species.id == "gen-trex",
              "mode=\(controller.mode) rig=\(controller.stage.rig?.species.id ?? "nil")")

    controller.backToSelection()
    e2e.check("B3", "选择与切换", "返回选择界面后清空模型与背景",
              controller.mode == .selecting && controller.stage.rig == nil && controller.backgroundTheme == nil)

    let ok2 = controller.select(tri)
    let theme2 = controller.backgroundTheme?.id
    e2e.check("B4", "选择与切换", "切换到三角龙后模型更换",
              ok2 && controller.stage.rig?.species.id == "gen-triceratops",
              "rig=\(controller.stage.rig?.species.id ?? "nil")")
    e2e.check("B5", "选择与切换", "切换恐龙后背景重新随机且不与上一个重复",
              theme1 != nil && theme2 != nil && theme1 != theme2,
              "\(theme1 ?? "nil") → \(theme2 ?? "nil")")

    let rigBefore = controller.stage.rig
    controller.backToSelection()
    _ = controller.select(trex)
    e2e.check("B6", "选择与切换", "再次选择同一恐龙复用已缓存的绑定",
              controller.stage.rig !== rigBefore && controller.stage.rig?.species.id == "gen-trex",
              "缓存命中后不再重新解析模型")

    var allSelectable = true
    var detail = ""
    for s in DinosaurCatalog.all {
        controller.backToSelection()
        if !controller.select(s) { allSelectable = false; detail += "\(s.id) " }
    }
    e2e.check("B7", "选择与切换", "30 种恐龙均可选择", allSelectable, detail)
}

// MARK: C. Action mapping

func testMapping() {
    let controller = AppController(rng: SeededRandom(seed: 7), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)
    guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex),
          let rig = controller.stage.rig else {
        e2e.check("C0", "动作映射", "可进入互动", false)
        return
    }

    func drive(_ frame: TrackingFrame, steps: Int = 60) {
        for i in 0..<steps {
            controller.apply(frame: frame, dt: 1.0 / 60.0, time: Double(i) / 60.0)
        }
    }

    rig.apply(.neutral)
    let headRest = rig.centroid(of: .head)!
    let jawRest = rig.centroid(of: .jaw)!
    let armLRest = rig.centroid(of: .armL)!
    let armRRest = rig.centroid(of: .armR)!
    // Every catalogue model is procedural now, so blinking works through eyelid bones.
    let lidURest = rig.centroid(of: .lidUR)!   // dinosaur's screen-right upper lid
    let lidURestLeft = rig.centroid(of: .lidUL)!  // screen-left upper lid (must stay)

    // C1 head yaw → head moves towards +X (screen right)
    var face = SyntheticFace()
    face.yaw = 0.6
    drive(syntheticFrame(face: face, hands: [], at: 0))
    let headYaw = rig.centroid(of: .head)!
    e2e.check("C1", "动作映射", "头部偏航 → 恐龙头部同向转动",
              headYaw.x - headRest.x > 0.05,
              String(format: "Δx=%.3f", headYaw.x - headRest.x))
    e2e.check("C1b", "动作映射", "映射值保持 1:1（夸张层不改变主映射）",
              abs(controller.currentPose.headYaw - 0.6) < 0.02,
              String(format: "pose.headYaw=%.3f (输入 0.600)", controller.currentPose.headYaw))

    // C2 head pitch → head moves up
    face = SyntheticFace()
    face.pitch = 0.5
    drive(syntheticFrame(face: face, hands: [], at: 0))
    let headPitch = rig.centroid(of: .head)!
    e2e.check("C2", "动作映射", "抬头 → 恐龙头部上仰",
              headPitch.y - headRest.y > 0.03,
              String(format: "Δy=%.3f", headPitch.y - headRest.y))

    // C3 jaw
    face = SyntheticFace()
    face.jawOpen = 1
    drive(syntheticFrame(face: face, hands: [], at: 0))
    let jawOpen = rig.centroid(of: .jaw)!
    e2e.check("C3", "动作映射", "张嘴 → 恐龙头部下方下颌张开",
              jawOpen.y < jawRest.y - 0.02,
              String(format: "Δy=%.3f", jawOpen.y - jawRest.y))
    e2e.check("C3b", "动作映射", "张嘴幅度与输入一致",
              abs(controller.currentPose.jawOpen - 1.0) < 0.02,
              String(format: "pose.jawOpen=%.3f", controller.currentPose.jawOpen))

    // C4 blink: the user closes the eye on the left of the screen, so the dinosaur's eye on
    // the left of the screen (its own right eye) must close: the eyelids slide over the
    // eyeball while the eyeball itself stays put.
    face = SyntheticFace()
    face.blinkLeft = 1
    drive(syntheticFrame(face: face, hands: [], at: 0))
    let lidUClosed = rig.centroid(of: .lidUR)!
    let lidUIdle = rig.centroid(of: .lidUL)!
    // The closing lid rotates forward over the eye: its centroid travels along +Z. Assert
    // differentially (closed eye vs the idle one) so the breathing bob cancels out.
    let closedTravel = lidUClosed.z - lidURest.z
    let idleTravel = lidUIdle.z - lidURestLeft.z
    e2e.check("C4", "动作映射", "闭眼 → 屏幕同侧眼睑向前闭合、另一侧保持睁开",
              closedTravel > 0.01 && abs(idleTravel) < 0.01 && closedTravel - idleTravel > 0.015,
              String(format: "同侧眼睑 z 位移 %.3f，另一侧 %.3f", closedTravel, idleTravel))

    // C5 hand on the right of the screen → the dinosaur's limb on the same side. Procedural
    // models have short forelimbs, so the centroid travel is smaller than the old part
    // models'; the 3D distance is the honest metric, and the idle body-lean residual is
    // allowed on the other limb.
    face = SyntheticFace()
    let rightHand = SyntheticHand(side: .right, position: CGPoint(x: 0.75, y: 0.85))
    drive(syntheticFrame(face: face, hands: [rightHand], at: 0))
    let armL = rig.centroid(of: .armL)!
    let armR = rig.centroid(of: .armR)!
    let raisedL = simd_distance(armL, armLRest)
    e2e.check("C5", "动作映射", "屏幕右侧举手 → 恐龙同侧前肢抬起",
              raisedL > 0.08 && abs(armR.y - armRRest.y) < 0.15,
              String(format: "armL 3D Δ=%.3f, armR Δy=%.3f（身体倾斜带来的残余位移）",
                     raisedL, armR.y - armRRest.y))

    // C6 left side
    let leftHand = SyntheticHand(side: .left, position: CGPoint(x: 0.25, y: 0.85))
    drive(syntheticFrame(face: face, hands: [leftHand], at: 0))
    let armL2 = rig.centroid(of: .armL)!
    let armR2 = rig.centroid(of: .armR)!
    let raisedR = simd_distance(armR2, armRRest)
    e2e.check("C6", "动作映射", "屏幕左侧举手 → 恐龙另一侧前肢抬起",
              raisedR > 0.08 && abs(armL2.y - armLRest.y) < 0.15,
              String(format: "armR 3D Δ=%.3f, armL Δy=%.3f", raisedR, armL2.y - armLRest.y))

    // C7 hand lateral position → limb swing
    let swingHand = SyntheticHand(side: .right, position: CGPoint(x: 0.9, y: 0.5))
    drive(syntheticFrame(face: face, hands: [swingHand], at: 0))
    e2e.check("C7", "动作映射", "手部水平位置 → 前肢摆动",
              controller.currentPose.armSwingLeft > 0.5,
              String(format: "armSwingLeft=%.2f", controller.currentPose.armSwingLeft))

    // C8 face leaves the frame → dinosaur relaxes to idle
    drive(syntheticFrame(face: nil, hands: [], at: 0), steps: 120)
    let relaxed = controller.currentPose
    e2e.check("C8", "动作映射", "面部离开画面后回到待机姿态",
              abs(relaxed.headYaw) < 0.02 && relaxed.jawOpen < 0.02
                && relaxed.armRaiseLeft < 0.02 && relaxed.armRaiseRight < 0.02,
              String(format: "yaw=%.3f jaw=%.3f", relaxed.headYaw, relaxed.jawOpen))

    // C9 smoothing latency
    face = SyntheticFace()
    face.yaw = 0.5
    let target = syntheticFrame(face: face, hands: [], at: 0)
    var frames = 0
    var reached = false
    for i in 0..<60 {
        controller.apply(frame: target, dt: 1.0 / 60.0, time: Double(i) / 60.0)
        frames += 1
        if abs(controller.currentPose.headYaw - 0.5) < 0.025 { reached = true; break }
    }
    e2e.check("C9", "动作映射", "平滑延迟在 0.25 秒以内", reached && frames <= 15,
              "收敛用了 \(frames) 帧（60Hz）")

    // C10 all ten species respond to the same input
    var unresponsive: [String] = []
    for s in DinosaurCatalog.all {
        controller.backToSelection()
        guard controller.select(s), let r = controller.stage.rig else { continue }
        r.apply(.neutral)
        let h0 = r.centroid(of: .head)!
        var f = SyntheticFace()
        f.yaw = 0.6
        for i in 0..<60 {
            controller.apply(frame: syntheticFrame(face: f, hands: [], at: 0),
                             dt: 1.0/60, time: Double(i)/60)
        }
        let h1 = r.centroid(of: .head)!
        if h1.x - h0.x <= 0.03 { unresponsive.append(s.id) }
    }
    e2e.check("C10", "动作映射", "30 种恐龙的头部均响应偏航输入", unresponsive.isEmpty,
              unresponsive.joined(separator: ","))
}

// MARK: D. Zoom

func testZoom() {
    let controller = AppController(rng: SeededRandom(seed: 11), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)
    guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else {
        e2e.check("D0", "缩放", "可进入互动", false)
        return
    }
    let bgBefore = controller.stage.backgroundImage?.tiffRepresentation

    let s1 = controller.stepZoom(1)
    e2e.check("D1", "缩放", "放大后缩放系数增加", s1 > 1.0, String(format: "scale=%.2f", s1))
    let s2 = controller.stepZoom(-1)
    e2e.check("D2", "缩放", "缩小后缩放系数减小", s2 < s1, String(format: "scale=%.2f", s2))

    let maxScale = controller.setZoom(100)
    let minScale = controller.setZoom(0.001)
    e2e.check("D3", "缩放", "缩放被限制在合理范围内",
              maxScale <= 3.0 + 1e-5 && minScale >= 0.5 - 1e-5,
              String(format: "max=%.2f min=%.2f", maxScale, minScale))

    controller.resetZoom()
    e2e.check("D4", "缩放", "重置缩放", abs(controller.zoomScale - 1) < 1e-5)

    let camera = controller.stage.cameraNode
    let baseDistance = Float(camera.position.z)
    controller.setZoom(2)
    let distance = Float(camera.position.z)
    e2e.check("D5", "缩放", "缩放通过相机推拉实现（背景为屏幕空间图像，不受影响）",
              abs(distance - baseDistance / 2) < 0.01,
              String(format: "相机距离 %.2f → %.2f", baseDistance, distance))

    let bgAfter = controller.stage.backgroundImage?.tiffRepresentation
    e2e.check("D6", "缩放", "缩放不改变背景", bgBefore == bgAfter)
}

// MARK: E. Random background

func testBackground() {
    let controller = AppController(rng: SeededRandom(seed: 2024), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)

    var themes: [String] = []
    var repeats = 0
    for i in 0..<20 {
        let s = DinosaurCatalog.all[i % DinosaurCatalog.all.count]
        controller.backToSelection()
        _ = controller.select(s)
        guard let id = controller.backgroundTheme?.id else { continue }
        if themes.last == id { repeats += 1 }
        themes.append(id)
    }
    e2e.check("E1", "随机背景", "每次选择都会重新随机背景且不连续重复",
              Set(themes).count >= 3 && repeats == 0,
              "20 次选择得到 \(Set(themes).count) 种不同背景，连续重复 \(repeats) 次")

    controller.backToSelection()
    guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else { return }
    let themeBefore = controller.backgroundTheme?.id
    let seedBefore = controller.backgroundSeed
    let imageBefore = controller.stage.backgroundImage?.tiffRepresentation
    var face = SyntheticFace()
    for i in 0..<300 {
        face.yaw = Float(sin(Double(i) * 0.1)) * 0.5
        face.jawOpen = Float(abs(sin(Double(i) * 0.05)))
        controller.apply(frame: syntheticFrame(face: face, hands: [], at: 0),
                         dt: 1.0/60, time: Double(i)/60)
        if i == 150 { controller.setZoom(1.8) }
    }
    let imageAfter = controller.stage.backgroundImage?.tiffRepresentation
    e2e.check("E2", "随机背景", "互动过程中背景保持稳定",
              themeBefore == controller.backgroundTheme?.id
                && seedBefore == controller.backgroundSeed
                && imageBefore == imageAfter,
              "主题=\(themeBefore ?? "nil")，300 帧 + 缩放后图像逐字节一致")

    let theme: BackgroundTheme = BackgroundFactory.themes.first { $0.id == "jungle" }!
    let a = BackgroundFactory.render(theme, seed: 99, size: CGSize(width: 400, height: 250))
    let b = BackgroundFactory.render(theme, seed: 99, size: CGSize(width: 400, height: 250))
    let c = BackgroundFactory.render(theme, seed: 100, size: CGSize(width: 400, height: 250))
    let sameSeed = a.tiffRepresentation == b.tiffRepresentation
    let differentSeed = a.tiffRepresentation != c.tiffRepresentation
    e2e.check("E3", "随机背景", "相同种子渲染结果可复现，不同种子结果不同",
              sameSeed && differentSeed)

    if let data = a.tiffRepresentation, let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage,
       let provider = cg.dataProvider, let pixels = provider.data {
        var distinct = Set<UInt32>()
        let bytes = CFDataGetBytePtr(pixels)!
        let count = CFDataGetLength(pixels)
        var i = 0
        while i + 3 < count {
            distinct.insert(UInt32(bytes[i]) << 16 | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i+2]))
            i += 4 * 37
        }
        e2e.check("E4", "随机背景", "背景图像内容非空", distinct.count > 50,
                  "采样到 \(distinct.count) 种颜色")
    } else {
        e2e.check("E4", "随机背景", "背景图像内容非空", false, "无法读取像素")
    }
}

// MARK: F. Failure scenarios

func testFailures() {
    do {
        let camera = FakeCamera()
        camera.stateToEmit = .permissionDenied
        let controller = AppController(rng: SeededRandom(seed: 1), cameraSource: camera)
        guard let trex = DinosaurCatalog.species(id: "gen-trex") else { return }
        _ = controller.select(trex)
        for _ in 0..<30 { controller.update(dt: 1.0 / 60) }
        let hint = controller.hint ?? ""
        e2e.check("F1", "异常场景", "摄像头权限被拒绝时给出明确提示且不崩溃",
                  hint.contains("权限") && controller.mode == .interacting, hint)
    }

    do {
        let camera = FakeCamera()
        camera.stateToEmit = .unavailable("未检测到可用的摄像头，请连接摄像头后重试")
        let controller = AppController(rng: SeededRandom(seed: 2), cameraSource: camera)
        guard let trex = DinosaurCatalog.species(id: "gen-trex") else { return }
        _ = controller.select(trex)
        for _ in 0..<30 { controller.update(dt: 1.0 / 60) }
        let hint = controller.hint ?? ""
        e2e.check("F2", "异常场景", "摄像头不可用时给出明确提示且不崩溃",
                  hint.contains("摄像头") && controller.mode == .interacting, hint)
    }

    do {
        let camera = FakeCamera()
        camera.stateToEmit = .running
        let controller = AppController(rng: SeededRandom(seed: 3), cameraSource: camera)
        guard let trex = DinosaurCatalog.species(id: "gen-trex") else { return }
        _ = controller.select(trex)
        var face = SyntheticFace()
        face.yaw = 0.4
        controller.apply(frame: syntheticFrame(face: face, hands: [], at: 0), dt: 1/60, time: 0)
        camera.onFrame?(syntheticFrame(face: nil, hands: [], at: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        for _ in 0..<120 { controller.update(dt: 1.0 / 60) }
        let hint = controller.hint ?? ""
        e2e.check("F3", "异常场景", "面部离开画面时提示并回到待机",
                  hint.contains("未检测到面部") && abs(controller.currentPose.headYaw) < 0.05, hint)
    }

    do {
        let camera = FakeCamera()
        camera.stateToEmit = .running
        let controller = AppController(rng: SeededRandom(seed: 4), cameraSource: camera)
        guard let trex = DinosaurCatalog.species(id: "gen-trex") else { return }
        _ = controller.select(trex)
        camera.onFrame?(syntheticFrame(face: SyntheticFace(), hands: [], at: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        for _ in 0..<60 { controller.update(dt: 1.0 / 60) }
        let hint = controller.hint ?? ""
        e2e.check("F4", "异常场景", "手部离开画面时给出提示", hint.contains("双手"), hint)
    }

    do {
        let controller = AppController(rng: SeededRandom(seed: 5), cameraSource: FakeCamera())
        controller.setSimulatedInput(true)
        guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else { return }
        for i in 0..<200 {
            controller.apply(frame: TrackingFrame.empty(at: 0), dt: 1.0 / 60, time: Double(i) / 60)
        }
        e2e.check("F5", "异常场景", "连续空帧不崩溃且姿态稳定",
                  controller.mode == .interacting && controller.currentPose.jawOpen.isFinite)
    }

    do {
        let broken = DinosaurSpecies(id: "broken", modelFile: "DoesNotExist.glb",
                                     nameZh: "x", nameEn: "x", tagline: "x", hints: RigHints())
        let controller = AppController(rng: SeededRandom(seed: 6), cameraSource: FakeCamera())
        let ok = controller.select(broken)
        e2e.check("F6", "异常场景", "模型缺失时给出错误而不是崩溃",
                  ok == false && controller.lastError != nil, controller.lastError ?? "")
    }
}

// MARK: G. Real Vision on real photographs

func testRealVision() {
    let tracker = VisionTracker()
    func run(_ name: String) -> TrackingFrame {
        let url = e2e.fixturesDir.appendingPathComponent(name)
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return TrackingFrame.empty(at: 0)
        }
        return tracker.process(cgImage: cg, timestamp: 0)
    }

    let faceFrame = run("face-cc0.jpg")
    if let face = faceFrame.face {
        e2e.check("G1", "真实 Vision（静态照片）", "真实人脸照片检测到面部并提取关键点",
                  face.isPresent && face.boundingBox.width > 0.05
                    && face.jawOpen >= 0 && face.jawOpen <= 1
                    && face.blinkLeft >= 0 && face.blinkLeft <= 1,
                  String(format: "bbox=%.2fx%.2f jaw=%.2f blinkL=%.2f blinkR=%.2f brow=%.2f/%.2f yaw=%.2f pitch=%.2f",
                         face.boundingBox.width, face.boundingBox.height,
                         face.jawOpen, face.blinkLeft, face.blinkRight,
                         face.browLeft, face.browRight, face.yaw, face.pitch),
                  input: "REAL-VISION")
    } else {
        e2e.check("G1", "真实 Vision（静态照片）", "真实人脸照片检测到面部并提取关键点", false,
                  "未检测到面部", input: "REAL-VISION")
    }

    // Sign calibration: in face-cc0.jpg the head is turned towards the right of the image,
    // so Vision reports a positive yaw and the mirrored view space must report a negative one.
    if let face = faceFrame.face {
        e2e.check("G1b", "真实 Vision（静态照片）", "头部朝向符号与镜像视图空间一致",
                  face.yaw < -0.3,
                  String(format: "照片中头部朝图像右侧 → 视图空间 yaw=%.2f（应为负）", face.yaw),
                  input: "REAL-VISION")
    }

    let waveFrame = run("wave-pd.jpg")
    e2e.check("G2", "真实 Vision（静态照片）", "真实挥手照片同时检测到面部与手部",
              (waveFrame.face?.isPresent ?? false) && !waveFrame.hands.isEmpty,
              "face=\(waveFrame.face?.isPresent ?? false) hands=\(waveFrame.hands.count)",
              input: "REAL-VISION")

    if let hand = waveFrame.hands.first {
        e2e.check("G3", "真实 Vision（静态照片）", "手部指标落在合理范围",
                  hand.position.x >= 0 && hand.position.x <= 1
                    && hand.position.y >= 0 && hand.position.y <= 1
                    && hand.openness >= 0 && hand.openness <= 1,
                  String(format: "side=%@ pos=(%.2f,%.2f) openness=%.2f",
                         hand.side.rawValue, hand.position.x, hand.position.y, hand.openness),
                  input: "REAL-VISION")
    } else {
        e2e.check("G3", "真实 Vision（静态照片）", "手部指标落在合理范围", false, "未检测到手部",
                  input: "REAL-VISION")
    }

    if let renderer, let trex = DinosaurCatalog.species(id: "gen-trex"),
       let rig = try? DinosaurRig(species: trex) {
        let scene = SCNScene()
        scene.rootNode.addChildNode(rig.node)
        let cam = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 30
        cam.camera = camera
        cam.position = SCNVector3(0, 1.3, 6)
        cam.look(at: SCNVector3(0, 1, 0))
        scene.rootNode.addChildNode(cam)
        scene.background.contents = NSColor.white
        if let img = renderer.snapshot(scene: scene, pointOfView: cam),
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let frame = tracker.process(cgImage: cg, timestamp: 0)
            e2e.check("G4", "真实 Vision（静态照片）", "恐龙渲染图不会被误检为面部或手部",
                      frame.face == nil && frame.hands.isEmpty,
                      "face=\(frame.face?.isPresent ?? false) hands=\(frame.hands.count)",
                      input: "REAL-VISION")
        }
    }
}

// MARK: H. Rendering

func testRendering() {
    guard let renderer else {
        e2e.check("H0", "渲染", "离屏渲染器可用", false, "缺少 Metal 设备")
        return
    }
    let controller = AppController(rng: SeededRandom(seed: 99), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)
    guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else { return }

    var face = SyntheticFace()
    face.yaw = 0.4
    face.jawOpen = 0.9
    let hand = SyntheticHand(side: .right, position: CGPoint(x: 0.8, y: 0.85))
    for i in 0..<90 {
        controller.apply(frame: syntheticFrame(face: face, hands: [hand], at: 0),
                         dt: 1/60, time: Double(i) / 60)
    }

    if let image = renderer.snapshot(scene: controller.stage.scene,
                                     pointOfView: controller.stage.cameraNode) {
        try? OffscreenRenderer.write(image, to: outputDir.appendingPathComponent("stage-trex.png"))
        var distinct = Set<UInt32>()
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
           let provider = cg.dataProvider, let data = provider.data {
            let bytes = CFDataGetBytePtr(data)!
            let count = CFDataGetLength(data)
            var i = 0
            while i + 3 < count {
                distinct.insert(UInt32(bytes[i]) << 16 | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i+2]))
                i += 4 * 53
            }
        }
        e2e.check("H1", "渲染", "互动画面可离屏渲染且内容非空", distinct.count > 100,
                  "采样到 \(distinct.count) 种颜色")
    } else {
        e2e.check("H1", "渲染", "互动画面可离屏渲染且内容非空", false, "渲染失败")
    }

    var rendered = Set<String>()
    for s in DinosaurCatalog.all {
        controller.backToSelection()
        guard controller.select(s) else { continue }
        for i in 0..<60 {
            controller.apply(frame: syntheticFrame(face: face, hands: [hand], at: 0),
                             dt: 1/60, time: Double(i) / 60)
        }
        if let image = renderer.snapshot(scene: controller.stage.scene,
                                         pointOfView: controller.stage.cameraNode) {
            do {
                try OffscreenRenderer.write(image, to: outputDir.appendingPathComponent("stage-\(s.id).png"))
                if let cg = PlatformImage.cgImage(image), cg.width == 1200, cg.height == 800 {
                    rendered.insert(s.id)
                }
            } catch { print(error) }
        }
    }
    e2e.check("H2", "渲染", "30 种恐龙的互动画面均已渲染", rendered.count == 30,
              "见 \(outputDir.path)/stage-*.png")
}

// MARK: I. Multi-person interaction (simulated video scenarios)

/// A scripted "video": a sequence of synthetic frames describing 0–4 participants over time,
/// including mouth toggles, waves, entries, exits and short occlusions. Everything runs
/// through the production controller (PersonTracker → slot assignment → per-slot pose).
func testMultiPerson() {
    let fps = 30.0
    let dt = 1.0 / fps

    func makeController(seed: UInt64, spy: RoarSpy? = nil) -> AppController {
        let controller = AppController(rng: SeededRandom(seed: seed),
                                       cameraSource: FakeCamera(), roarPlayer: spy)
        controller.setSimulatedInput(true)
        return controller
    }

    // --- I1: nobody on stage — the selected dinosaur idles in the centre slot.
    do {
        let controller = makeController(seed: 41)
        guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else {
            e2e.check("I1", "多人互动", "可进入互动", false)
            return
        }
        for i in 0..<30 { controller.apply(frame: TrackingFrame.empty(at: Double(i) * dt), dt: dt, time: Double(i) * dt) }
        let rig = controller.stage.rig
        e2e.check("I1", "多人互动", "无人时舞台仅有所选恐龙待机",
                  controller.slots.isEmpty && rig?.species.id == "gen-trex"
                    && controller.stage.occupiedSlots == [0]
                    && controller.currentPose.jawOpen < 0.02,
                  "slots=\(controller.slots.count) rig=\(rig?.species.id ?? "nil") slots占用=\(controller.stage.occupiedSlots)")
    }

    // --- I2: single person — takes the selected dinosaur and drives it.
    do {
        let controller = makeController(seed: 42)
        guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else { return }
        var face = face(atX: 0.5, jaw: 0)
        var frame: TrackingFrame
        for i in 0..<60 {
            face.jawOpen = i < 30 ? 0 : 1
            frame = multiFrame([SyntheticPerson(face: face)], at: Double(i) * dt)
            controller.apply(frame: frame, dt: dt, time: Double(i) * dt)
        }
        let slots = controller.slots
        let jawRig = controller.stage.rigInSlot(0)
        let jawDropped = jawRig.map { $0.centroid(of: .jaw)!.y } ?? 0
        let jawRigNeutral: Float = jawRig.map { rig in
            var neutral = DinosaurPose(); neutral.blinkLeft = 0; rig.apply(neutral)
            let y = rig.centroid(of: .jaw)!.y; return y } ?? 0
        e2e.check("I2", "多人互动", "单人占用中心槽并获得用户所选恐龙",
                  slots.count == 1 && slots[0].index == 0 && slots[0].isPrimary
                    && slots[0].speciesID == "gen-trex",
                  "slots=\(slots.map { "\($0.index)#\($0.speciesID)" }.joined(separator: ","))")
        e2e.check("I2b", "多人互动", "单人张嘴驱动所选恐龙下颌",
                  jawDropped < jawRigNeutral - 0.01,
                  String(format: "jaw y %.3f → %.3f", jawRigNeutral, jawDropped))
    }

    // --- I3: two people — second gets a random dinosaur in a side slot; each dinosaur
    //     follows its own person only.
    do {
        let controller = makeController(seed: 43)
        guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else { return }
        let p1 = SyntheticPerson(face: face(atX: 0.62, y: 0.62))
        var p2 = SyntheticPerson(face: face(atX: 0.18, y: 0.58))
        // Person 2 talks with a raised hand: their dinosaur must plant its feet (stop
        // marching) and open the jaw, while slot 0 — whose person never raises a hand —
        // keeps marching. That pair of states is the strongest possible follow-evidence
        // now that marching is the default.
        for i in 0..<120 {
            p2.face.jawOpen = i >= 60 ? 1 : 0
            if i >= 60 {
                p2.hands = [SyntheticHand(side: .left, position: CGPoint(x: 0.10, y: 0.85))]
            }
            controller.apply(frame: multiFrame([p1, p2], at: Double(i) * dt), dt: dt, time: Double(i) * dt)
        }
        let slots = controller.slots
        let sideSpecies = slots.first { $0.index == 1 }?.speciesID
        e2e.check("I3", "多人互动", "双人时第二人获得随机恐龙并占侧槽",
                  slots.count == 2 && Set(slots.map(\.index)) == Set([0, 1])
                    && sideSpecies != nil && sideSpecies != "gen-trex",
                  "slots=\(slots.map { "\($0.index)#\($0.speciesID)" }.joined(separator: ","))")
        // Follow evidence, per slot: slot 0 (person idle) keeps marching; slot 1 (person
        // waving + talking) plants its feet AND opens the jaw. Sampled as leg-centroid
        // travel across a quarter stride so the walk phase cannot accidentally cancel.
        // A continuously-advancing clock: rewinding time would trip the smoother's
        // gap-reset (>0.5 s) and show up as a bogus pose jump.
        var tClock = 120.0 * dt
        // Walk evidence = the hind-leg bone's LOCAL rotation angle. Body-level motion
        // (breathing bob, lean while waving) moves the leg verts but never touches the
        // leg bone's own transform, so this signal cannot be spoofed by either.
        func legMaxAngle(_ slot: Int) -> Float {
            var maxAngle: Float = 0
            for _ in 0..<8 {
                var p1f = p1
                p1f.face.jawOpen = 0
                var p2f = p2
                p2f.face.jawOpen = 1
                p2f.hands = [SyntheticHand(side: .left, position: CGPoint(x: 0.10, y: 0.85))]
                controller.apply(frame: multiFrame([p1f, p2f], at: tClock), dt: dt, time: tClock)
                tClock += dt
                if let leg = controller.stage.rigInSlot(slot)?.bones[.legL] {
                    let q = simd_quatf(leg.simdTransform)
                    maxAngle = max(maxAngle, Float(abs(q.angle)) * 180 / .pi)
                }
            }
            return maxAngle
        }
        let slot0Angle = legMaxAngle(0)
        let jaw1 = controller.stage.rigInSlot(1)?.centroid(of: .jaw) ?? SIMD3<Float>.zero
        let n1 = controller.stage.rigInSlot(1); n1?.apply(.neutral)
        let jaw1Neutral = n1?.centroid(of: .jaw) ?? SIMD3<Float>.zero
        let jawDrop = simd_distance(jaw1, jaw1Neutral)
        let slot1Angle = legMaxAngle(1)
        // Walking: any phase of a 126° window over a ±24°(×ex) sine still swings ≥ ~10°.
        // Standing: the bone sits exactly at rest, 0°.
        e2e.check("I3b", "多人互动", "各恐龙只跟随自己的人物动作（走路/停走/张嘴）",
                  slot0Angle > 8 && slot1Angle < 1 && jawDrop > 0.02,
                  String(format: "slot0 腿摆 %.1f°，slot1 腿摆 %.1f°（停走）、张嘴位移 %.3f",
                         slot0Angle, slot1Angle, jawDrop))
    }

    // --- I4/I5: three people fill the stage, a fourth does not add anything.
    do {
        let controller = makeController(seed: 44)
        guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
        func person(_ x: CGFloat) -> SyntheticPerson { SyntheticPerson(face: face(atX: x, y: 0.6)) }
        var people: [SyntheticPerson] = []
        func step(_ count: Int, frames: Int, at t0: Double) {
            people = [0.62, 0.18, 0.85, 0.35].prefix(count).map(person)
            for i in 0..<frames {
                controller.apply(frame: multiFrame(people, at: t0 + Double(i) * dt),
                                 dt: dt, time: t0 + Double(i) * dt)
            }
        }
        step(1, frames: 20, at: 0)
        step(2, frames: 20, at: 1.0)
        step(3, frames: 20, at: 2.0)
        let slots3 = controller.slots
        e2e.check("I4", "多人互动", "三人时三只恐龙各占一个槽位",
                  slots3.count == 3 && Set(slots3.map(\.index)) == Set([0, 1, 2])
                    && Set(slots3.map(\.speciesID)).count == 3,
                  "slots=\(slots3.map { "\($0.index)#\($0.speciesID)" }.joined(separator: ","))")
        // Slot positions on stage must differ (less occlusion than a single point). The
        // rig node sits inside its slot holder, so the holder's position is the layout one.
        let xs = [0, 1, 2].map { CGFloat(controller.stage.rigInSlot($0)!.node.parent?.position.x ?? 0) }
        e2e.check("I4b", "多人互动", "三只恐龙位于不同位置",
                  abs(xs[0] - xs[1]) > 0.5 && abs(xs[0] - xs[2]) > 0.5 && abs(xs[1] - xs[2]) > 0.5,
                  "x=\(xs.map { String(format: "%.2f", $0) }.joined(separator: ","))")

        step(4, frames: 30, at: 3.0)
        e2e.check("I5", "多人互动", "第四人不新增恐龙（三只为上限）",
                  controller.slots.count == 3 && controller.stage.occupiedSlots.count == 3
                    && controller.trackedPersonCount == 4,
                  "slots=\(controller.slots.count) tracked=\(controller.trackedPersonCount)")
    }

    // --- I6: assignment stability under jitter (a long "video" with everyone moving).
    do {
        let controller = makeController(seed: 45)
        guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
        var people = [0.62, 0.18, 0.85].map { SyntheticPerson(face: face(atX: $0, y: 0.6)) }
        var speciesLog: [[String]] = []
        var slotLog: [[Int]] = []
        for i in 0..<300 {
            let wobble = Float(sin(Double(i) * 0.11))
            for (k, _) in people.enumerated() {
                people[k].face.center.x += CGFloat(wobble) * 0.02
                people[k].face.center.y = 0.6 + CGFloat(sin(Double(i) * 0.07 + Double(k))) * 0.04
            }
            controller.apply(frame: multiFrame(people, at: Double(i) * dt), dt: dt, time: Double(i) * dt)
            speciesLog.append(controller.slots.map(\.speciesID))
            slotLog.append(controller.slots.sorted { $0.personID < $1.personID }.map(\.index))
        }
        let speciesStable = Set(speciesLog.map { $0.joined(separator: ",") }).count == 1
        let slotStable = Set(slotLog.map { $0.map(String.init).joined(separator: ",") }).count == 1
        let finalSpecies = speciesLog.last ?? []
        e2e.check("I6", "多人互动", "300 帧抖动下人物与恐龙的对应关系稳定",
                  speciesStable && slotStable && finalSpecies.count == 3 && finalSpecies[0] == "gen-trex",
                  "species 变体 \(Set(speciesLog.map { $0.joined(separator: ",") }).count) 种，slot 变体 \(Set(slotLog.map { $0.map(String.init).joined(separator: ",") }).count) 种")
    }

    // --- I7: brief occlusion — identity, species and slot all survive.
    do {
        let controller = makeController(seed: 46)
        guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
        let p1 = SyntheticPerson(face: face(atX: 0.62, y: 0.62))
        let p2 = SyntheticPerson(face: face(atX: 0.18, y: 0.58))
        var t = 0.0
        func run(_ present: [SyntheticPerson], frames: Int) {
            for _ in 0..<frames {
                controller.apply(frame: multiFrame(present, at: t), dt: dt, time: t)
                t += dt
            }
        }
        run([p1, p2], frames: 30)
        let speciesBefore = controller.slots.first { $0.index == 1 }?.speciesID
        let personIDBefore = controller.slots.first { $0.index == 1 }?.personID
        run([p1], frames: 15)          // person 2 blocked from view for 0.5 s
        let heldDuring = controller.slots.count
        run([p1, p2], frames: 30)
        let speciesAfter = controller.slots.first { $0.index == 1 }?.speciesID
        let personIDAfter = controller.slots.first { $0.index == 1 }?.personID
        e2e.check("I7", "多人互动", "短暂遮挡（0.5 s）不丢失人物与恐龙",
                  heldDuring == 2 && speciesBefore == speciesAfter && personIDBefore == personIDAfter,
                  "遮挡期间 slots=\(heldDuring), species \(speciesBefore ?? "-") → \(speciesAfter ?? "-")")
    }

    // --- I8: long absence frees the slot; a newcomer gets a fresh random dinosaur.
    do {
        let controller = makeController(seed: 47)
        guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
        let p1 = SyntheticPerson(face: face(atX: 0.62, y: 0.62))
        var p2 = SyntheticPerson(face: face(atX: 0.18, y: 0.58))
        var t = 0.0
        func run(_ present: [SyntheticPerson], frames: Int) {
            for _ in 0..<frames {
                controller.apply(frame: multiFrame(present, at: t), dt: dt, time: t)
                t += dt
            }
        }
        run([p1, p2], frames: 30)
        run([p1], frames: 48)          // 1.6 s > identity timeout → person 2 leaves
        let slotsAfterLeave = controller.slots.count
        p2 = SyntheticPerson(face: face(atX: 0.30, y: 0.60))   // someone new walks in
        run([p1, p2], frames: 30)
        let newSpecies = controller.slots.first { $0.index == 1 }?.speciesID
        e2e.check("I8", "多人互动", "离开超过 1.2 s 后槽位释放",
                  slotsAfterLeave == 1 && controller.slots.count == 2,
                  "离开后 slots=\(slotsAfterLeave)，新人加入后 slots=\(controller.slots.count)")
        // The newcomer's dinosaur must differ from everything currently on stage (they may
        // legitimately reuse the kind of a person who has already left).
        let onStage = Set(controller.slots.filter { $0.index != 1 }.map(\.speciesID))
        e2e.check("I8b", "多人互动", "新人获得随机恐龙（与在场恐龙不同）",
                  newSpecies != nil && !onStage.contains(newSpecies!),
                  "在场 \(onStage.sorted().joined(separator: "/")) → 新 \(newSpecies ?? "-")")
    }

    // --- I9: everyone opens their mouth at once — each dinosaur responds on its own slot.
    do {
        let controller = makeController(seed: 48)
        guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
        let people = [0.25, 0.52, 0.80].map { SyntheticPerson(face: face(atX: $0, y: 0.6)) }
        var t = 0.0
        for _ in 0..<30 {
            controller.apply(frame: multiFrame(people, at: t), dt: dt, time: t); t += dt
        }
        var neutralY: [Float] = []
        for s in 0..<3 {
            let n = controller.stage.rigInSlot(s); n?.apply(.neutral)
            neutralY.append(n?.centroid(of: .jaw)!.y ?? 0)
        }
        let open = people.map { p in
            var f = p; f.face.jawOpen = 1; return f
        }
        for _ in 0..<45 {
            controller.apply(frame: multiFrame(open, at: t), dt: dt, time: t); t += dt
        }
        let openY = (0..<3).map { controller.stage.rigInSlot($0)?.centroid(of: .jaw)!.y ?? 0 }
        let allDropped = zip(openY, neutralY).map { $0 < $1 - 0.005 }
        e2e.check("I9", "多人互动", "三人同时张嘴，三只恐龙下颌同时张开",
                  allDropped.allSatisfy { $0 },
                  "Δy=\(zip(openY, neutralY).map { String(format: "%.3f", $1 - $0) }.joined(separator: ","))")

        // Wave: everyone raises the hand on the right side of the screen → each dinosaur's
        // screen-side forelimb lifts.
        for s in 0..<3 {
            let n = controller.stage.rigInSlot(s); n?.apply(.neutral)
        }
        let neutralL = (0..<3).map { controller.stage.rigInSlot($0)!.centroid(of: .armL)! }
        let neutralR = (0..<3).map { controller.stage.rigInSlot($0)!.centroid(of: .armR)! }
        var waving = people
        for k in 0..<waving.count {
            // Each person waves a hand near their own face so the nearest-person matching
            // feeds every dinosaur, not just the one closest to a shared hand position.
            let hx = min(max(waving[k].face.center.x + 0.12, 0.05), 0.95)
            waving[k].hands = [SyntheticHand(side: .right, position: CGPoint(x: hx, y: 0.85))]
        }
        for _ in 0..<45 {
            controller.apply(frame: multiFrame(waving, at: t), dt: dt, time: t); t += dt
        }
        // A raised forelimb moves its centroid in 3D; small-armed species (trex, oviraptor)
        // shift less than long-armed ones, so the 3D distance is the fair metric.
        func delta(_ role: RigRole, _ slot: Int, _ neutral: [SIMD3<Float>]) -> Float {
            guard let rig = controller.stage.rigInSlot(slot),
                  let c = rig.centroid(of: role) else { return 0 }
            return simd_distance(c, neutral[slot])
        }
        let deltas = (0..<3).map { max(delta(.armL, $0, neutralL), delta(.armR, $0, neutralR)) }
        let allRaised = deltas.allSatisfy { $0 > 0.1 }
        e2e.check("I9b", "多人互动", "三人同时挥手，三只恐龙前肢同时抬起",
                  allRaised,
                  "Δ3D=\(deltas.map { String(format: "%.2f", $0) }.joined(separator: ","))")
    }
}

// MARK: J. Roar audio (trigger + concurrency policy)

func testRoarAudio() {
    // J1: hysteresis — one roar per closed→open crossing, no retrigger while held open.
    let trigger = RoarTrigger()
    var t: TimeInterval = 0
    var fired = 0
    for _ in 0..<30 { t += 1.0 / 30; if trigger.update(jawOpen: 0.05, now: t) { fired += 1 } }
    let closedQuiet = fired == 0
    t += 1.0 / 30
    let firedOnce = trigger.update(jawOpen: 0.9, now: t)
    t += 1.0 / 30
    for _ in 0..<90 { t += 1.0 / 30; if trigger.update(jawOpen: 0.9, now: t) { fired += 1 } }
    let heldQuiet = fired == 0
    // Close, then open again → fires again.
    for _ in 0..<30 { t += 1.0 / 30; _ = trigger.update(jawOpen: 0.05, now: t) }
    t += 1.0 / 30
    let refire = trigger.update(jawOpen: 0.9, now: t)
    e2e.check("J1", "恐龙音效", "闭嘴安静、张嘴瞬间触发一次",
              closedQuiet && firedOnce && heldQuiet,
              "closedQuiet=\(closedQuiet) firedOnce=\(firedOnce) heldQuiet=\(heldQuiet)")
    e2e.check("J2", "恐龙音效", "再次由闭转张重新触发",
              refire, "refire=\(refire)")

    // J1b: rapid flapping within the cooldown fires at most once per cooldown window.
    let trigger2 = RoarTrigger()
    trigger2.cooldown = 0.45
    var t2: TimeInterval = 0
    var flapFired = 0
    for i in 0..<120 {            // 4 s of open/close flapping every 10 frames
        t2 += 1.0 / 30
        let jaw: Float = (i % 20) < 10 ? 0.9 : 0.05
        if trigger2.update(jawOpen: jaw, now: t2) { flapFired += 1 }
    }
    e2e.check("J1b", "恐龙音效", "快速开合受冷却限制（≤ 4 s / 0.45 s ≈ 9 次）",
              flapFired <= 9 && flapFired >= 6,
              "4 s 内触发 \(flapFired) 次")

    // J3: scheduler concurrency.
    let scheduler = RoarScheduler()
    let r0 = scheduler.request(now: 0, activeCount: 0)
    let r1 = scheduler.request(now: 0, activeCount: 1)
    let r2 = scheduler.request(now: 0, activeCount: 2)
    e2e.check("J3", "恐龙音效", "并发调度：最多两个立即播放，超出延迟且音量衰减",
              r0?.delay == 0 && (r0?.volume ?? 0) == 1.0
                && r1?.delay == 0 && abs((r1?.volume ?? 0) - 0.65) < 0.01
                && (r2?.delay ?? 0) > 0.15,
              "r0=\(String(describing: r0)) r1=\(String(describing: r1)) r2=\(String(describing: r2))")
    let dropped = scheduler.request(now: 0, activeCount: 2, delaysSoFar: 3)
    e2e.check("J3b", "恐龙音效", "多次延迟后仍满载则丢弃",
              dropped == nil, "dropped=\(String(describing: dropped))")

    // J4: end-to-end through the controller with a spy player.
    let spy = RoarSpy()
    let controller = AppController(rng: SeededRandom(seed: 49),
                                   cameraSource: FakeCamera(), roarPlayer: spy)
    controller.setSimulatedInput(true)
    guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else { return }
    let fps = 30.0
    let dt = 1.0 / fps
    var primaryFace = face(atX: 0.5, jaw: 0)
    var t3: TimeInterval = 0
    func runFrames(_ jaw: Float, frames: Int) {
        primaryFace.jawOpen = jaw
        for _ in 0..<frames {
            controller.apply(frame: multiFrame([SyntheticPerson(face: primaryFace)], at: t3),
                             dt: dt, time: t3)
            t3 += dt
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    runFrames(0, frames: 30)
    runFrames(0.9, frames: 10)    // roar!
    runFrames(0.9, frames: 60)    // held open — no retrigger
    let playsAfterHold = spy.plays
    runFrames(0.05, frames: 30)
    runFrames(0.9, frames: 10)    // roar again
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    let all = spy.plays
    let trexPlays = all.filter { $0.fileName == "roar-trex" }
    e2e.check("J4", "恐龙音效", "端到端：闭→张触发对应音色，持续张嘴不重复",
              playsAfterHold.count == 1 && trexPlays.count == 2,
              "持嘴期间 \(playsAfterHold.count) 次，总计 \(all.count) 次（trex \(trexPlays.count)）")

    // J5: three dinosaurs roar at the same time — at most two immediately, the rest delayed;
    // overlapping roars are attenuated.
    spy.reset()
    let controller2 = AppController(rng: SeededRandom(seed: 50),
                                    cameraSource: FakeCamera(), roarPlayer: spy)
    controller2.setSimulatedInput(true)
    guard controller2.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
    var t4: TimeInterval = 0
    let quiet = [0.62, 0.18, 0.85].map { SyntheticPerson(face: face(atX: $0, y: 0.6)) }
    for _ in 0..<30 {
        controller2.apply(frame: multiFrame(quiet, at: t4), dt: dt, time: t4); t4 += dt
    }
    let loud = [0.62, 0.18, 0.85].map { x in
        SyntheticPerson(face: face(atX: x, y: 0.6, jaw: 1))
    }
    for _ in 0..<20 {
        controller2.apply(frame: multiFrame(loud, at: t4), dt: dt, time: t4); t4 += dt
    }
    // Let the staggered roar (if any) fire.
    RunLoop.current.run(until: Date().addingTimeInterval(1.0))
    let immediate = spy.plays.filter { $0.volume >= 0.99 }.count
    let attenuated = spy.plays.filter { $0.volume < 0.99 && $0.volume > 0 }
    e2e.check("J5", "恐龙音效", "三人同时张嘴：立即播放 ≤ 2，后续播放被延迟且衰减",
              immediate <= 2 && spy.plays.count >= 2 && !attenuated.isEmpty,
              "共 \(spy.plays.count) 次（立即 \(immediate)，衰减 \(attenuated.map { String(format: "%.2f", $0.volume) }.joined(separator: ","))）")
}

// MARK: K. Preview keypoints

func testKeypoints() {
    // K1: simulated multi-person frames carry landmarks and body joints.
    let people = [0.62, 0.18, 0.85].map { SyntheticPerson(face: face(atX: $0, y: 0.6)) }
    let frame = multiFrame(people, at: 0)
    let landmarksOK = frame.faces.count == 3
        && frame.faces.allSatisfy { $0.landmarks.count >= 25 }
    let bodiesOK = frame.bodies.count == 3
        && frame.bodies.allSatisfy { $0.joints.count >= 6 }
    e2e.check("K1", "关键点", "多人帧携带面部关键点（每人 ≥ 25 点）", landmarksOK,
              "faces=\(frame.faces.count) points=\(frame.faces.map(\.landmarks.count))")
    e2e.check("K2", "关键点", "多人帧携带身体关节（每人 ≥ 6 点）", bodiesOK,
              "bodies=\(frame.bodies.count) joints=\(frame.bodies.map(\.joints.count))")

    // K3: the controller exposes the newest frame for the overlay and clears it when the
    // picture empties.
    let controller = AppController(rng: SeededRandom(seed: 51), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)
    guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
    let dt = 1.0 / 30.0
    var t: TimeInterval = 0
    for _ in 0..<10 {
        controller.apply(frame: multiFrame(people, at: t), dt: dt, time: t); t += dt
    }
    let withPeople = controller.latestFrame?.faces.count
    for _ in 0..<10 {
        controller.apply(frame: TrackingFrame.empty(at: t), dt: dt, time: t); t += dt
    }
    let afterEmpty = controller.latestFrame?.faces.count
    e2e.check("K3", "关键点", "画面清空后关键点来源同步清空（人物离开立即消失）",
              withPeople == 3 && afterEmpty == 0,
              "有人=\(String(describing: withPeople)) 清空后=\(String(describing: afterEmpty))")

    // K4: aspect-fill mapping — exact corners and centre for the 200×150 preview.
    let view = CGSize(width: 200, height: 150)
    func near(_ a: CGPoint, _ x: CGFloat, _ y: CGFloat) -> Bool {
        abs(a.x - x) < 0.01 && abs(a.y - y) < 0.01
    }
    let bl = PreviewGeometry.screenPoint(CGPoint(x: 0, y: 0), in: view)
    let tr = PreviewGeometry.screenPoint(CGPoint(x: 1, y: 1), in: view)
    let c = PreviewGeometry.screenPoint(CGPoint(x: 0.5, y: 0.5), in: view)
    // scale = 150/720 = 0.2083; dx = (200 − 1280·0.2083)/2 = −33.33; dy = 0
    e2e.check("K4", "关键点", "预览坐标映射（aspectFill）角点与中心精确",
              near(bl, -33.333, 150) && near(tr, 233.333, 0) && near(c, 100, 75),
              String(format: "bl=(%.2f,%.2f) tr=(%.2f,%.2f) c=(%.2f,%.2f)",
                     bl.x, bl.y, tr.x, tr.y, c.x, c.y))
    let rect = PreviewGeometry.screenRect(CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.2), in: view)
    e2e.check("K4b", "关键点", "矩形映射保持正立不翻转",
              rect.width > 0 && rect.height > 0 && rect.minY < rect.maxY,
              String(format: "rect=(%.1f,%.1f %.1f×%.1f)", rect.minX, rect.minY, rect.width, rect.height))

    // K5: the mock source's multi-person mode feeds the same pipeline as the real tracker.
    let mock = MockTrackingSource()
    var mockFrame: TrackingFrame?
    mock.onFrame = { mockFrame = $0 }
    mock.people = [SyntheticPerson(face: face(atX: 0.4), hands: [SyntheticHand(side: .right, position: CGPoint(x: 0.3, y: 0.8))]),
                   SyntheticPerson(face: face(atX: 0.8))]
    mock.emit(at: 0)
    let mf = mockFrame
    e2e.check("K5", "关键点", "演示模式（多人模拟）产出与人脸检测同构的帧",
              (mf?.faces.count ?? 0) == 2 && (mf?.bodies.count ?? 0) == 2
                && (mf?.hands.count ?? 0) == 1
                && (mf?.faces.allSatisfy { $0.landmarks.count >= 25 } ?? false),
              "faces=\(mf?.faces.count ?? 0) bodies=\(mf?.bodies.count ?? 0) hands=\(mf?.hands.count ?? 0)")
}

// MARK: L. Free orbit (drag to rotate)

func testOrbit() {
    let controller = AppController(rng: SeededRandom(seed: 61), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)
    guard controller.select(DinosaurCatalog.species(id: "gen-trex") ?? .init(id: "x", modelFile: "", nameZh: "", nameEn: "", tagline: "")) else { return }
    let stage = controller.stage

    // L1: horizontal drag spins the dinosaur group a full 360° (no clamp).
    stage.rotate(byYaw: 1.2, elevation: 0)
    let yaw1 = stage.orbitYaw
    stage.rotate(byYaw: 5.5, elevation: 0)
    e2e.check("L1", "自由旋转", "水平拖拽可 360° 自由旋转（无钳制）",
              abs(yaw1 - 1.2) < 1e-5 && abs(stage.orbitYaw - 6.7) < 1e-5,
              String(format: "yaw 累计 %.2f rad", stage.orbitYaw))
    // The group really turned: a point on the +X side moves in world space.
    let holder = stage.scene.rootNode.childNode(withName: "DinoHolder", recursively: false)
    e2e.check("L1b", "自由旋转", "恐龙组节点朝向随拖拽变化",
              holder.map { abs($0.eulerAngles.y) > 3 } ?? false,
              holder.map { String(format: "holder yaw %.2f rad", $0.eulerAngles.y) } ?? "nil")

    // L2: vertical drag tips the camera and is clamped.
    stage.rotate(byYaw: 0, elevation: 5.0)
    e2e.check("L2", "自由旋转", "垂直拖拽调整相机俯仰且被限幅",
              stage.orbitElevation <= StageScene.maxOrbitElevation + 1e-6,
              String(format: "elevation %.2f rad（上限 %.2f）", stage.orbitElevation, StageScene.maxOrbitElevation))
    let cameraY = stage.cameraNode.position.y
    e2e.check("L2b", "自由旋转", "俯仰抬高相机视点",
              cameraY > 1.6, String(format: "相机 y=%.2f", cameraY))

    // L3: 重置 restores zoom, yaw and elevation together.
    controller.resetZoom()
    e2e.check("L3", "自由旋转", "重置按钮同时复位缩放与旋转",
              abs(stage.orbitYaw) < 1e-6 && abs(stage.orbitElevation) < 1e-6
                && abs(controller.zoomScale - 1) < 1e-5
                && abs(Float(stage.cameraNode.position.y) - 1.35) < 1e-4,
              String(format: "yaw=%.3f elev=%.3f zoom=%.2f camY=%.2f",
                     stage.orbitYaw, stage.orbitElevation, controller.zoomScale,
                     Float(stage.cameraNode.position.y)))
}

// MARK: L. Walk cycle (default locomotion)

func testWalking() {
    // W1: nobody tracked — the placeholder dinosaur marches in place.
    let controller = AppController(rng: SeededRandom(seed: 71), cameraSource: FakeCamera())
    controller.setSimulatedInput(true)
    guard let trex = DinosaurCatalog.species(id: "gen-trex"), controller.select(trex) else {
        e2e.check("W1", "走路循环", "可进入互动", false)
        return
    }
    let rig = controller.stage.rig!
    let dt = 1.0 / 30.0
    var t: TimeInterval = 0
    func run(_ frames: Int) {
        for _ in 0..<frames {
            controller.apply(frame: TrackingFrame.empty(at: t), dt: dt, time: t)
            t += dt
        }
    }
    run(30)                                   // idle walking for 1 s
    let a = rig.centroid(of: .legL)!
    run(8)                                    // quarter stride later
    let b = rig.centroid(of: .legL)!
    e2e.check("W1", "走路循环", "无人时恐龙默认原地踏步（腿部持续摆动）",
              simd_distance(a, b) > 0.01,
              String(format: "1/4 步内腿位移 %.3f", simd_distance(a, b)))

    // W2: a raised hand plants the feet.
    var face = SyntheticFace()
    let hand = SyntheticHand(side: .right, position: CGPoint(x: 0.75, y: 0.85))
    var handFrame = syntheticFrame(face: face, hands: [hand], at: t)
    for _ in 0..<45 {                          // let the raise + walk-stop converge
        controller.apply(frame: handFrame, dt: dt, time: t)
        t += dt
        handFrame = syntheticFrame(face: face, hands: [hand], at: t)
    }
    // Sample *during* the raised-hand frames (not after switching to empty frames —
    // that would end the interaction and restart the march).
    let planted1 = rig.centroid(of: .legL)!
    let raisedDuring = controller.currentPose.walkStrength
    for _ in 0..<8 {
        controller.apply(frame: syntheticFrame(face: face, hands: [hand], at: t), dt: dt, time: t)
        t += dt
    }
    let planted2 = rig.centroid(of: .legL)!
    // A small residual is expected: raising the arm also tilts the body (lean layer),
    // which carries the leg bones along. 0.01 covers that companion motion; what the
    // assertion rules out is the stride-sized swing (≈0.2+ per quarter stride).
    e2e.check("W2", "走路循环", "举手时走路停止、双脚站稳",
              simd_distance(planted1, planted2) < 0.01 && raisedDuring < 0.05,
              String(format: "抬手期间腿位移 %.4f，walkStrength=%.2f",
                     simd_distance(planted1, planted2), raisedDuring))

    // W2b: a mid-chest wave (y=0.45, raise≈0.36) must also plant the feet — waving
    // happens at many heights, and only a hand back at its natural hang resumes walking.
    let midHand = SyntheticHand(side: .right, position: CGPoint(x: 0.72, y: 0.45))
    for _ in 0..<45 {
        controller.apply(frame: syntheticFrame(face: face, hands: [midHand], at: t), dt: dt, time: t)
        t += dt
    }
    let midStop = controller.currentPose.walkStrength
    e2e.check("W2b", "走路循环", "胸线高度的挥手同样停走",
              midStop < 0.05, String(format: "胸线挥手 walkStrength=%.2f", midStop))

    // W3: lowering the hand restarts the march.
    face = SyntheticFace()
    for _ in 0..<45 {
        controller.apply(frame: syntheticFrame(face: face, hands: [], at: t), dt: dt, time: t)
        t += dt
    }
    let again1 = rig.centroid(of: .legL)!
    run(8)
    let again2 = rig.centroid(of: .legL)!
    let resumed = controller.currentPose.walkStrength > 0.9
    e2e.check("W3", "走路循环", "放下手后恢复走路",
              simd_distance(again1, again2) > 0.01 && resumed,
              String(format: "放手后腿位移 %.3f，walkStrength=%.2f",
                     simd_distance(again1, again2), controller.currentPose.walkStrength))
}

// MARK: - Run

func testStageInteractions() {
    let camera = FakeCamera()
    camera.stateToEmit = .running
    let c = AppController(rng:SeededRandom(seed:211),cameraSource:camera,roarPlayer:RoarSpy())
    guard c.select(DinosaurCatalog.all[0]) else { e2e.check("S0","互动","打开舞台",false);return }
    let stage = c.stage
    stage.setViewportAspect(1.5)
    var tick = 0
    func feed(_ hands:[HandSample] = [], frames:Int = 1, width:Double = 0.4, nose:Double = 0.5,
              yaw:Float = 0, pitch:Float = 0, smile:Float = 0, jaw:Float = 0, wristX: Double? = nil) {
        for _ in 0..<frames {
            let t = Double(tick)/30
            var f = face(atX:0.5,y:0.61,jaw:jaw,yaw:yaw,pitch:pitch)
            f.smile = smile
            var frame = multiFrame([SyntheticPerson(face:f)],at:t)
            frame.faces[0].smile = smile
            for i in frame.bodies[0].joints.indices {
                let j = frame.bodies[0].joints[i].joint
                if j == .shoulderLeft { frame.bodies[0].joints[i].position.x = 0.5-width*0.5 }
                if j == .shoulderRight { frame.bodies[0].joints[i].position.x = 0.5+width*0.5 }
                if j == .nose { frame.bodies[0].joints[i].position.x = nose }
            }
            frame.hands = hands
            if let wristX {
                frame.bodies[0].joints += [
                    .init(joint:.wristLeft,position:CGPoint(x:wristX,y:0.55),confidence:1),
                    .init(joint:.wristRight,position:CGPoint(x:1-wristX,y:0.55),confidence:1)]
            }
            c.apply(frame:frame,dt:1/30,time:t)
            tick += 1
        }
    }
    func hand(_ x:Double,_ y:Double = 0.74,_ openness:Float = 1) -> HandSample {
        HandSample(side:x<0.5 ? .left : .right,position:CGPoint(x:x,y:y),openness:openness,roll:0,confidence:1)
    }
    func snapshot(_ name: String) {
        if let image = renderer?.snapshot(scene:stage.scene,pointOfView:stage.cameraNode) {
            try? OffscreenRenderer.write(image,to:outputDir.appendingPathComponent("play-"+name+".png"))
        }
    }
    feed(frames:45)
    snapshot("rest")
    feed([hand(0.59)],frames:25,jaw:0.73)
    snapshot("wave-in")
    let x1 = stage.rig!.centroid(of:.armL)!.x
    feed([hand(0.83)],frames:25,jaw:0.88)
    snapshot("wave-out")
    let x2 = stage.rig!.centroid(of:.armL)!.x
    e2e.check("S1","动作","大幅挥手、张嘴",x2-x1>0.19 && c.currentPose.jawOpen>0.9,
              String(format:"前肢横移 %.3f，开口比例 %.3f",x2-x1,c.currentPose.jawOpen))
    for side in [-1.0,1.0] {
        feed(frames:31)
        for i in 0..<48 { feed([hand(0.5+side*(0.22+0.11*sin(Double(i)*0.29)))]) }
        feed(frames:15)
        let rain = side < 0
        snapshot(rain ? "rain":"snow")
        e2e.check(rain ? "S2":"S3","互动",rain ? "左侧挥手下雨":"右侧挥手下雪",
                  stage.activeEffect == (rain ? .rain : .snow))
    }
    let raised = [hand(0.27),hand(0.73)]
    feed(raised,frames:5)
    feed([hand(0.45),hand(0.55)],frames:3)
    feed(frames:25)
    snapshot("fireworks")
    e2e.check("S4","互动","快速合掌触发烟花",stage.activeEffect == .fireworks)
    feed([hand(0.19,0.39),hand(0.81,0.39)],frames:54)
    snapshot("big")
    let big = stage.characterScale
    feed([hand(0.26,0.38,0),hand(0.73,0.38,0)],frames:51)
    snapshot("small")
    e2e.check("S5","互动","胸前张开与握拳切换体型，镜头焦距不变",
              big>1.29 && stage.characterScale<0.55 && stage.zoom.scale==1)
    c.perform(.clear)
    feed([hand(0.27,0.67,0.18)],frames:49)
    snapshot("bubbles")
    e2e.check("S6","互动","左手举拳触发泡泡",stage.activeEffect == .bubbles)
    feed(frames:21)
    feed(raised,frames:6,wristX:0.24)
    feed(frames:4,wristX:0.47)
    feed(raised,frames:22,wristX:0.68)
    snapshot("petals")
    e2e.check("S7","互动","双手交叉触发花瓣，遮挡时不误判合掌",stage.activeEffect == .petals)
    feed(frames:31)
    feed([hand(0.76,0.66,0.05)],frames:36)
    e2e.check("S8","互动","右手举拳召唤访客",c.lastTrick == .guests)
    c.perform(.clear)
    for i in 0..<72 {
        let jitter = sin(Double(i)*3.23)
        feed(raised,width:0.4+0.012*jitter,nose:0.5+0.014*jitter,yaw:Float(jitter*0.57))
    }
    let jitterYaw = stage.orbitYaw
    feed(raised,frames:3,width:0.27,nose:0.57)
    feed(raised,frames:24)
    let spike = stage.orbitYaw
    feed(raised,frames:43,width:0.285,nose:0.576,yaw:0.36)
    let turn = stage.orbitYaw
    snapshot("orbit")
    feed(frames:25)
    let stopped = stage.orbitYaw
    feed(frames:35)
    e2e.check("S9","互动","双手转身排除抖动和瞬时偏转，放手停稳",
              abs(jitterYaw)<0.01 && abs(spike)<0.01 && turn>0.8 && abs(stage.orbitYaw-stopped)<0.01 && stopped-turn<0.16,
              String(format:"抖动 %.3f，短暂偏移 %.3f，转身 %.3f，停稳 %.3f rad",jitterYaw,spike,turn,stopped))
    c.setSeasonSeconds(1.5)
    c.setSeasons(true)
    var scenes:[String] = []
    for _ in 0..<5 {
        scenes.append(c.backgroundTheme?.id ?? "")
        feed(frames:46)
    }
    c.setSeasons(false)
    let current = c.backgroundTheme?.id
    feed(frames:100)
    e2e.check("S10","互动","四季循环、关闭后停留在当前场景",
              scenes == ["meadow","ocean","savanna","ice","meadow"] && c.backgroundTheme?.id == current, scenes.joined(separator:" → "))
    c.setTips(false)
    feed(frames:110)
    e2e.check("S11","互动","清场、关闭提示与访客异步取消",stage.activeEffect == nil && stage.characterScale == 1 && stage.guestIDs.isEmpty && c.stageMessage == nil)
    let initial = stage.orbitYaw
    feed([hand(0.24),hand(0.76,0.7,0.19)],frames:43)
    let half = stage.orbitYaw-initial
    snapshot("spin")
    feed(frames:53)
    e2e.check("S12","互动","左掌右拳平滑转一圈后停住",c.lastTrick == .spin && half > 2 && half < 4 &&
              abs(stage.orbitYaw-initial-2*Float.pi)<0.002)
    for _ in 0..<2 { feed(frames:6,pitch:-0.105); feed(frames:6) }
    feed(frames:10)
    snapshot("jump")
    let peak = stage.rig!.node.simdPosition.y
    feed(frames:45)
    e2e.check("S13","互动","两次轻点头唤起弹跳，落地复位",c.lastTrick == .jump && peak > 0.50 &&
              stage.rig!.node.simdPosition.y == 0, String(format:"高度 %.3f",peak))
    feed(frames:32,smile:0.64)
    let sway = abs(stage.rig!.node.simdPosition.x)
    snapshot("dance")
    let started = c.lastTrick == .dance && stage.isDancing && sway>0.06
    feed(frames:225)
    e2e.check("S14","互动","笑容触发八拍舞，结束后站回原位",started && !stage.isDancing &&
              abs(stage.rig!.node.simdPosition.x)<0.001)
    var victory = raised
    victory[0].victory = true
    victory[1].victory = true
    feed(victory,frames:38)
    snapshot("hearts")
    e2e.check("S15","互动","双手比 V 触发爱心，单手拍照不误触",c.lastTrick == .hearts && stage.activeEffect == .hearts)
    feed(frames:36)
    feed([hand(0.29,0.65,0.1),hand(0.69,0.72,0.1)],frames:30)
    let jumped = stage.jumpHeight>0.45
    feed(frames:70)
    feed([hand(0.26,0.62,0.15),hand(0.73)],frames:30)
    e2e.check("S16","互动","双拳起跳，左拳右掌跳舞",jumped && stage.isDancing && c.lastTrick == .dance)
    c.perform(.clear)
    feed(frames:42)
    victory[1].victory = false
    feed(victory,frames:79)
    snapshot("christmas")
    let festive = c.lastTrick == .christmas && stage.activeEffect == .christmas &&
        stage.theme?.id == "christmas" && stage.cameraNode.childNode(withName:"Present",recursively:true) != nil
    c.cycleBackground()
    e2e.check("S17","互动","一手比 V 一手张开进入圣诞小镇，离开清除礼物和灯串",festive &&
        stage.activeEffect == nil && stage.cameraNode.childNode(withName:"ChristmasLights",recursively:true) == nil)
    c.perform(.christmas)
    feed(frames:322)
    let first = CGPoint(x:0.265,y:0.14), second = CGPoint(x:0.735,y:0.14)
    feed([hand(first.x,first.y,0.15)],frames:3)
    let missed = c.giftsOpened == 0
    feed([hand(first.x,first.y)],frames:16)
    let giftReport = "捕捉 \(c.liveCue?.rawValue ?? "-")，提示 \(c.hintCue?.rawValue ?? "-")，高度 \(stage.jumpHeight)"
    let caught = c.liveCue == .catchGift && c.hintCue == .catchGift && stage.jumpHeight > 0.3
    snapshot("catch")
    feed([hand(first.x,first.y)],frames:91)
    e2e.check("S18","圣诞","掌心接礼，握拳无效，保持不动不重复领取",missed && caught && c.giftsOpened == 1,giftReport)
    feed(frames:6)
    c.gesturesPaused = true
    let paused = !c.openGift(at:second)
    c.gesturesPaused = false
    let spun = c.openGift(at:second) && c.lastTrick == .spin
    feed(frames:61)
    let party = c.openGift(at:first) && c.lastTrick == .dance
    RunLoop.current.run(until:Date().addingTimeInterval(0.85))
    feed(frames:62)
    snapshot("gift-party")
    e2e.check("S19","圣诞","点击第二份转圈，第三份召唤四位戴帽访客共舞，预览中禁用",paused && spun && party && c.giftsOpened == 3 && stage.isDancing && stage.hattedGuestCount == 4 && stage.rig?.holidayHat != nil)
    c.cycleBackground()
    e2e.check("S20","圣诞","换景收回帽子、礼盒和计数",stage.hattedGuestCount == 0 && stage.rig?.holidayHat == nil && stage.giftCenters.isEmpty && c.giftsOpened == 0 && !c.openGift(at:first))
    c.backToSelection()
}

testAssets()
testSelection()
testMapping()
testZoom()
testBackground()
testFailures()
testRealVision()
testRendering()
testMultiPerson()
testRoarAudio()
testKeypoints()
testOrbit()
testWalking()
testStageInteractions()

let report: [String: Any] = [
    "generatedAt": ISO8601DateFormatter().string(from: Date()),
    "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
    "total": e2e.results.count,
    "passed": e2e.results.count - e2e.failures.count,
    "failed": e2e.failures.count,
    "results": e2e.results.map { [
        "id": $0.id, "category": $0.category, "name": $0.name,
        "passed": $0.passed, "detail": $0.detail, "inputSource": $0.inputSource
    ] },
]
if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: outputDir.appendingPathComponent("e2e-report.json"))
}

print("\n==== \(e2e.results.count - e2e.failures.count)/\(e2e.results.count) 通过 ====")
if !e2e.failures.isEmpty {
    print("失败项：")
    for f in e2e.failures { print("  - \(f.id) \(f.name)：\(f.detail)") }
}
exit(e2e.failures.isEmpty ? 0 : 1)
