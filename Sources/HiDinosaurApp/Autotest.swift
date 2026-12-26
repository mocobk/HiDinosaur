import Foundation
import SwiftUI
import AppKit
import SceneKit
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif

/// Count actual SceneKit frame completions from the visible app view, excluding
/// startup, image encoding and off-screen snapshots.
private final class FrameMeter: NSObject, SCNSceneRendererDelegate {
    private let lock = NSLock()
    private var times: [Double] = []
    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        markFrame()
    }
    func markFrame() {
        lock.withLock { times.append(CACurrentMediaTime()) }
    }
    func read() -> (fps: Double, detail: String) {
        let ts = lock.withLock { times }
        guard let first = ts.first, let last = ts.last, last > first else { return (0, "没有有效渲染帧") }
        let fps = Double(ts.count - 1) / (last - first)
        let gaps = zip(ts.dropFirst(), ts).map { ($0 - $1)*1000 }.sorted()
        let p95 = gaps[Int(Double(gaps.count - 1) * 0.95)]
        return (fps, String(format: "%d 帧 / %.2f 秒，平均 %.1f fps，帧间隔 P95 %.2f ms", ts.count, last-first, fps, p95))
    }
}

/// `--autotest` mode: drives the real application instance (same controller, same view model,
/// same views) through the main user flows and writes a report plus screenshots.
///
/// What it does *not* do: it never opens the real camera and never claims that live tracking
/// was verified. Camera failure paths are exercised with `ScriptedCameraSource`.
enum Autotest {

    struct Item: Codable {
        let id: String
        let name: String
        let passed: Bool
        let detail: String
        let inputSource: String
    }

    @MainActor
    static func runIfRequested(model: AppViewModel) async {
        guard let index = CommandLine.arguments.firstIndex(of: "--autotest") else { return }
        var outputPath = "./autotest-output"
        if index + 1 < CommandLine.arguments.count,
           !CommandLine.arguments[index + 1].hasPrefix("--") {
            outputPath = CommandLine.arguments[index + 1]
        }
        let outputDir = URL(fileURLWithPath: outputPath)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        var items: [Item] = []
        func check(_ id: String, _ name: String, _ passed: Bool,
                   _ detail: String = "", input: String = "SIMULATED") {
            items.append(Item(id: id, name: name, passed: passed, detail: detail, inputSource: input))
            print("[\(passed ? "PASS" : "FAIL")] \(id) \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }

        let offscreen = CommandLine.arguments.contains("--offscreen")
        let renderer = OffscreenRenderer(size: CGSize(width: 1280, height: 800))
        func stageSnapshot(_ name: String) {
            guard let renderer else { return }
            if let image = renderer.snapshot(scene: model.controller.stage.scene,
                                             pointOfView: model.controller.stage.cameraNode) {
                try? OffscreenRenderer.write(image, to: outputDir.appendingPathComponent("\(name).png"))
            }
        }
        /// Captures the window exactly as it is composited on screen. This is the only capture
        /// that includes Metal-backed layers (SceneKit), so it is what catches clipping bugs.
        func trueWindowCapture(_ name: String) -> Bool {
            guard let window = NSApp.windows.first(where: { $0.isVisible }) else { return false }
            let id = CGWindowID(window.windowNumber)
            guard let cg = CGWindowListCreateImage(.null, .optionIncludingWindow, id,
                                                   [.boundsIgnoreFraming, .bestResolution]) else {
                return false
            }
            let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            guard let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let data = bitmap.representation(using: .png, properties: [:]) else { return false }
            try? data.write(to: outputDir.appendingPathComponent("\(name)-true.png"))
            return true
        }

        func windowSnapshot(_ name: String) {
            if !offscreen { _ = trueWindowCapture(name) }
            guard let window = NSApp.windows.first(where: { $0.isVisible }),
                  let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: outputDir.appendingPathComponent("\(name).png"))
            }
            // `cacheDisplay` does not include Metal-backed layers, so the SceneKit views are
            // captured through their own snapshot API.
            var index = 0
            for scnView in findSceneViews(in: view) {
                let image = scnView.snapshot()
                if let tiff = image.tiffRepresentation,
                   let bitmap = NSBitmapImageRep(data: tiff),
                   let data = bitmap.representation(using: .png, properties: [:]) {
                    try? data.write(to: outputDir.appendingPathComponent("\(name)-scn\(index).png"))
                }
                index += 1
            }
        }

        func findSceneViews(in view: NSView) -> [SCNView] {
            var found: [SCNView] = []
            if let scn = view as? SCNView { found.append(scn) }
            for sub in view.subviews { found.append(contentsOf: findSceneViews(in: sub)) }
            return found
        }

        NSApp.activate(ignoringOtherApps: true)
        // Let the window appear.
        try? await Task.sleep(nanoseconds: 1_200_000_000)

        check("U1", "应用启动后处于选择界面", model.mode == .selecting)
        // The product requirement is "at least 10"; the catalogue now also ships the
        // high-detail models, so assert the floor and the exact composition separately.
        check("U2", "选择界面提供至少 30 种恐龙", model.catalog.count == 30,
              "实际 \(model.catalog.count) 种")
        check("U2c", "选择界面无重复：30 物种各一项，全部程序化",
              model.catalog.allSatisfy { $0.usesGeneratedRig }
                  && Set(model.catalog.map(\.id)).count == model.catalog.count
                  && model.catalog.count == 30
                  && Set(model.catalog.map(\.nameEn)).count == 30,
              "\(model.catalog.count) 个目录项 = \(Set(model.catalog.map(\.nameEn)).count) 个物种，无重复")

        // Every card must have a real, non-blank 3D render behind it.
        var previewProblems: [String] = []
        for species in model.catalog {
            let frames = await Portraits.frames(for: species)
            if frames.count != 18 || Portraits.read(species.id + ".png")?.width != 960 {
                previewProblems.append("\(species.id): 仅 \(frames.count) 帧")
                continue
            }
            if let cg = frames.first, let provider = cg.dataProvider, let data = provider.data {
                let bytes = CFDataGetBytePtr(data)!
                let count = CFDataGetLength(data)
                var distinct = Set<UInt32>()
                var i = 0
                while i + 3 < count {
                    distinct.insert(UInt32(bytes[i]) << 16 | UInt32(bytes[i+1]) << 8 | UInt32(bytes[i+2]))
                    i += 4 * 41
                }
                if distinct.count < 40 { previewProblems.append("\(species.id): 画面近乎空白") }
            }
        }
        check("U2b", "选择界面 30 张预览图均为非空的 3D 渲染",
              previewProblems.isEmpty,
              previewProblems.isEmpty ? "每张卡片 18 帧转台序列" : previewProblems.joined(separator: "; "))
        windowSnapshot("window-selection")

        // 1. Select a dinosaur → interaction
        guard let trex = model.catalog.first(where: { $0.id == "gen-trex" }) else {
            check("U3", "目录包含霸王龙", false)
            return await finish(items: items, outputDir: outputDir)
        }
        model.select(trex)
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("U3", "选择后进入互动界面", model.mode == .interacting && model.species?.id == "gen-trex")
        check("U4", "互动界面已分配随机背景", model.backgroundName != nil,
              "背景：\(model.backgroundName ?? "nil")")

        // 2. Simulated input drives the dinosaur
        model.useSimulatedInput = true
        try? await Task.sleep(nanoseconds: 300_000_000)
        let mock = model.controller.mockSource
        var face = SyntheticFace()
        face.yaw = 0.5
        face.jawOpen = 0.9
        mock.face = face
        mock.hands = [SyntheticHand(side: .right, position: CGPoint(x: 0.78, y: 0.85))]
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        let pose = model.controller.currentPose
        check("U5", "模拟输入驱动头部与下颌",
              abs(pose.headYaw) > 0.2 && pose.jawOpen > 0.3,
              String(format: "yaw=%.2f jaw=%.2f", pose.headYaw, pose.jawOpen))
        check("U6", "模拟输入驱动前肢", pose.armRaiseLeft > 0.5,
              String(format: "armRaiseLeft=%.2f", pose.armRaiseLeft))
        stageSnapshot("stage-trex-simulated")
        windowSnapshot("window-interaction")

        let enteredClean = !model.controlsVisible
        // Dispatch mouse input locally. Do not move the user's pointer or send input
        // to other applications. The event must traverse the window's local monitor.
        if let surface = NSApp.windows.compactMap(\.contentView).flatMap(findSceneViews)
                .compactMap({ $0 as? InteractiveSCNView }).first(where: { $0.onActivity != nil }),
           let window = surface.window {
            let location = surface.convert(CGPoint(x:surface.bounds.midX,y:surface.bounds.midY),to:nil)
            if let move = NSEvent.mouseEvent(with:.mouseMoved,location:location,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:0,pressure:0) {
                NSApp.sendEvent(move)
            }
        }
        try? await Task.sleep(nanoseconds:300_000_000)
        let moved = model.controlsVisible
        windowSnapshot("controls")
        try? await Task.sleep(nanoseconds:3_100_000_000)
        check("U4b","进入无按钮，窗口内移动鼠标唤醒，静置三秒再次收起",
            enteredClean && moved && !model.controlsVisible,
            "初始隐藏 \(enteredClean)，移动唤醒 \(moved)，再次隐藏 \(!model.controlsVisible)")

        // 3. Zoom
        model.zoomIn()
        model.zoomIn()
        let zoomed = model.zoomScale
        model.zoomOut()
        check("U7", "缩放按钮可用", zoomed > 1.2 && model.zoomScale < zoomed,
              String(format: "%.2f → %.2f", zoomed, model.zoomScale))
        model.zoomReset()

        // 4. Back and switch
        let backgroundBefore = model.backgroundName
        model.back()
        try? await Task.sleep(nanoseconds: 400_000_000)
        check("U8", "返回选择界面", model.mode == .selecting)
        if let tri = model.catalog.first(where: { $0.id == "gen-triceratops" }) {
            model.select(tri)
            try? await Task.sleep(nanoseconds: 800_000_000)
            check("U9", "切换到另一只恐龙并更换背景",
                  model.species?.id == "gen-triceratops" && model.backgroundName != backgroundBefore,
                  "\(backgroundBefore ?? "nil") → \(model.backgroundName ?? "nil")")
            stageSnapshot("stage-triceratops")
        }

        // 5. Multi-person: a second simulated participant joins and later leaves.
        model.useSimulatedInput = true
        try? await Task.sleep(nanoseconds: 300_000_000)
        var primary = SyntheticFace()
        primary.yaw = 0.3
        var second = SyntheticFace()
        second.center = CGPoint(x: 0.18, y: 0.58)
        second.size = CGSize(width: 0.24, height: 0.36)
        mock.people = [SyntheticPerson(face: primary), SyntheticPerson(face: second)]
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        check("U11", "第二位参与者加入后舞台出现第二只恐龙（随机物种）",
              model.controller.slots.count == 2
                && model.controller.slots.first { $0.index == 1 }?.speciesID != nil,
              "slots=\(model.controller.slots.map { "\($0.index)#\($0.speciesID)" }.joined(separator: ","))")
        stageSnapshot("stage-multiperson")

        // Exercise the same animated three-person demo and backdrop control used in the UI.
        model.groupDemo = true
        let initialTheme = model.backgroundName
        model.controller.cycleBackground()
        try? await Task.sleep(nanoseconds: 850_000_000)
        check("U14", "换景保持三种角色同台", model.backgroundName != initialTheme &&
              Set(model.controller.slots.map(\.speciesID)).count == 3)
        let meter = FrameMeter()
        if offscreen {
            // Explicit, separate workload for a headless or locked session. Never
            // substitute it for a failed visible-window measurement.
            let begin = CACurrentMediaTime()
            var first: NSImage?, last: NSImage?
            while CACurrentMediaTime() - begin < 4 {
                if let image = autoreleasepool(invoking:{
                    renderer?.snapshot(scene:model.controller.stage.scene,
                        pointOfView:model.controller.stage.cameraNode, atTime:CACurrentMediaTime()-begin)
                }) {
                    meter.markFrame()
                    if first == nil { first = image }
                    last = image
                }
                try? await Task.sleep(nanoseconds:8_000_000)
            }
            let sample = meter.read()
            let changed = first != nil && last != nil && first?.tiffRepresentation != last?.tiffRepresentation
            if let last { try? OffscreenRenderer.write(last,to:outputDir.appendingPathComponent("offscreen-group.png")) }
            check("U15-offscreen","1280 × 800 三人模拟场景离屏持续渲染，首尾画面变化",
                  sample.fps > 30 && changed, sample.detail + "，画面变化 \(changed)",input:"OFFSCREEN")
        } else {
            let view = NSApp.windows.compactMap(\.contentView).flatMap(findSceneViews).first
            view?.delegate = meter
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            view?.delegate = nil
            let sample = meter.read()
            check("U15", "三人模拟场景持续渲染", sample.fps > 30, sample.detail)
        }
        windowSnapshot("group")
        mock.demoCount = 0

        mock.people = [SyntheticPerson(face: primary)]
        try? await Task.sleep(nanoseconds: 2_000_000_000)   // > 1.2 s identity timeout
        check("U11b", "参与者离开后其恐龙退场（槽位释放）",
              model.controller.slots.count == 1,
              "slots=\(model.controller.slots.count)")
        mock.people = []

        // 5.5. Drag-to-rotate: the stage orbits a full 360° and 重置 restores everything.
        // NSEvent deltas: +x drags right, +y drags up.
        model.rotateStage(dx: 320, dy: 60)   // simulated drag right + up
        let orbitYawAfterDrag = model.controller.stage.orbitYaw
        let elevationAfterDrag = model.controller.stage.orbitElevation
        stageSnapshot("stage-orbit")
        model.zoomReset()
        check("U12", "拖拽旋转：水平 360° 自由旋转、垂直俯仰限幅、重置复位",
              abs(orbitYawAfterDrag - 3.2) < 0.05 && elevationAfterDrag > 0
                && elevationAfterDrag <= StageScene.maxOrbitElevation + 1e-6
                && abs(model.controller.stage.orbitYaw) < 1e-6,
              String(format: "yaw=%.2f elev=%.2f → reset", orbitYawAfterDrag, elevationAfterDrag))

        // 5.6. Photo: 3 s countdown then the stage renders to ~/Pictures/HiDinosaur/.
        let picturesDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("HiDinosaur")
        let beforeCount = (try? FileManager.default.contentsOfDirectory(atPath: picturesDir.path))?.count ?? 0
        model.takePhoto()
        try? await Task.sleep(nanoseconds: 4_200_000_000)   // 3 s countdown + save
        let afterCount = (try? FileManager.default.contentsOfDirectory(atPath: picturesDir.path))?.count ?? 0
        let saved = model.lastSavedPhotoPath != nil
        stageSnapshot("stage-photo-toast")
        check("U13", "拍照：3 秒倒计时后当前画面保存到测试目录",
              saved && afterCount == beforeCount + 1,
              "文件：\(model.lastSavedPhotoPath ?? "nil")")

        // 6. Camera failure paths (scripted camera, no real permission prompt)
        model.useSimulatedInput = false
        try? await Task.sleep(nanoseconds: 400_000_000)
        let hint = model.hint ?? ""
        check("U10", "关闭演示模式后走摄像头路径并给出权限提示（脚本化摄像头，不请求系统权限）",
              model.inputMode != .simulated && hint.contains("权限"), hint, input: "SCRIPTED-CAMERA")
        stageSnapshot("stage-camera-state")

        await StageChecks.run(model:model, capture:windowSnapshot) { id, title, passed, detail in
            check(id,title,passed,detail,input:"SCRIPTED-CAMERA")
        }

        let allCues = MotionCue.allCases
        func drawIcon(_ cue:MotionCue) -> some View {
            MotionIcon(cue,height:49).frame(width:103,height:66)
                .background(Color.dinoInk,in:RoundedRectangle(cornerRadius:16))
        }
        let pixels = allCues.compactMap { cue in
            ImageRenderer(content:drawIcon(cue)).nsImage?.tiffRepresentation
        }
        let grid = Grid(horizontalSpacing:12,verticalSpacing:17) {
            ForEach(0..<5,id:\.self) { row in
                GridRow {
                    ForEach(Array(allCues.dropFirst(row*6).prefix(6)),id:\.self) { cue in
                        VStack(spacing:5) {
                            drawIcon(cue)
                            Text(cue.rawValue).font(.system(size:15,weight:.bold))
                                .foregroundStyle(Color.dinoInk)
                        }
                    }
                }
            }
        }.padding(22).background(Color(red:1,green:0.984,blue:0.932))
        let sheet = ImageRenderer(content:grid)
        sheet.scale = 2
        if let image = sheet.nsImage {
            try? OffscreenRenderer.write(image,to:outputDir.appendingPathComponent("motions.png"))
        }
        check("U4c","每个实时动作的图示单独渲染且互不相同",
              Set(pixels).count == allCues.count && allCues.count == 27,
              "\(Set(pixels).count) 张")
        let report: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "note": "应用实例级自动化测试：使用真实 AppController / AppViewModel / SwiftUI 视图；"
                  + "面部与手部输入为模拟数据，摄像头状态为脚本化状态，未验证真实摄像头追踪效果。",
            "total": items.count,
            "passed": items.filter(\.passed).count,
            "failed": items.filter { !$0.passed }.count,
            "results": items.map {
                ["id": $0.id, "name": $0.name, "passed": $0.passed,
                 "detail": $0.detail, "inputSource": $0.inputSource]
            },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report,
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: outputDir.appendingPathComponent("autotest-report.json"))
        }
        await finish(items: items, outputDir: outputDir)
    }

    @MainActor
    private static func finish(items: [Item], outputDir: URL) async {
        let failed = items.filter { !$0.passed }
        print("\n==== 应用自动化测试 \(items.count - failed.count)/\(items.count) 通过 ====")
        print("报告：\(outputDir.path)/autotest-report.json")
        exit(failed.isEmpty ? 0 : 1)
    }
}
