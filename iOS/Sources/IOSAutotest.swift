import Foundation
import SwiftUI
import UIKit
import AVFoundation
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif
#if canImport(HiDinosaurIOSAdaptation)
import HiDinosaurIOSAdaptation
#endif

/// Application-instance e2e harness for iOS. Drives the real AppController / AppViewModel
/// and the production rig + rendering pipeline; the camera is a `ScriptedCameraSource` so
/// no system permission prompt is raised. Run with `--autotest` as a launch argument.
///
/// It never claims to have verified real camera tracking or real touch hardware: gesture
/// handlers are called through the same `AppViewModel` entry points the UI uses.
enum IOSAutotest {

    struct Item: Codable {
        let id: String
        let name: String
        let passed: Bool
        let detail: String
        let inputSource: String
    }

    @MainActor
    static func runIfRequested(model: AppViewModel) async {
        #if targetEnvironment(simulator)
        // Feed a fixed player-right fist in unmirrored, upright capture space
        // across a 180° landscape rotation. No real capture session is created.
        if CommandLine.arguments.contains("--autotest-hold"),
           CommandLine.arguments.contains("--test-right-fist"),
           let camera = model.controller.cameraSource as? ScriptedCameraSource {
            camera.stateOnStart = .running
            let tracker = VisionTracker(mirrors:model.cameraLayout.visionMirrored)
            while !Task.isCancelled {
                if camera.isRunning {
                    let point = tracker.viewPoint(CGPoint(x:0.24,y:0.74))
                    var frame = MultiPersonSynthesis.frame(people:[SyntheticPerson()],at:ProcessInfo.processInfo.systemUptime)
                    frame.hands = [HandSample(side:.right,position:point,openness:0.10,roll:0,confidence:1)]
                    camera.emit(frame)
                }
                try? await Task.sleep(nanoseconds:40_000_000)
            }
            return
        }
        #endif
        guard CommandLine.arguments.contains("--autotest") else { return }
        let outputDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ios-autotest-output", isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        var items: [Item] = []
        func check(_ id: String, _ name: String, _ passed: Bool,
                   _ detail: String = "", input: String = "SIMULATED") {
            items.append(Item(id: id, name: name, passed: passed, detail: detail, inputSource: input))
            print("[\(passed ? "PASS" : "FAIL")] \(id) \(name)\(detail.isEmpty ? "" : " — \(detail)")")
        }

        try? await Task.sleep(nanoseconds: 1_000_000_000)

        // --- Catalogue / selection screen
        check("V1", "启动后处于选择界面", model.mode == .selecting)
        check("V2", "目录 30 项且无重复", model.catalog.count == 30
              && Set(model.catalog.map(\.id)).count == 30, "\(model.catalog.count) 项")
        var previewProblems: [String] = []
        for species in model.catalog {
            let frames = await Portraits.frames(for: species)
            if frames.count != 18 || Portraits.read(species.id + ".png")?.width != 960 { previewProblems.append("\(species.id): \(frames.count) 帧") }
        }
        check("V3", "30 张卡片均有 18 帧 3D 转台预览", previewProblems.isEmpty,
              previewProblems.joined(separator: "; "))

        // --- Selection → interaction
        guard let trex = model.catalog.first(where: { $0.id == "gen-trex" }) else {
            return await finish(items: items, outputDir: outputDir)
        }
        model.select(trex)
        try? await Task.sleep(nanoseconds: 500_000_000)
        check("V4", "选择后进入互动并分配背景",
              model.mode == .interacting && model.species?.id == "gen-trex" && model.backgroundName != nil,
              model.backgroundName ?? "nil")
        check("V5", "舞台环境层已建立（云/粒子/星）",
              model.controller.stage.scene.rootNode.childNode(withName: "Ambient", recursively: false) != nil)

        // --- Simulated input drives the shared pipeline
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
        check("V6", "模拟输入驱动头部/下颌", abs(pose.headYaw) > 0.2 && pose.jawOpen > 0.3,
              String(format: "yaw=%.2f jaw=%.2f", pose.headYaw, pose.jawOpen))
        check("V7", "模拟输入驱动前肢", pose.armRaiseLeft > 0.5,
              String(format: "arm=%.2f", pose.armRaiseLeft))

        // --- Zoom + orbit via the same model entry points the touch gestures call
        model.zoom(by: 1.3)
        let zoomed = model.zoomScale
        model.zoom(by: 0.8)
        check("V8", "捏合缩放生效且被钳制", zoomed > 1.2 && model.zoomScale < zoomed,
              String(format: "%.2f → %.2f", zoomed, model.zoomScale))
        model.rotateStage(dx: 320, dy: -60)
        let yaw = model.controller.stage.orbitYaw
        let elevation = model.controller.stage.orbitElevation
        model.zoomReset()
        check("V9", "拖拽旋转 360° 与重置", abs(yaw - 3.2) < 0.05
              && elevation <= StageScene.maxOrbitElevation + 1e-6
              && abs(model.controller.stage.orbitYaw) < 1e-6,
              String(format: "yaw=%.2f elev=%.2f", yaw, elevation))

        // --- Multi-person shared logic
        var first = SyntheticFace(); first.yaw = 0.3
        var second = SyntheticFace()
        second.center = CGPoint(x: 0.18, y: 0.58)
        second.size = CGSize(width: 0.24, height: 0.36)
        mock.people = [SyntheticPerson(face: first), SyntheticPerson(face: second)]
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        check("V10", "第二位参与者加入后舞台出现第二只恐龙",
              model.controller.slots.count == 2,
              "slots=\(model.controller.slots.map { "\($0.index)#\($0.speciesID)" }.joined(separator: ","))")
        mock.people = [SyntheticPerson(face: first)]
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        check("V11", "参与者离开后槽位释放", model.controller.slots.count == 1)
        mock.people = []

        // --- Photo path (Documents + add-only photo library attempt)
        model.saveStagePhoto()
        let saved = model.lastSavedPhotoPath ?? ""
        check("V12", "拍照保存到应用文稿目录",
              !saved.isEmpty && FileManager.default.fileExists(atPath: saved),
              saved)

        // --- Permission denied / revoked (scripted camera)
        model.useSimulatedInput = false
        try? await Task.sleep(nanoseconds: 400_000_000)
        let hint = model.hint ?? ""
        let denied = model.cameraState == .permissionDenied
        let actions = IOSCameraPolicy.recoveryActions(permissionDenied: denied,
                                                      restricted: false, unavailable: false)
        check("V13", "摄像头权限被拒时给出提示与恢复入口",
              hint.contains("权限") && actions.contains("openSettings") && actions.contains("demoMode"),
              hint, input: "SCRIPTED-CAMERA")
        model.useSimulatedInput = true
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("V14", "权限被拒后可无摄像头进入演示模式", model.inputMode == .simulated,
              input: "SCRIPTED-CAMERA")

        // --- Lifecycle / orientation / layout
        model.handleScenePhase(.background)
        let stopped = !model.controller.cameraSource.isRunning
        model.handleScenePhase(.active)
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("V15", "进入后台停止采集、回到前台恢复输入",
              stopped && model.controller.mode == .interacting)

        let orientations: [(UIInterfaceOrientation,AVCaptureVideoOrientation)] = [
            (.portrait,.portrait),(.portraitUpsideDown,.portraitUpsideDown),
            (.landscapeLeft,.landscapeLeft),(.landscapeRight,.landscapeRight)]
        let correct = orientations.allSatisfy { ui,video in
            let layout = StageCameraLayout(interfaceRawValue:ui.rawValue)
            return layout.orientation == video && layout.visionOrientation == .up && layout.previewMirrored
                && !layout.outputMirrored && layout.visionMirrored
        }
        check("V16","UIKit 四方向对应同名视频方向，前后摄取景和动作同向",correct)
        model.controller.stage.setViewportAspect(IOSLayoutPolicy.stageAspect(width: 390, height: 844))
        let portraitFOV = model.controller.stage.cameraNode.camera?.fieldOfView ?? 30
        check("V17", "竖屏宽高比触发背景重绘并放宽相机 FOV 避免恐龙被裁切",
              model.controller.stage.backgroundImage != nil && portraitFOV > 60,
              String(format: "FOV=%.1f°", portraitFOV))

        let phoneCompact = IOSLayoutPolicy.isCompact(width: 390, horizontalSizeClass: 1)
        let padRegular = !IOSLayoutPolicy.isCompact(width: 1024, horizontalSizeClass: 2)
        let phoneCols = IslandLayout.columns(width: 390)
        let padCols = IslandLayout.columns(width: 1024)
        check("V18", "iPhone 紧凑 / iPad 常规布局与列数不同",
              phoneCompact && padRegular && phoneCols == 3 && padCols >= 4,
              "iPhone \(phoneCols) 列 / iPad \(padCols) 列")

        // --- Back / switch
        let bgBefore = model.backgroundName
        model.back()
        try? await Task.sleep(nanoseconds: 300_000_000)
        check("V19", "返回选择界面", model.mode == .selecting)
        if let tri = model.catalog.first(where: { $0.id == "gen-triceratops" }) {
            model.select(tri)
            try? await Task.sleep(nanoseconds: 400_000_000)
            check("V20", "切换恐龙并更换背景",
                  model.species?.id == "gen-triceratops" && model.backgroundName != bgBefore)
        }

        await StageChecks.run(model:model, capture:{ _ in }) { id, title, passed, detail in
            check(id,title,passed,detail,input:"SCRIPTED-CAMERA")
        }
        await finish(items: items, outputDir: outputDir)
    }

    @MainActor
    private static func finish(items: [Item], outputDir: URL) async {
        let failed = items.filter { !$0.passed }
        let report: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "platform": "iOS (in-app autotest)",
            "device": UIDevice.current.model,
            "systemVersion": UIDevice.current.systemVersion,
            "note": "应用实例级 e2e：真实 AppController/AppViewModel/渲染管线；输入为模拟数据，摄像头为脚本化状态；未验证真实摄像头追踪或真机触摸手势。",
            "total": items.count,
            "passed": items.count - failed.count,
            "failed": failed.count,
            "results": items.map {
                ["id": $0.id, "name": $0.name, "passed": $0.passed,
                 "detail": $0.detail, "inputSource": $0.inputSource]
            },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report,
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: outputDir.appendingPathComponent("ios-autotest-report.json"))
        }
        print("\n==== iOS 应用自动化测试 \(items.count - failed.count)/\(items.count) 通过 ====")
        print("报告：\(outputDir.path)/ios-autotest-report.json")
    }
}
