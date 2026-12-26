import XCTest
import SceneKit
import simd
@testable import HiDinosaurCore

/// The generated models are the only ones whose eyes and mouth animate as real geometry.
/// These tests pin that behaviour down: a blink must move the eyelids and leave the eyeballs
/// alone, and opening the mouth must rotate the jaw without touching the skull.
final class GeneratedRigTests: XCTestCase {

    private func rig(_ id: String = "gen-trex") throws -> DinosaurRig {
        let species = try XCTUnwrap(DinosaurCatalog.species(id: id))
        return try DinosaurRig(species: species)
    }

    func testGeneratedModelLoadsWithEyelidBones() throws {
        let r = try rig()
        XCTAssertTrue(r.hasJaw)
        XCTAssertTrue(r.hasEyes)
        XCTAssertTrue(r.hasArms)
        for role in [RigRole.lidUL, .lidLL, .lidUR, .lidLR] {
            XCTAssertNotNil(r.bones[role], "缺少眼睑骨骼 \(role.rawValue)")
        }
        XCTAssertTrue(r.restPositions.count > 10000,
                      "程序化模型应有充足顶点（实际 \(r.restPositions.count)）")
    }

    /// A blink must rotate the lids and must NOT scale the eyeballs — scaling the eyeball is
    /// what makes the downloaded models look like their eyes are being flattened.
    func testBlinkRotatesLidsAndLeavesEyeballsUntouched() throws {
        let r = try rig()
        r.apply(.neutral)
        let lidRest = r.bones[.lidUL]!.simdTransform
        let eyeRest = r.bones[.eyeL]!.simdTransform

        var pose = DinosaurPose()
        pose.blinkLeft = 1
        r.apply(pose)

        let lidAfter = r.bones[.lidUL]!.simdTransform
        let eyeAfter = r.bones[.eyeL]!.simdTransform
        XCTAssertNotEqual(lidRest.columns.1.y, lidAfter.columns.1.y, accuracy: 1e-4,
                          "眨眼应旋转上眼睑（绕 X 轴旋转会改变 Y 列）")
        // The eyeball's basis must be unchanged: no scale, no rotation.
        for col in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(eyeRest[col][row], eyeAfter[col][row], accuracy: 1e-5,
                               "眼球不应随眨眼变化（列 \(col) 行 \(row)）")
            }
        }
    }

    /// A blink on one side must not close the other eye.
    func testBlinkIsPerSide() throws {
        let r = try rig()
        var pose = DinosaurPose()
        pose.blinkLeft = 1
        r.apply(pose)
        let left = r.bones[.lidUL]!.simdTransform
        let right = r.bones[.lidUR]!.simdTransform
        // The two eyes are mirrored, so their rotation signs differ; what matters is that the
        // right lid did not move at all.
        r.apply(.neutral)
        let rightRest = r.bones[.lidUR]!.simdTransform
        XCTAssertNotEqual(left.columns.1.y, rightRest.columns.1.y, accuracy: 1e-4)
        for col in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(right[col][row], rightRest[col][row], accuracy: 1e-5,
                               "左眼眨眼不应影响右眼")
            }
        }
    }

    /// Opening the mouth must rotate the jaw around its hinge and leave the skull alone.
    func testJawOpensWithoutMovingSkull() throws {
        let r = try rig()
        r.apply(.neutral)
        let jawRest = r.bones[.jaw]!.simdTransform
        let headRest = r.bones[.head]!.simdTransform

        var pose = DinosaurPose()
        pose.jawOpen = 1
        r.apply(pose)

        XCTAssertNotEqual(jawRest.columns.1.y, r.bones[.jaw]!.simdTransform.columns.1.y,
                          accuracy: 1e-4, "张嘴应旋转下颌（绕 X 轴旋转会改变 Y 列）")
        for col in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(headRest[col][row], r.bones[.head]!.simdTransform[col][row],
                               accuracy: 1e-5, "张嘴不应移动头骨")
            }
        }
    }

    /// The jaw must actually move the teeth and tongue that belong to it.
    func testJawMovesItsTeethAndTongue() throws {
        let r = try rig()
        r.apply(.neutral)
        let rest = r.skinnedPositions()
        var pose = DinosaurPose()
        pose.jawOpen = 1
        r.apply(pose)
        let opened = r.skinnedPositions()

        var jawMoved = 0
        var headMoved = 0
        for (v, role) in r.vertexRoles.enumerated() {
            let d = simd_distance(rest[v], opened[v])
            if role == .jaw { if d > 0.01 { jawMoved += 1 } }
            if role == .head { if d > 0.01 { headMoved += 1 } }
        }
        XCTAssertGreaterThan(jawMoved, 100, "下颌顶点应随张嘴移动（实际 \(jawMoved)）")
        XCTAssertEqual(headMoved, 0, "头骨顶点不应随张嘴移动（实际 \(headMoved)）")
    }

    /// The rest pose must reproduce the geometry exactly.
    func testRestPoseMatchesGeometry() throws {
        let r = try rig()
        r.apply(.neutral)
        let skinned = r.skinnedPositions()
        for i in 0..<r.restPositions.count {
            XCTAssertLessThan(simd_distance(skinned[i], r.restPositions[i]), 1e-3,
                              "顶点 \(i) 静止姿态不一致")
        }
    }

    /// Every generated species must load and animate the same way — one working dinosaur is
    /// not evidence that the generator generalises.
    func testEveryGeneratedSpeciesAnimates() throws {
        XCTAssertEqual(DinosaurCatalog.generated.count, 30)
        for species in DinosaurCatalog.generated {
            let r = try DinosaurRig(species: species)
            XCTAssertTrue(r.hasJaw, "\(species.id) 缺少下颌")
            XCTAssertTrue(r.hasEyes, "\(species.id) 缺少眼睛")
            XCTAssertTrue(r.hasArms, "\(species.id) 缺少前肢")
            for role in [RigRole.lidUL, .lidLL, .lidUR, .lidLR] {
                XCTAssertNotNil(r.bones[role], "\(species.id) 缺少眼睑骨骼 \(role.rawValue)")
            }

            // Blink must move the lids and leave the eyeballs alone.
            r.apply(.neutral)
            let eyeRest = r.bones[.eyeL]!.simdTransform
            let lidRest = r.bones[.lidUL]!.simdTransform
            var pose = DinosaurPose()
            pose.blinkLeft = 1
            pose.jawOpen = 1
            r.apply(pose)
            XCTAssertNotEqual(lidRest.columns.1.y, r.bones[.lidUL]!.simdTransform.columns.1.y,
                              accuracy: 1e-4, "\(species.id) 眨眼未旋转眼睑")
            for col in 0..<4 {
                for row in 0..<4 {
                    XCTAssertEqual(eyeRest[col][row], r.bones[.eyeL]!.simdTransform[col][row],
                                   accuracy: 1e-5, "\(species.id) 眨眼影响了眼球")
                }
            }

            // Rest pose must still be exact.
            r.apply(.neutral)
            let skinned = r.skinnedPositions()
            for i in 0..<r.restPositions.count {
                XCTAssertLessThan(simd_distance(skinned[i], r.restPositions[i]), 1e-3,
                                  "\(species.id) 顶点 \(i) 静止姿态不一致")
            }
        }
    }

    /// The eyelid close angles must come from the model, not from a hardcoded constant, so a
    /// regenerated model with different lid coverage stays correct.
    func testLidAnglesComeFromModelExtras() throws {
        let r = try rig()
        XCTAssertGreaterThan(r.lidCloseUpper, 0)
        XCTAssertGreaterThan(r.lidCloseLower, 0)
        XCTAssertGreaterThan(r.jawOpenDegrees, 0)
        // The generator writes 67 / 64 for the T-rex.
        XCTAssertEqual(r.lidCloseUpper, 67, accuracy: 0.5)
        XCTAssertEqual(r.lidCloseLower, 64, accuracy: 0.5)
    }

    /// Applying a pose and then the neutral pose must return to the rest pose exactly.
    func testResetIsExact() throws {
        let r = try rig()
        r.apply(.neutral)
        let rest = r.skinnedPositions()
        var pose = DinosaurPose()
        pose.jawOpen = 1
        pose.blinkLeft = 1
        pose.headYaw = 0.5
        r.apply(pose)
        r.apply(.neutral)
        let after = r.skinnedPositions()
        for i in 0..<rest.count {
            XCTAssertLessThan(simd_distance(rest[i], after[i]), 1e-4, "顶点 \(i) 未回到静止姿态")
        }
    }
}
