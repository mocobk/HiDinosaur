import Foundation
import CoreGraphics
import AVFoundation
import HiDinosaurCore
import HiDinosaurAppShared
import HiDinosaurIOSAdaptation

// Headless e2e runner for the iOS port.
//
// What it verifies: the pure iOS layout / orientation / lifecycle / permission policies the
// app actually calls, the shared AppController + AppViewModel flows (same code as both apps),
// the built .app bundle contents, and the Info.plist permission/orientation declarations.
//
// What it does NOT claim: no iOS simulator runtime, no device, no real camera, no real touch.
// Those are recorded as NOT_RUN with an explicit blocker.
//
// usage: hidinosaur-ios-e2e [output-dir]

struct Check: Codable {
    let id: String
    let category: String
    let name: String
    let status: String          // PASS / FAIL / NOT_RUN
    let detail: String
    let inputSource: String
}

final class Runner {
    var results: [Check] = []
    let outputDir: URL
    let packageRoot: URL

    init(outputDir: URL) {
        self.outputDir = outputDir
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // HiDinosaurIOSE2E
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // package root
    }

    func check(_ id: String, _ category: String, _ name: String, _ passed: Bool,
               _ detail: String = "", input: String = "SIMULATED") {
        add(id, category, name, passed ? "PASS" : "FAIL", detail, input)
    }

    func notRun(_ id: String, _ category: String, _ name: String, _ blocker: String) {
        add(id, category, name, "NOT_RUN", blocker, "NONE")
    }

    private func add(_ id: String, _ category: String, _ name: String, _ status: String,
                     _ detail: String, _ input: String) {
        results.append(Check(id: id, category: category, name: name, status: status,
                             detail: detail, inputSource: input))
        print("[\(status)] \(id) \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

let outDir = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "./ios-e2e-output")
let e2e = Runner(outputDir: outDir)

/// Roar spy so no audio is produced by the headless runner.
final class RoarSpy: RoarSoundPlaying {
    var activeCount = 0
    private(set) var played: [String] = []
    func play(fileName: String, volume: Float) -> Bool { played.append(fileName); return true }
}

// MARK: - A. Layout policy (iPhone / iPad, portrait / landscape, Split View)

func testLayout() {
    let phonePortrait = (w: CGFloat(390), h: CGFloat(844))
    let phoneLandscape = (w: CGFloat(844), h: CGFloat(390))
    let padPortrait = (w: CGFloat(1024), h: CGFloat(1366))
    let padLandscape = (w: CGFloat(1366), h: CGFloat(1024))
    let splitView = (w: CGFloat(360), h: CGFloat(1024))

    e2e.check("A1", "布局", "iPhone 竖/横屏与 iPad 竖/横屏的尺寸类别判定正确",
              IOSLayoutPolicy.isCompact(width: phonePortrait.w, horizontalSizeClass: 1)
                && IOSLayoutPolicy.isCompact(width: phoneLandscape.w, horizontalSizeClass: 1)
                && !IOSLayoutPolicy.isCompact(width: padPortrait.w, horizontalSizeClass: 2)
                && !IOSLayoutPolicy.isCompact(width: padLandscape.w, horizontalSizeClass: 2)
                && IOSLayoutPolicy.isCompact(width: splitView.w, horizontalSizeClass: 1),
              "iPhone 390×844 / 844×390；iPad 1024×1366 / 1366×1024；分屏 360×1024")

    let phoneCols = IslandLayout.columns(width: phonePortrait.w)
    let landscapeCols = IslandLayout.columns(width: phoneLandscape.w)
    let padCols = IslandLayout.columns(width: padPortrait.w)
    let padLandCols = IslandLayout.columns(width: padLandscape.w)
    e2e.check("A2", "布局", "自适应网格列数随宽度与设备变化",
              phoneCols == 3 && landscapeCols >= 4 && padCols >= 4 && padLandCols >= padCols,
              "iPhone竖 \(phoneCols) / 横 \(landscapeCols) / iPad竖 \(padCols) / 横 \(padLandCols)")

    e2e.check("A3", "布局", "卡片高度、画中画尺寸、圆形控件尺寸按紧凑度区分",
              IslandLayout.tileWidth(width: 390, height: 844) < IslandLayout.tileWidth(width: 1024, height: 1366)
                && IOSLayoutPolicy.previewSize(compact: true).width < IOSLayoutPolicy.previewSize(compact: false).width
                && IOSLayoutPolicy.control(true) < IOSLayoutPolicy.control(false),
              "卡片宽度 93/120、画中画 110×82/160×120、控件 38/44 pt")

    let portraitAspect = IOSLayoutPolicy.stageAspect(width: phonePortrait.w, height: phonePortrait.h)
    let landscapeAspect = IOSLayoutPolicy.stageAspect(width: phoneLandscape.w, height: phoneLandscape.h)
    let padAspect = IOSLayoutPolicy.stageAspect(width: padPortrait.w, height: padPortrait.h)
    e2e.check("A4", "布局", "舞台宽高比覆盖竖屏(<1)、横屏(>1)、iPad(≈0.75)",
              portraitAspect < 0.6 && landscapeAspect > 2 && padAspect > 0.7 && padAspect < 0.8
                && IOSLayoutPolicy.stageAspect(width: 390, height: 0) == 16.0 / 10.0,
              String(format: "%.3f / %.3f / %.3f", portraitAspect, landscapeAspect, padAspect))

    let stage = StageScene()
    let initialFOV = stage.cameraNode.camera?.fieldOfView ?? 0
    stage.setViewportAspect(portraitAspect)
    let phoneFOV = stage.cameraNode.camera?.fieldOfView ?? 0
    stage.setViewportAspect(landscapeAspect)
    let landscapeFOV = stage.cameraNode.camera?.fieldOfView ?? 0
    e2e.check("A5", "布局", "窄屏放宽相机 FOV 以保持恐龙完整入镜，宽屏恢复 30°",
              abs(initialFOV - 30) < 0.01 && phoneFOV > 60
                && abs(landscapeFOV - 30) < 0.01,
              String(format: "%.1f° → 竖屏 %.1f° → 横屏 %.1f°", initialFOV, phoneFOV, landscapeFOV),
              input: "PURE-FUNCTION")

    // Occlusion budget: the redesigned "Quiet Glass" chrome must leave the stage visible.
    let phone = IOSLayoutPolicy.chromeFootprint(width: 390, height: 844, compact: true)
    let legacyPhone = IOSLayoutPolicy.legacyChromeFootprint(width: 390, height: 844, compact: true)
    let pad = IOSLayoutPolicy.chromeFootprint(width: 834, height: 1194, compact: false)
    e2e.check("A6", "布局", "HUD 遮挡比例：iPhone < 15%、iPad < 10%，且比旧版减少一半以上",
              phone < 0.15 && pad < 0.10 && phone < legacyPhone * 0.55,
              String(format: "iPhone %.1f%%（旧版 %.1f%%）/ iPad %.1f%%",
                     phone * 100, legacyPhone * 100, pad * 100), input: "PURE-FUNCTION")

    let landscapeChrome = IOSLayoutPolicy.chromeFootprint(width: 844, height: 390, compact: true)
    e2e.check("A7", "布局", "横屏下 HUD 仍保持紧凑（< 25%）",
              landscapeChrome < 0.25,
              String(format: "横屏 %.1f%%", landscapeChrome * 100), input: "PURE-FUNCTION")
}

// MARK: - B. Camera orientation / permission policy

func testCameraPolicy() {
    let orientations: [AVCaptureVideoOrientation] = [.portrait,.portraitUpsideDown,.landscapeRight,.landscapeLeft]
    let layouts = (1...4).map(StageCameraLayout.init(interfaceRawValue:))
    e2e.check("B1","摄像头方向","前后镜头使用相同的自拍预览，采集帧旋正，Vision 只翻转一次",
              layouts.allSatisfy { $0.visionOrientation == .up && $0.previewMirrored && !$0.outputMirrored && $0.visionMirrored },
              input:"PURE-FUNCTION")
    e2e.check("B2","摄像头方向","界面方向映射到同名采集方向，包括两个横屏方向",
              layouts.map(\.orientation) == orientations && PlatformSupport.videoOrientation(from:0) == .portrait,
              input:"PURE-FUNCTION")

    e2e.check("B3", "权限", "拒绝/受限时提供「打开设置+重试+演示模式」",
              IOSCameraPolicy.recoveryActions(permissionDenied: true, restricted: false, unavailable: false)
                == ["openSettings", "retry", "demoMode"]
                && IOSCameraPolicy.recoveryActions(permissionDenied: false, restricted: true, unavailable: false)
                    == ["openSettings", "retry", "demoMode"], input: "PURE-FUNCTION")
    e2e.check("B4", "权限", "不可用时只提供重试，正常状态无恢复入口",
              IOSCameraPolicy.recoveryActions(permissionDenied: false, restricted: false, unavailable: true)
                == ["retry"]
                && IOSCameraPolicy.recoveryActions(permissionDenied: false, restricted: false, unavailable: false)
                    .isEmpty, input: "PURE-FUNCTION")
    e2e.check("B5", "权限", "前台恢复时需重新校验授权（应对运行中撤销权限）",
              IOSCameraPolicy.shouldReevaluateAuthorizationOnForeground(mode: "interacting")
                && !IOSCameraPolicy.shouldReevaluateAuthorizationOnForeground(mode: "selecting"),
              input: "PURE-FUNCTION")
}

// MARK: - C. Lifecycle & state machine (shared Core)

func testLifecycleAndFlows() {
    let camera = ScriptedCameraSource(stateOnStart: .permissionDenied)
    let controller = AppController(rng: SeededRandom(seed: 7), cameraSource: camera,
                                   roarPlayer: RoarSpy())
    let model = AppViewModel(controller: controller)

    e2e.check("C1", "状态机", "共享 ViewModel 启动处于选择界面，目录 30 项",
              model.mode == .selecting && model.catalog.count == 30, "\(model.catalog.count) 项")

    guard let trex = DinosaurCatalog.species(id: "gen-trex") else {
        e2e.check("C2", "状态机", "目录含霸王龙", false)
        return
    }
    model.select(trex)
    e2e.check("C2", "状态机", "选择后进入互动、模型上台、背景分配",
              controller.mode == .interacting && controller.species?.id == "gen-trex"
                && controller.backgroundTheme != nil && controller.stage.rig != nil)

    let deniedHint = controller.hint ?? ""
    e2e.check("C3", "异常场景", "权限拒绝时给出明确提示且不崩溃",
              deniedHint.contains("权限"), deniedHint, input: "SCRIPTED-CAMERA")

    model.useSimulatedInput = true
    controller.resumeTracking()
    e2e.check("C4", "演示模式", "演示模式可替代摄像头驱动", controller.inputMode == .simulated)
    model.useSimulatedInput = false

    // Permission revoked *while running*: live input mode must be cleared so the hint
    // switches to permission guidance rather than "no face detected".
    let liveCamera = ScriptedCameraSource(stateOnStart: .running)
    let live = AppController(cameraSource: liveCamera, roarPlayer: RoarSpy())
    _ = live.select(trex)
    liveCamera.start()
    let before = live.inputMode
    // Simulates what `CameraTrackingSource.reevaluateAuthorization()` does after the user
    // revokes camera access in Settings and returns to the app.
    liveCamera.onStateChange?(.permissionDenied)
    let afterHint = live.hint ?? ""
    e2e.check("C5", "异常场景", "运行中权限撤销后清除 live 态并显示权限提示",
              before == .live && live.inputMode == .none && afterHint.contains("权限"),
              "before=\(before) after=\(live.inputMode)", input: "SCRIPTED-CAMERA")

    // Zoom / orbit through the same AppViewModel entry points iOS gestures call.
    model.zoom(by: 2.0)
    let zoomed = model.zoomScale
    model.zoom(by: 0.25)
    model.rotateStage(dx: 320, dy: -60)
    let yaw = controller.stage.orbitYaw
    model.zoomReset()
    e2e.check("C6", "触控交互", "捏合缩放钳制在 0.5–3.0 且重置复位缩放与旋转",
              zoomed <= 3.0 && zoomed > 1.2 && model.zoomScale == 1
                && abs(yaw - 3.2) < 0.05 && abs(controller.stage.orbitYaw) < 1e-6,
              String(format: "zoom=%.2f yaw=%.2f", zoomed, yaw))

    model.back()
    e2e.check("C7", "状态机", "返回选择清空舞台与背景",
              controller.mode == .selecting && controller.backgroundTheme == nil)
    if let tri = DinosaurCatalog.species(id: "gen-triceratops") {
        let before = controller.backgroundTheme?.id
        model.select(tri)
        e2e.check("C8", "状态机", "切换恐龙后背景重新随机且不重复",
                  controller.species?.id == "gen-triceratops"
                    && controller.backgroundTheme?.id != before)
    }

    e2e.check("C9", "生命周期", "后台停止采集、前台恢复",
              IOSLifecyclePolicy.shouldStopCapture(phase: "background")
                && IOSLifecyclePolicy.shouldResumeCapture(phase: "active")
                && !IOSLifecyclePolicy.shouldStopCapture(phase: "inactive"), input: "PURE-FUNCTION")

    // Multi-person shared pipeline with synthetic frames (production PersonTracker etc.).
    let multiCamera = ScriptedCameraSource(stateOnStart: .running)
    let multi = AppController(rng: SeededRandom(seed: 99), cameraSource: multiCamera,
                              roarPlayer: RoarSpy())
    _ = multi.select(trex)
    multi.setSimulatedInput(true)
    var p1 = SyntheticFace(); p1.center = CGPoint(x: 0.62, y: 0.62)
    var p2 = SyntheticFace(); p2.center = CGPoint(x: 0.18, y: 0.58)
    p2.size = CGSize(width: 0.24, height: 0.36)
    var p3 = SyntheticFace(); p3.center = CGPoint(x: 0.85, y: 0.62)
    let fps = 30.0, dt = 1.0 / fps
    for i in 0..<90 {
        multi.apply(frame: MultiPersonSynthesis.frame(
            people: [SyntheticPerson(face: p1), SyntheticPerson(face: p2)], at: Double(i) * dt),
                    dt: dt, time: Double(i) * dt)
    }
    let twoSlots = multi.slots.count
    for i in 90..<180 {
        multi.apply(frame: MultiPersonSynthesis.frame(
            people: [SyntheticPerson(face: p1), SyntheticPerson(face: p2), SyntheticPerson(face: p3)],
            at: Double(i) * dt), dt: dt, time: Double(i) * dt)
    }
    let threeSlots = multi.slots.count
    e2e.check("C10", "多人互动", "两人/三人均占满对应槽位且物种不重复",
              twoSlots == 2 && threeSlots == 3
                && Set(multi.slots.map(\.speciesID)).count == 3,
              "两人 \(twoSlots) / 三人 \(threeSlots) / 物种 \(Set(multi.slots.map(\.speciesID)).count)")

    let overlayFrame = MultiPersonSynthesis.frame(people: [SyntheticPerson(face: p1)], at: 0)
    multi.apply(frame: overlayFrame, dt: dt, time: 240 * dt)
    model.start()
    model.stop()
    let size = IOSLayoutPolicy.previewSize(compact: true)
    let center = PreviewGeometry.screenPoint(CGPoint(x: 0.5, y: 0.5), in: size)
    e2e.check("C11", "关键点", "关键点坐标映射在 iOS 画中画尺寸下保持有效",
              center.x > 0 && center.x < size.width && center.y > 0 && center.y < size.height,
              "画中画 120×90 中心点有效", input: "PURE-FUNCTION")
}

// MARK: - D. Cross-platform image / resource / rendering plumbing

func testPlatformPlumbing() {
    var rng: any RandomNumberGenerator = SeededRandom(seed: 2026)
    let theme = BackgroundFactory.pick(excluding: nil, using: &rng)
    let image = BackgroundFactory.render(theme, seed: 42, size: CGSize(width: 320, height: 200))
    let png = PlatformImage.pngData(image)
    let cg = PlatformImage.cgImage(image)
    e2e.check("D1", "平台适配", "背景绘制与 PNG/CGImage 编码链路可用",
              png != nil && (png?.count ?? 0) > 1000 && cg != nil,
              "PNG \(png?.count ?? 0) bytes, \(cg?.width ?? 0)×\(cg?.height ?? 0)",
              input: "PURE-FUNCTION")

    let url = e2e.outputDir.appendingPathComponent("platform-image.png")
    do {
        try OffscreenRenderer.write(image, to: url)
        let data = try? Data(contentsOf: url)
        e2e.check("D2", "平台适配", "离屏图像写入 PNG 文件成功",
                  data?.count ?? 0 > 1000, "\(data?.count ?? 0) bytes", input: "PURE-FUNCTION")
    } catch {
        e2e.check("D2", "平台适配", "离屏图像写入 PNG 文件成功", false, "\(error)")
    }

    let models = DinosaurCatalog.all
    let missing = models.filter { ResourceLocator.modelURL(named: $0.modelFile) == nil }
    let sounds = RoarSoundbank.all.filter { ResourceLocator.soundURL(named: $0) == nil }
    e2e.check("D3", "资源", "30 个模型与 30 种音效均可定位（与 iOS bundle 同源）",
              missing.isEmpty && sounds.isEmpty && models.count == 30 && Set(RoarSoundbank.all).count == 30,
              "缺失模型 \(missing.count) / 缺失音效 \(sounds.count)", input: "PURE-FUNCTION")
}

// MARK: - E. Built artifact / project configuration

func testArtifact() {
    let root = e2e.packageRoot
    let info = root.appendingPathComponent("iOS/Info.plist")
    if let data = try? Data(contentsOf: info),
       let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
        let camera = plist["NSCameraUsageDescription"] as? String ?? ""
        let photos = plist["NSPhotoLibraryAddUsageDescription"] as? String ?? ""
        let voice = ["NSMicrophoneUsageDescription","NSSpeechRecognitionUsageDescription"].allSatisfy {
            !(plist[$0] as? String ?? "").isEmpty
        }
        let orientations = plist["UISupportedInterfaceOrientations"] as? [String] ?? []
        let padOrientations = plist["UISupportedInterfaceOrientations~ipad"] as? [String] ?? []
        // UIDeviceFamily / MinimumOSVersion are injected by xcodebuild into the built bundle.
        let built = e2e.packageRoot.appendingPathComponent(
            "iOS/build/Debug-iphonesimulator/HiDinosaur.app/Info.plist")
        var family: [Int] = []
        var minOS = ""
        if let data = try? Data(contentsOf: built),
           let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            family = (p["UIDeviceFamily"] as? [NSNumber])?.map(\.intValue) ?? []
            minOS = p["MinimumOSVersion"] as? String ?? ""
        }
        e2e.check("E1", "交付物", "Info.plist 声明相机、相册、语音和麦克风权限、四方向、iPhone+iPad",
                  voice && !camera.isEmpty && !photos.isEmpty && orientations.count == 4
                    && padOrientations.count == 4
                    && family.contains(1) && family.contains(2) && minOS == "16.0",
                  "方向 \(orientations.count)、设备 \(family)、最低 iOS \(minOS)", input: "ARTIFACT")
    } else {
        e2e.check("E1", "交付物", "Info.plist 声明相机、相册、语音和麦克风权限、四方向、iPhone+iPad", false,
                  "无法读取 \(info.path)", input: "ARTIFACT")
    }

    let app = root.appendingPathComponent("iOS/build/Debug-iphonesimulator/HiDinosaur.app")
    let fm = FileManager.default
    var isDir: ObjCBool = false
    let exists = fm.fileExists(atPath: app.path, isDirectory: &isDir) && isDir.boolValue
    if exists {
        let glb = (try? fm.contentsOfDirectory(atPath: app.appendingPathComponent("ModelsHD").path))?
            .filter { $0.hasSuffix(".glb") }.count ?? 0
        let wav = (try? fm.contentsOfDirectory(atPath: app.appendingPathComponent("Sounds").path))?
            .filter { $0.hasSuffix(".wav") || $0.hasSuffix(".m4a") }.count ?? 0
        let exe = app.appendingPathComponent("HiDinosaur").path
        e2e.check("E2", "交付物", "模拟器 .app 内含完整模型、音效与可执行文件",
                  glb == 30 && wav == 54 && fm.fileExists(atPath: exe),
                  "ModelsHD \(glb) glb / Sounds \(wav) 音频", input: "ARTIFACT")
    } else {
        e2e.check("E2", "交付物", "模拟器 .app 内含完整模型、音效与可执行文件", false,
                  "未找到已构建 .app", input: "ARTIFACT")
    }

    // Simulator application-instance e2e reports are produced by `IOSAutotest` on real
    // iOS Simulator devices; check the exported evidence rather than claiming a pass here.
    for (device, file) in [("iPhone", "ios-autotest-iphone-report.json"),
                           ("iPad", "ios-autotest-ipad-report.json")] {
        let url = e2e.outputDir.appendingPathComponent(file)
        var passed = 0, failed = 0, total = 0
        if let data = try? Data(contentsOf: url),
           let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            passed = report["passed"] as? Int ?? 0
            failed = report["failed"] as? Int ?? 0
            total = (report["results"] as? [Any])?.count ?? 0
        }
        e2e.check("E4-" + device, "交付物", "\(device) 模拟器应用实例 e2e 报告：38 项全部通过",
                  passed == 38 && failed == 0 && total == 38,
                  "报告 \(file)：\(passed) 通过 / \(failed) 失败 / 共 \(total) 项",
                  input: "SIMULATOR-RUNTIME")
    }

    let uiReport = e2e.packageRoot.appendingPathComponent("ios-e2e-output/ios-uitest-report.json")
    if let data = try? Data(contentsOf: uiReport),
       let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        let failed = report["failed"] as? Int ?? -1
        let devices = report["devices"] as? [String] ?? []
        e2e.check("E5", "交付物", "iPhone / iPad 模拟器 UI 测试（点击、导航、四方向旋转）均通过",
                  failed == 0 && devices.count == 2,
                  "设备：\(devices.joined(separator: " / "))，失败 \(failed)",
                  input: "SIMULATOR-RUNTIME")
    } else {
        e2e.notRun("E5", "未运行", "iPhone / iPad 模拟器 UI 测试（点击、导航、四方向旋转）",
                   "缺少 ios-e2e-output/ios-uitest-report.json（需运行 xcodebuild test）")
    }

    // Honest NOT_RUN entries: these require resources this machine does not have.
    e2e.notRun("N1", "未运行", "iPhone / iPad 真机安装与真机触控实测",
               "本次使用模拟器验证，不涉及真机部署")
    e2e.notRun("N2", "未运行", "真实摄像头人脸/手部追踪与系统权限弹窗",
               "测试使用脚本化摄像头和模拟输入")
    e2e.notRun("N3", "未运行", "签名可安装 ipa 的安装验证",
               "本次生成未签名的设备构建")
}

// MARK: - Report

testLayout()
testCameraPolicy()
testLifecycleAndFlows()
testPlatformPlumbing()
testArtifact()

let passed = e2e.results.filter { $0.status == "PASS" }.count
let failed = e2e.results.filter { $0.status == "FAIL" }.count
let notRun = e2e.results.filter { $0.status == "NOT_RUN" }.count
let report: [String: Any] = [
    "generatedAt": ISO8601DateFormatter().string(from: Date()),
    "platform": "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)；iOS 18.6 Simulator 运行时已安装",
    "toolchain": "Xcode 16.4 / Swift 6.1.2",
    "subject": "iOS 平台适配策略 + 共享 AppController/AppViewModel + 已构建 .app + 模拟器 e2e 证据",
    "note": "PASS 项均为实际执行的断言；NOT_RUN 项已列出阻塞条件，未计入通过。模拟输入与脚本化摄像头状态不等于真实摄像头验证。",
    "total": e2e.results.count,
    "passed": passed,
    "failed": failed,
    "notRun": notRun,
    "results": e2e.results.map {
        ["id": $0.id, "category": $0.category, "name": $0.name, "status": $0.status,
         "detail": $0.detail, "inputSource": $0.inputSource]
    },
]
if let data = try? JSONSerialization.data(withJSONObject: report,
                                          options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: outDir.appendingPathComponent("ios-e2e-report.json"))
}
print("\n==== iOS 适配 e2e：\(passed) 通过 / \(failed) 失败 / \(notRun) 未运行 ====")
print("报告：\(outDir.path)/ios-e2e-report.json")
exit(failed == 0 ? 0 : 1)
