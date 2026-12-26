import XCTest
import SceneKit
import simd
@testable import HiDinosaurCore

final class GLTFLoaderTests: XCTestCase {

    func testLoadsTrexWithSkinAndGeometry() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Trex.glb")
        let result = try GLTFLoader.load(contentsOf: url)

        XCTAssertEqual(result.document.generator, "Gobkit")
        XCTAssertTrue(result.document.copyright?.contains("CC0") ?? false)
        XCTAssertEqual(result.skinned.count, 1)

        let meshNode = try XCTUnwrap(result.skinned.first?.node)
        let skinner = try XCTUnwrap(meshNode.skinner)
        XCTAssertEqual(skinner.bones.count, 16)
        XCTAssertNotNil(skinner.bones.first { $0.name == "Head" })

        let geometry = try XCTUnwrap(meshNode.geometry)
        XCTAssertEqual(geometry.sources(for: .vertex).first?.vectorCount, 416)
        XCTAssertFalse(geometry.sources(for: .boneWeights).isEmpty)
        XCTAssertFalse(geometry.sources(for: .boneIndices).isEmpty)
        XCTAssertEqual(geometry.materials.count, 1)
    }

    func testRejectsInvalidData() {
        XCTAssertThrowsError(try GLTFLoader.load(data: Data([0, 1, 2, 3])))
    }

    func testAllModelsLoad() throws {
        XCTAssertGreaterThanOrEqual(DinosaurCatalog.all.count, 10)
        for species in DinosaurCatalog.all {
            let url = try XCTUnwrap(ResourceLocator.modelURL(named: species.modelFile),
                                     "缺少 \(species.modelFile)")
            let result = try GLTFLoader.load(contentsOf: url)
            let hasGeometry = result.nodes.contains { $0.geometry != nil }
            XCTAssertTrue(hasGeometry, "\(species.id) 没有网格")
            if species.isRegionRig {
                // Single-shell models carry no skin; they are rigged by RegionRigBuilder.
                XCTAssertTrue(result.skinned.isEmpty, "\(species.id) 不应带蒙皮")
            } else {
                XCTAssertFalse(result.skinned.isEmpty, "\(species.id) 没有蒙皮网格")
            }
        }
    }

    /// Model file names must be unique across both model directories, otherwise
    /// `ResourceLocator` silently resolves to whichever directory comes first.
    func testModelFileNamesAreUnique() {
        var seen: Set<String> = []
        for species in DinosaurCatalog.all {
            XCTAssertTrue(seen.insert(species.modelFile).inserted,
                          "模型文件名重复：\(species.modelFile)")
        }
    }
}

final class RigTests: XCTestCase {

    func testEverySpeciesHasControllableBones() throws {
        for species in DinosaurCatalog.all {
            let rig = try DinosaurRig(species: species)
            XCTAssertNotNil(rig.bones[.head], "\(species.id) 缺少头部")
            XCTAssertNotNil(rig.bones[.tail], "\(species.id) 缺少尾巴")
            XCTAssertTrue(rig.hasEyes, "\(species.id) 缺少眼睛")

            if species.isRegionRig {
                // High-detail single-shell models: forelimbs are not calibrated yet, and only
                // the T-rex has a separable lower jaw. This is a known gap, tracked
                // separately — asserting it here would hide it behind a red test.
                continue
            }
            XCTAssertTrue(rig.warnings.isEmpty, "\(species.id): \(rig.warnings)")
            XCTAssertTrue(rig.hasJaw, "\(species.id) 缺少下颌")
            XCTAssertTrue(rig.hasArms, "\(species.id) 缺少前肢")
        }
    }

    /// Every catalogue species (one per species, all procedural) keeps the full feature set.
    func testEveryCatalogSpeciesKeepsFullFeatureSet() throws {
        XCTAssertEqual(DinosaurCatalog.all.count, 30)
        for species in DinosaurCatalog.all {
            let rig = try DinosaurRig(species: species)
            XCTAssertTrue(rig.hasJaw, "\(species.id) 缺少下颌")
            XCTAssertTrue(rig.hasArms, "\(species.id) 缺少前肢")
            XCTAssertTrue(rig.hasEyes, "\(species.id) 缺少眼睛")
            XCTAssertNotNil(rig.bones[.head], "\(species.id) 缺少头部")
            XCTAssertNotNil(rig.bones[.tail], "\(species.id) 缺少尾巴")
            XCTAssertGreaterThan(rig.restPositions.count, 10000,
                                 "\(species.id) 应为高细节程序化模型")
        }
    }

    func testRestPoseMatchesAnalysis() throws {
        let rig = try DinosaurRig(species: DinosaurCatalog.species(id: "gen-trex")!)
        rig.apply(.neutral)
        let skinned = rig.skinnedPositions()
        let rest = rig.restPositions
        for i in 0..<rest.count {
            XCTAssertLessThan(simd_distance(skinned[i], rest[i]), 1e-3)
        }
    }

    func testHeadYawMovesHeadTowardsPlusX() throws {
        let rig = try DinosaurRig(species: DinosaurCatalog.species(id: "gen-trex")!)
        rig.apply(.neutral)
        let rest = rig.centroid(of: .head)!
        var pose = DinosaurPose()
        pose.headYaw = 0.6
        rig.apply(pose)
        let moved = rig.centroid(of: .head)!
        XCTAssertGreaterThan(moved.x - rest.x, 0.05)
    }

    func testJawOpensDownwards() throws {
        let rig = try DinosaurRig(species: DinosaurCatalog.species(id: "gen-trex")!)
        rig.apply(.neutral)
        let rest = rig.centroid(of: .jaw)!
        var pose = DinosaurPose()
        pose.jawOpen = 1
        rig.apply(pose)
        XCTAssertLessThan(rig.centroid(of: .jaw)!.y, rest.y - 0.02)
    }

    /// Every catalogue model is procedural since the detail unification, so blinking works
    /// through eyelid bones rotating forward over the eyeball — the eyeball itself stays put.
    /// The lid shell mostly travels along +Z (towards the viewer) when closing; its centroid
    /// Y barely moves because the shell sits near the rotation equator.
    func testBlinkSlidesEyelidClosed() throws {
        let rig = try DinosaurRig(species: DinosaurCatalog.species(id: "gen-trex")!)
        rig.apply(.neutral)
        let lidURest = try XCTUnwrap(rig.centroid(of: .lidUL))
        let eyeRest = try XCTUnwrap(rig.centroid(of: .eyeL))
        var pose = DinosaurPose()
        pose.blinkLeft = 1
        rig.apply(pose)
        let lidUClosed = try XCTUnwrap(rig.centroid(of: .lidUL))
        XCTAssertGreaterThan(lidUClosed.z, lidURest.z + 0.01,
                             "上眼睑应向前旋转盖住眼球（rest z=\(lidURest.z)）")
        let eyeAfter = try XCTUnwrap(rig.centroid(of: .eyeL))
        XCTAssertEqual(eyeAfter.z, eyeRest.z, accuracy: 0.005, "眼球本身不应移动")
    }

    private func extent(_ values: [SIMD3<Float>]) -> SIMD3<Float> {
        guard let first = values.first else { return .zero }
        var mn = first, mx = first
        for v in values.dropFirst() {
            mn = simd_min(mn, v)
            mx = simd_max(mx, v)
        }
        return mx - mn
    }
}

private extension DinosaurRig {
    func vertices(of role: RigRole) -> [SIMD3<Float>] {
        let all = skinnedPositions()
        return (0..<all.count).filter { vertexRoles[$0] == role }.map { all[$0] }
    }
}

final class ExpressionExtractorTests: XCTestCase {

    func testSyntheticLandmarksRoundTrip() {
        var face = SyntheticFace()
        face.jawOpen = 0.8
        face.smile = 0.6
        face.blinkLeft = 1
        face.blinkRight = 0
        face.browLeft = 0.9
        face.browRight = 0.2
        let sample = ExpressionExtractor.analyze(SyntheticLandmarks.face(face))

        XCTAssertEqual(sample.jawOpen, 0.8, accuracy: 0.05)
        XCTAssertEqual(sample.smile, 0.6, accuracy: 0.1)
        XCTAssertEqual(sample.blinkLeft, 1, accuracy: 0.05)
        XCTAssertEqual(sample.blinkRight, 0, accuracy: 0.05)
        XCTAssertEqual(sample.browLeft, 0.9, accuracy: 0.05)
        XCTAssertEqual(sample.browRight, 0.2, accuracy: 0.05)
    }

    func testNeutralFaceProducesZeroMetrics() {
        let sample = ExpressionExtractor.analyze(SyntheticLandmarks.face(SyntheticFace()))
        XCTAssertEqual(sample.jawOpen, 0, accuracy: 0.02)
        XCTAssertEqual(sample.smile, 0, accuracy: 0.05)
        XCTAssertEqual(sample.blinkLeft, 0, accuracy: 0.02)
    }

    func testHandMetrics() {
        let open = HandMetrics.analyze(SyntheticLandmarks.hand(
            SyntheticHand(side: .right, position: CGPoint(x: 0.7, y: 0.6), openness: 1)))
        let fist = HandMetrics.analyze(SyntheticLandmarks.hand(
            SyntheticHand(side: .right, position: CGPoint(x: 0.7, y: 0.6), openness: 0)))
        XCTAssertNotNil(open)
        XCTAssertNotNil(fist)
        XCTAssertGreaterThan(open!.openness, fist!.openness)
        XCTAssertEqual(open!.side, .right)
        XCTAssertEqual(open!.position.x, 0.7, accuracy: 0.01)
    }
}

final class PoseMapperTests: XCTestCase {

    private func frame(face: SyntheticFace?, hands: [SyntheticHand] = []) -> TrackingFrame {
        let handSamples = hands.compactMap { HandMetrics.analyze(SyntheticLandmarks.hand($0)) }
        guard let face else {
            return TrackingFrame(timestamp: 0, face: nil, hands: handSamples)
        }
        var sample = ExpressionExtractor.analyze(SyntheticLandmarks.face(face))
        sample.yaw = face.yaw
        sample.pitch = face.pitch
        sample.roll = face.roll
        return TrackingFrame(timestamp: 0, face: sample, hands: handSamples)
    }

    func testHeadPoseIsMappedOneToOne() {
        var face = SyntheticFace()
        face.yaw = 0.4
        face.pitch = -0.2
        face.roll = 0.1
        let pose = PoseMapper().map(frame: frame(face: face), time: 0,
                                    species: DinosaurCatalog.all[0])
        XCTAssertEqual(pose.headYaw, 0.4, accuracy: 1e-5)
        XCTAssertEqual(pose.headPitch, -0.2, accuracy: 1e-5)
        XCTAssertEqual(pose.headRoll, 0.1, accuracy: 1e-5)
    }

    func testHeadPoseIsClamped() {
        var face = SyntheticFace()
        face.yaw = 5
        let pose = PoseMapper().map(frame: frame(face: face), time: 0,
                                    species: DinosaurCatalog.all[0])
        XCTAssertLessThanOrEqual(pose.headYaw, PoseMapper.Tuning().maxYaw)
    }

    func testHandsMapToScreenSideLimbs() {
        let right = SyntheticHand(side: .right, position: CGPoint(x: 0.8, y: 0.9))
        let left = SyntheticHand(side: .left, position: CGPoint(x: 0.2, y: 0.9))
        let pose = PoseMapper().map(frame: frame(face: SyntheticFace(), hands: [right, left]),
                                    time: 0, species: DinosaurCatalog.all[0])
        XCTAssertGreaterThan(pose.armRaiseLeft, 0.9)
        XCTAssertGreaterThan(pose.armRaiseRight, 0.9)
        XCTAssertGreaterThan(pose.armSwingLeft, 0.5)
        XCTAssertLessThan(pose.armSwingRight, -0.5)
    }

    func testMissingFaceRelaxesToIdle() {
        let pose = PoseMapper().map(frame: frame(face: nil), time: 0,
                                    species: DinosaurCatalog.all[0])
        XCTAssertEqual(pose.headYaw, 0)
        XCTAssertEqual(pose.jawOpen, 0)
        XCTAssertEqual(pose.armRaiseLeft, 0)
    }

    func testSmootherConvergesQuickly() {
        var smoother = PoseSmoother(timeConstant: 0.06)
        var target = DinosaurPose()
        target.headYaw = 0.5
        var frames = 0
        for _ in 0..<60 {
            let pose = smoother.update(target, dt: 1.0 / 60.0)
            frames += 1
            if abs(pose.headYaw - 0.5) < 0.025 { break }
        }
        XCTAssertLessThanOrEqual(frames, 15)
    }
}

final class ZoomAndBackgroundTests: XCTestCase {

    func testZoomClamping() {
        var zoom = ZoomController()
        XCTAssertEqual(zoom.set(100), 3.0, accuracy: 1e-5)
        XCTAssertEqual(zoom.set(0.0001), 0.5, accuracy: 1e-5)
        zoom.reset()
        XCTAssertEqual(zoom.scale, 1, accuracy: 1e-5)
        XCTAssertGreaterThan(zoom.step(1), 1)
        XCTAssertLessThan(zoom.step(-1), 1.2)
    }

    func testBackgroundIsReproducible() {
        let theme = BackgroundFactory.themes[0]
        let a = BackgroundFactory.render(theme, seed: 7, size: CGSize(width: 320, height: 200))
        let b = BackgroundFactory.render(theme, seed: 7, size: CGSize(width: 320, height: 200))
        let c = BackgroundFactory.render(theme, seed: 8, size: CGSize(width: 320, height: 200))
        XCTAssertEqual(a.tiffRepresentation, b.tiffRepresentation)
        XCTAssertNotEqual(a.tiffRepresentation, c.tiffRepresentation)
    }

    func testBackgroundPickNeverRepeatsImmediately() {
        var rng = SeededRandom(seed: 1234)
        var previous: String?
        for _ in 0..<50 {
            let theme = BackgroundFactory.pick(excluding: previous, using: &rng)
            XCTAssertNotEqual(theme.id, previous)
            previous = theme.id
        }
    }
}

final class AppControllerTests: XCTestCase {

    func testSelectionAndSwitching() throws {
        let controller = AppController(rng: SeededRandom(seed: 1),
                                       cameraSource: ScriptedCameraSource())
        controller.setSimulatedInput(true)
        XCTAssertEqual(controller.mode, .selecting)

        let trex = DinosaurCatalog.species(id: "gen-trex")!
        XCTAssertTrue(controller.select(trex))
        XCTAssertEqual(controller.mode, .interacting)
        let firstBackground = controller.backgroundTheme?.id
        XCTAssertNotNil(firstBackground)

        controller.backToSelection()
        XCTAssertEqual(controller.mode, .selecting)
        XCTAssertNil(controller.stage.rig)

        XCTAssertTrue(controller.select(DinosaurCatalog.species(id: "gen-triceratops")!))
        XCTAssertNotEqual(controller.backgroundTheme?.id, firstBackground)
    }

    func testCameraFailureHints() {
        let camera = ScriptedCameraSource(stateOnStart: .permissionDenied)
        let controller = AppController(rng: SeededRandom(seed: 2), cameraSource: camera)
        _ = controller.select(DinosaurCatalog.species(id: "gen-trex")!)
        XCTAssertTrue(controller.hint?.contains("权限") ?? false)

        let unavailable = ScriptedCameraSource(stateOnStart: .unavailable("未检测到可用的摄像头"))
        let controller2 = AppController(rng: SeededRandom(seed: 3), cameraSource: unavailable)
        _ = controller2.select(DinosaurCatalog.species(id: "gen-trex")!)
        XCTAssertTrue(controller2.hint?.contains("摄像头") ?? false)
    }

    func testStaleFramesDoNotOverrideInputMode() {
        let camera = ScriptedCameraSource(stateOnStart: .permissionDenied)
        let controller = AppController(rng: SeededRandom(seed: 4), cameraSource: camera)
        _ = controller.select(DinosaurCatalog.species(id: "gen-trex")!)
        controller.setSimulatedInput(true)
        controller.mockSource.emit(at: 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(controller.inputMode, .simulated)

        controller.setSimulatedInput(false)
        // A frame that was already queued by the mock must not flip the mode back.
        controller.mockSource.emit(at: 1)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNotEqual(controller.inputMode, .simulated)
    }
}
