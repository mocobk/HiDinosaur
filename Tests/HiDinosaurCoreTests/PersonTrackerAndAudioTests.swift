import XCTest
import CoreGraphics
@testable import HiDinosaurCore

/// Stable identity tracking for multiple people.
final class PersonTrackerTests: XCTestCase {

    private func faceSample(center: CGPoint, size: CGSize = CGSize(width: 0.28, height: 0.42)) -> FaceSample {
        var f = FaceSample()
        f.isPresent = true
        f.boundingBox = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                               width: size.width, height: size.height)
        f.confidence = 0.99
        f.landmarks = (0..<40).map { CGPoint(x: center.x + CGFloat($0) * 0.001, y: center.y) }
        return f
    }

    private func frame(faces: [FaceSample], hands: [HandSample] = [], at t: TimeInterval) -> TrackingFrame {
        TrackingFrame(timestamp: t, faces: faces, bodies: [], hands: hands, latencyMs: nil)
    }

    func testAssignsStableIDsAcrossFrames() {
        let tracker = PersonTracker()
        let a = faceSample(center: CGPoint(x: 0.3, y: 0.6))
        let b = faceSample(center: CGPoint(x: 0.7, y: 0.6))

        let first = tracker.update(frame: frame(faces: [a, b], at: 0), timestamp: 0)
        XCTAssertEqual(first.count, 2)
        let idsA = Set(first.map(\.id))

        // Same faces one frame later, slightly moved: ids must not change.
        var movedA = a; movedA.boundingBox = movedA.boundingBox.offsetBy(dx: 0.02, dy: 0)
        var movedB = b; movedB.boundingBox = movedB.boundingBox.offsetBy(dx: -0.02, dy: 0)
        let second = tracker.update(frame: frame(faces: [movedA, movedB], at: 1.0 / 30), timestamp: 1.0 / 30)
        XCTAssertEqual(Set(second.map(\.id)), idsA)
    }

    func testBriefAbsenceKeepsIdentity() {
        let tracker = PersonTracker()
        let a = faceSample(center: CGPoint(x: 0.3, y: 0.6))
        let b = faceSample(center: CGPoint(x: 0.7, y: 0.6))
        _ = tracker.update(frame: frame(faces: [a, b], at: 0), timestamp: 0)
        let idBefore = tracker.all.map(\.id)

        // Person B vanishes for 0.5 s (well under the 1.2 s timeout).
        var t = 1.0 / 30
        for _ in 0..<15 {
            _ = tracker.update(frame: frame(faces: [a], at: t), timestamp: t)
            t += 1.0 / 30
        }
        XCTAssertEqual(tracker.all.count, 2, "短暂遮挡不应移除人物")
        _ = tracker.update(frame: frame(faces: [a, b], at: t), timestamp: t)
        XCTAssertEqual(tracker.all.map(\.id), idBefore, "重新出现后身份不变")
    }

    func testLongAbsenceRemovesPerson() {
        let tracker = PersonTracker()
        let a = faceSample(center: CGPoint(x: 0.3, y: 0.6))
        let b = faceSample(center: CGPoint(x: 0.7, y: 0.6))
        _ = tracker.update(frame: frame(faces: [a, b], at: 0), timestamp: 0)

        var t = 1.0 / 30
        for _ in 0..<48 {          // 1.6 s > 1.2 s timeout
            _ = tracker.update(frame: frame(faces: [a], at: t), timestamp: t)
            t += 1.0 / 30
        }
        XCTAssertEqual(tracker.all.count, 1, "超时后人物被移除")
    }

    func testHandGoesToNearestPerson() {
        let tracker = PersonTracker()
        let a = faceSample(center: CGPoint(x: 0.3, y: 0.6))
        let b = faceSample(center: CGPoint(x: 0.75, y: 0.6))
        _ = tracker.update(frame: frame(faces: [a, b], at: 0), timestamp: 0)

        let hand = HandSample(side: .right, position: CGPoint(x: 0.72, y: 0.85),
                              openness: 1, roll: 0, confidence: 0.9)
        let people = tracker.update(frame: frame(faces: [a, b], hands: [hand], at: 1.0 / 30), timestamp: 1.0 / 30)
        let owner = people.first { !$0.hands.isEmpty }
        XCTAssertNotNil(owner)
        // The hand must belong to the person it is closest to (B at x≈0.75).
        XCTAssertEqual(owner?.face.boundingBox.center.x ?? 0, 0.75, accuracy: 0.15)
        // The other person has no hands.
        XCTAssertEqual(people.filter { $0.id != owner?.id }.allSatisfy { $0.hands.isEmpty }, true)
    }

    func testMissingFaceRelaxesExpression() {
        let tracker = PersonTracker()
        var a = faceSample(center: CGPoint(x: 0.5, y: 0.6))
        a.jawOpen = 0.9
        _ = tracker.update(frame: frame(faces: [a], at: 0), timestamp: 0)
        let held = tracker.update(frame: frame(faces: [], at: 1.0 / 30), timestamp: 1.0 / 30)
        XCTAssertEqual(held.first?.face.jawOpen, 0, "消失的人物表情应回到待机而不是定格")
    }
}

/// Roar trigger + concurrency scheduler.
final class RoarTriggerTests: XCTestCase {

    func testFiresOncePerClosedOpenCrossing() {
        let trigger = RoarTrigger()
        var t: TimeInterval = 0
        func step(_ jaw: Float) {
            t += 1.0 / 30
        }
        XCTAssertFalse(trigger.update(jawOpen: 0.1, now: t), "闭嘴不触发")
        step(0.1)
        XCTAssertTrue(trigger.update(jawOpen: 0.9, now: t), "由闭转张触发")
        var refired = false
        for _ in 0..<90 {
            t += 1.0 / 30
            refired = refired || trigger.update(jawOpen: 0.9, now: t)
        }
        XCTAssertFalse(refired, "持续张嘴不重复触发")
    }

    func testCooldownBlocksFlapping() {
        let trigger = RoarTrigger()
        trigger.cooldown = 0.45
        var t: TimeInterval = 0
        var fires = 0
        for i in 0..<120 {           // 4 s, jaw toggling every 10 frames
            t += 1.0 / 30
            let jaw: Float = (i % 20) < 10 ? 0.9 : 0.05
            if trigger.update(jawOpen: jaw, now: t) { fires += 1 }
        }
        XCTAssertLessThanOrEqual(fires, 9, "冷却应抑制快速开合")
        XCTAssertGreaterThanOrEqual(fires, 5, "正常开合仍应触发若干次")
    }

    func testSchedulerConcurrencyAndAttenuation() {
        let scheduler = RoarScheduler()
        XCTAssertEqual(scheduler.request(now: 0, activeCount: 0)?.delay, 0)
        XCTAssertEqual(scheduler.request(now: 0, activeCount: 0)?.volume, 1.0)
        XCTAssertEqual(scheduler.request(now: 0, activeCount: 1)?.delay, 0)
        XCTAssertLessThan(scheduler.request(now: 0, activeCount: 1)!.volume, 1.0)
        XCTAssertGreaterThan(scheduler.request(now: 0, activeCount: 2)!.delay, 0.1)
        XCTAssertNil(scheduler.request(now: 0, activeCount: 2, delaysSoFar: 3), "多次延迟仍满载则丢弃")
    }

    func testSoundbankCoversEverySpecies() {
        for species in DinosaurCatalog.all {
            XCTAssertTrue(RoarSoundbank.all.contains(RoarSoundbank.fileName(for: species)),
                          "\(species.id) 没有对应音效")
        }
        XCTAssertEqual(RoarSoundbank.fileName(for: DinosaurCatalog.species(id: "gen-trex")!), "roar-trex")
        // Species variants of the same dinosaur share one roar.
        let trexVariants = ["gen-trex", "hd-trex", "trex"].compactMap { DinosaurCatalog.species(id: $0) }
        XCTAssertEqual(Set(trexVariants.map { RoarSoundbank.fileName(for: $0) }).count, 1)
    }

    /// 俯仰死区映射：微动不出力、明显动作线性放大、满幅钳制。
    func testNodPitchDeadZone() {
        let f: (Float, Float) -> Float = { VisionTracker.nodPitch($0, neutral: $1) }
        XCTAssertEqual(f(0.20, 0.20), 0, accuracy: 1e-6, "正视应为零")
        XCTAssertEqual(f(0.208, 0.20), 0, accuracy: 1e-6, "死区内的微动应为零")
        XCTAssertEqual(f(0.19, 0.20), 0, accuracy: 1e-6, "死区内的反向微动应为零")
        XCTAssertEqual(f(0.26, 0.20), 0.26, accuracy: 0.01, "明显抬头线性放大")
        XCTAssertEqual(f(0.14, 0.20), -0.26, accuracy: 0.01, "明显低头反向")
        XCTAssertEqual(f(0.34, 0.20), 0.7, accuracy: 1e-5, "满幅钳制")
        XCTAssertEqual(f(0.02, 0.20), -0.7, accuracy: 1e-5, "反向满幅钳制")
        // 呼吸幅度（±0.01）应完全被死区吸收
        XCTAssertEqual(f(0.21, 0.20), 0, accuracy: 1e-6)
        XCTAssertEqual(f(0.19, 0.20), 0, accuracy: 1e-6)
    }

    /// 选择页背景音乐：文件必须存在且能被解析（曾有 m4a 被 ResourceLocator 的扩展名
    /// 白名单漏掉、音乐永远无声的回归），且引擎可以循环启动。
    func testMenuMusicLoadsAndPlays() {
        XCTAssertNotNil(ResourceLocator.soundURL(named: "bgm-menu"),
                        "找不到 bgm-menu（检查扩展名白名单）")
        let engine = RoarAudioEngine()
        engine.setMenuMusicActive(true)
        let bgmPlayerActive = engine.isMenuMusicPlayingForTesting
        engine.setMenuMusicActive(false)
        XCTAssertTrue(bgmPlayerActive, "背景音乐未能启动播放")
        engine.stopAllForTesting()
    }

    /// The real engine must actually load a bundled WAV and start playing it. This guards
    /// against silent regressions like "the controller never got a player" or "the resource
    /// path no longer resolves" — both of which leave the trigger logic green and the app mute.
    func testRealEnginePlaysBundledWav() {
        let url = ResourceLocator.soundURL(named: "roar-trex")
        XCTAssertNotNil(url, "找不到 roar-trex.wav：\(ResourceLocator.soundDirectories())")
        let engine = RoarAudioEngine()
        XCTAssertTrue(engine.play(fileName: "roar-trex", volume: 0.5), "AVAudioPlayer 启动播放失败")
        XCTAssertEqual(engine.activeCount, 1)
        // Overlapping re-trigger must not cut the first playback: a second player is used.
        XCTAssertTrue(engine.play(fileName: "roar-trex", volume: 0.5))
        XCTAssertEqual(engine.activeCount, 2)
        engine.stopAllForTesting()
    }
}

/// Aspect-fill mapping between tracked view space and the preview rectangle.
final class PreviewGeometryTests: XCTestCase {

    func testCornersAndCentre() {
        let view = CGSize(width: 200, height: 150)
        // scale = 150/720; dx = (200 − 1280·scale)/2
        let bl = PreviewGeometry.screenPoint(CGPoint(x: 0, y: 0), in: view)
        XCTAssertEqual(bl.x, -33.333, accuracy: 0.01)
        XCTAssertEqual(bl.y, 150, accuracy: 0.01)
        let tr = PreviewGeometry.screenPoint(CGPoint(x: 1, y: 1), in: view)
        XCTAssertEqual(tr.x, 233.333, accuracy: 0.01)
        XCTAssertEqual(tr.y, 0, accuracy: 0.01)
        let c = PreviewGeometry.screenPoint(CGPoint(x: 0.5, y: 0.5), in: view)
        XCTAssertEqual(c.x, 100, accuracy: 0.01)
        XCTAssertEqual(c.y, 75, accuracy: 0.01)
    }

    func testRectStaysUpright() {
        let view = CGSize(width: 200, height: 150)
        let rect = PreviewGeometry.screenRect(CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.2), in: view)
        XCTAssertGreaterThan(rect.width, 0)
        XCTAssertGreaterThan(rect.height, 0)
        XCTAssertLessThan(rect.minY, rect.maxY)
    }
}

/// Slot-based multi-person assignment through the full controller.
final class MultiPersonControllerTests: XCTestCase {

    private func multiFrame(_ faces: [FaceSample], at t: TimeInterval) -> TrackingFrame {
        TrackingFrame(timestamp: t, faces: faces, bodies: [], hands: [], latencyMs: nil)
    }

    private func faceSample(center: CGPoint) -> FaceSample {
        var f = FaceSample()
        f.isPresent = true
        f.boundingBox = CGRect(x: center.x - 0.14, y: center.y - 0.21, width: 0.28, height: 0.42)
        return f
    }

    func testThreePeopleFillStageAndFourthIsRejected() throws {
        let spy = RoarCountingPlayer()
        let controller = AppController(rng: SeededRandom(seed: 7),
                                       cameraSource: FakeCameraControlling(), roarPlayer: spy)
        controller.setSimulatedInput(true)
        let trex = try XCTUnwrap(DinosaurCatalog.species(id: "gen-trex"))
        XCTAssertTrue(controller.select(trex))

        let dt = 1.0 / 30.0
        var t: TimeInterval = 0
        func run(_ faces: [FaceSample], frames: Int) {
            for _ in 0..<frames {
                controller.apply(frame: multiFrame(faces, at: t), dt: dt, time: t)
                t += dt
            }
        }
        run([faceSample(center: CGPoint(x: 0.3, y: 0.6))], frames: 15)
        run([faceSample(center: CGPoint(x: 0.3, y: 0.6)),
             faceSample(center: CGPoint(x: 0.12, y: 0.55))], frames: 15)
        run([faceSample(center: CGPoint(x: 0.3, y: 0.6)),
             faceSample(center: CGPoint(x: 0.12, y: 0.55)),
             faceSample(center: CGPoint(x: 0.85, y: 0.6))], frames: 15)
        XCTAssertEqual(controller.slots.count, 3)
        XCTAssertEqual(Set(controller.slots.map(\.index)), Set([0, 1, 2]))
        XCTAssertEqual(controller.slots.first { $0.index == 0 }?.speciesID, "gen-trex")

        run([faceSample(center: CGPoint(x: 0.3, y: 0.6)),
             faceSample(center: CGPoint(x: 0.12, y: 0.55)),
             faceSample(center: CGPoint(x: 0.85, y: 0.6)),
             faceSample(center: CGPoint(x: 0.5, y: 0.5))], frames: 15)
        XCTAssertEqual(controller.slots.count, 3, "第四人不新增恐龙")
        XCTAssertEqual(controller.trackedPersonCount, 4)
    }
}

/// Test doubles shared by the controller tests above.
final class FakeCameraControlling: CameraControlling {
    var onFrame: ((TrackingFrame) -> Void)?
    var onStateChange: ((CameraTrackingSource.State) -> Void)?
    var isRunning = false
    func start() { isRunning = true; onStateChange?(.running) }
    func stop() { isRunning = false }
    func selectDevice(id: String) {}
}

final class RoarCountingPlayer: RoarSoundPlaying {
    private(set) var count = 0
    @discardableResult
    func play(fileName: String, volume: Float) -> Bool {
        count += 1
        return true
    }
    var activeCount: Int { 0 }
}
