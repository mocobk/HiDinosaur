import Foundation
import SceneKit
import simd

/// Target pose for a dinosaur, in character space (+Y up, +Z forward, +X the character's left).
///
/// Every value is produced by `PoseMapper` from the tracking input; `DinosaurRig.apply`
/// turns it into bone transforms. No baked animation clip is involved anywhere.
public struct DinosaurPose: Equatable {
    /// Head yaw in radians; positive turns the head towards the character's left (+X).
    public var headYaw: Float = 0
    /// Head pitch in radians; positive looks up.
    public var headPitch: Float = 0
    /// Head roll in radians; positive tilts the head towards the character's left.
    public var headRoll: Float = 0

    /// 0 = closed, 1 = fully open.
    public var jawOpen: Float = 0
    /// 0 = open, 1 = closed.
    public var blinkLeft: Float = 0
    public var blinkRight: Float = 0
    /// 0 = neutral, 1 = raised.
    public var browLeft: Float = 0
    public var browRight: Float = 0

    /// Forelimb lift, 0 = rest, 1 = fully raised.
    public var armRaiseLeft: Float = 0
    public var armRaiseRight: Float = 0
    /// Forelimb lateral swing, -1 … 1.
    public var armSwingLeft: Float = 0
    public var armSwingRight: Float = 0

    /// Tail wag, -1 … 1.
    public var tailSwing: Float = 0
    /// Vertical bounce of the whole body, -1 … 1.
    public var bodyBounce: Float = 0
    /// Body lean (side to side), -1 … 1.
    public var bodyLean: Float = 0
    /// 0 … 1, drives the "happy" exaggeration (eye squint, extra bounce).
    public var smile: Float = 0

    /// Walk cycle phase, 0 … 1 (one full stride). Computed by the pose mapper from the
    /// interaction clock so every dinosaur keeps its own steady beat.
    public var walkCycle: Float = 0
    /// Walk amplitude, 0 = standing still, 1 = full marching step. The mapper collapses
    /// this to zero as soon as a hand is raised, so the dinosaur plants its feet.
    public var walkStrength: Float = 0

    public init() {}

    public static let neutral = DinosaurPose()
}

/// A loaded, rigged dinosaur that can be posed procedurally.
///
/// Two rig kinds are supported behind one interface:
/// * part-based (`RigBuilder`, Gobkit models) — rigid parts bound to semantic bones;
/// * region-based (`RegionRigBuilder`, single-shell high-detail models) — smooth weights
///   over geometric regions.
///
/// Callers only ever see `bones`, `restLocal`, `restModel`, `vertexRoles` and `restPositions`.
public final class DinosaurRig {
    public let species: DinosaurSpecies
    /// Node to add to a scene; already scaled so the dinosaur stands on y = 0.
    public let node: SCNNode
    /// Scale applied to the rig root to reach `targetHeight`.
    public let normalizationScale: Float

    public static let targetHeight: Float = 2.0

    /// Container node in unscaled model space.
    public let root: SCNNode
    public let meshNode: SCNNode
    public let bones: [RigRole: SCNNode]
    public let restLocal: [RigRole: simd_float4x4]
    public let restModel: [RigRole: simd_float4x4]
    public let pivots: [RigRole: SIMD3<Float>]
    /// Dominant role per vertex.
    public let vertexRoles: [RigRole]
    public let restPositions: [SIMD3<Float>]
    public let restNormals: [SIMD3<Float>]
    public let triangleIndices: [UInt32]
    public let warnings: [String]
    /// Part index → role. Empty for region rigs, which have no mesh parts.
    public let partRoles: [Int: RigRole]
    /// Part list. Empty for region rigs.
    public let parts: [MeshPart]
    /// Rotation (degrees) that fully closes the upper / lower eyelids. Read from the model's
    /// scene `extras` when it ships them, so the geometry and the motion cannot drift apart.
    public let lidCloseUpper: Float
    public let lidCloseLower: Float
    /// Rotation (degrees) of the jaw at `jawOpen == 1`.
    public let jawOpenDegrees: Float

    public init(species: DinosaurSpecies, loaded: GLTFLoadResult) throws {
        self.species = species

        let root: SCNNode
        let meshNode: SCNNode
        let bones: [RigRole: SCNNode]
        let restLocal: [RigRole: simd_float4x4]
        let restModel: [RigRole: simd_float4x4]
        let pivots: [RigRole: SIMD3<Float>]
        let vertexRoles: [RigRole]
        let restPositions: [SIMD3<Float>]
        let restNormals: [SIMD3<Float>]
        let triangleIndices: [UInt32]
        let warnings: [String]
        let partRoles: [Int: RigRole]
        let parts: [MeshPart]

        if species.usesGeneratedRig {
            let g = try GeneratedRigBuilder.build(loaded: loaded)
            root = g.root
            meshNode = g.meshNode
            bones = g.bones
            restLocal = g.restLocal
            restModel = g.restModel
            pivots = g.pivots
            vertexRoles = g.vertexRoles
            restPositions = g.restPositions
            restNormals = g.restNormals
            triangleIndices = g.triangleIndices
            warnings = g.warnings
            partRoles = [:]
            parts = []
        } else if let regionHints = species.regionHints {
            let r = try RegionRigBuilder.build(loaded: loaded, hints: regionHints)
            root = r.root
            meshNode = r.meshNode
            bones = r.bones
            restLocal = r.restLocal
            restModel = r.restModel
            pivots = r.pivots
            vertexRoles = r.vertexRoles
            restPositions = r.restPositions
            restNormals = r.restNormals
            triangleIndices = r.triangleIndices
            warnings = r.warnings
            partRoles = [:]
            parts = []
        } else {
            let b = try RigBuilder.build(loaded: loaded, hints: species.hints)
            root = b.root
            meshNode = b.meshNode
            bones = b.bones
            restLocal = b.restLocal
            restModel = b.restModel
            pivots = b.pivots
            vertexRoles = b.vertexRoles
            restPositions = b.analysis.restPositions
            restNormals = b.analysis.restNormals
            triangleIndices = b.analysis.triangleIndices
            warnings = b.warnings
            partRoles = b.partRoles
            parts = b.analysis.parts
        }

        self.root = root
        self.meshNode = meshNode
        self.bones = bones
        self.restLocal = restLocal
        self.restModel = restModel
        self.pivots = pivots
        self.vertexRoles = vertexRoles
        self.restPositions = restPositions
        self.restNormals = restNormals
        self.triangleIndices = triangleIndices
        self.warnings = warnings
        self.partRoles = partRoles
        self.parts = parts

        // Rig metadata from the model itself, with the values the generator currently writes
        // as the fallback.
        let extras = loaded.document.sceneExtras
        func number(_ key: String, _ fallback: Float) -> Float {
            (extras[key] as? NSNumber)?.floatValue ?? fallback
        }
        self.lidCloseUpper = number("lidCloseDegreesUpper", 24)
        self.lidCloseLower = number("lidCloseDegreesLower", 32)
        // Older generated models carry 15-24°; a wide open jaw reads much better on screen,
        // so the fallback gives more range to models without the extra metadata.
        let authored = number("jawOpenDegrees", 34)
        self.jawOpenDegrees = species.usesGeneratedRig ? max(authored, 46) : authored

        var bmin = restPositions[0], bmax = restPositions[0]
        for p in restPositions.dropFirst() {
            bmin = simd_min(bmin, p)
            bmax = simd_max(bmax, p)
        }
        let height = max(bmax.y - bmin.y, 0.001)
        let scale = DinosaurRig.targetHeight / height
        self.normalizationScale = scale

        let holder = SCNNode()
        holder.name = "Dinosaur"
        root.scale = SCNVector3(CGFloat(scale), CGFloat(scale), CGFloat(scale))
        root.position = SCNVector3(
            CGFloat(-(bmin.x + bmax.x) / 2 * scale),
            CGFloat(-bmin.y * scale),
            CGFloat(-(bmin.z + bmax.z) / 2 * scale))
        holder.addChildNode(root)
        self.node = holder
    }

    public convenience init(species: DinosaurSpecies) throws {
        guard let url = ResourceLocator.modelURL(named: species.modelFile) else {
            throw NSError(domain: "DinosaurRig", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "找不到模型文件 \(species.modelFile)"
            ])
        }
        try self.init(species: species, loaded: try GLTFLoader.load(contentsOf: url))
    }

    public var hasJaw: Bool { bones[.jaw] != nil }
    public var hasEyes: Bool { bones[.eyeL] != nil && bones[.eyeR] != nil }
    public var hasArms: Bool { bones[.armL] != nil && bones[.armR] != nil }

    /// Restores the rest pose.
    public func reset() {
        for (role, node) in bones {
            node.simdTransform = restLocal[role] ?? matrix_identity_float4x4
        }
    }

    /// Applies a pose on top of the rest pose.
    public func apply(_ pose: DinosaurPose) {
        reset()
        let root = root
        let ex = species.exaggeration

        // Body: bounce + lean (squash & stretch).
        if let body = bones[.body] {
            let bounce = pose.bodyBounce
            let squash = 1 + 0.06 * ex * bounce
            BonePose.scale(SIMD3<Float>(1 / sqrt(max(squash, 0.5)), squash, 1 / sqrt(max(squash, 0.5))),
                           bone: body, modelRoot: root)
            if abs(bounce) > 0.001 {
                var m = body.simdTransform
                m.columns.3.y += 0.095 * ex * bounce
                body.simdTransform = m
            }
            if abs(pose.bodyLean) > 0.001 {
                BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(0, 0, 1),
                                                  degrees: -pose.bodyLean * 10 * ex),
                                bone: body, modelRoot: root)
            }
        }

        // Walk cycle: the hind legs alternate about their hip pivots, the forelimbs
        // counter-swing a little the way arms do while walking, and the body dips once per
        // step pair. The whole layer scales with `walkStrength`, which the pose mapper
        // collapses to zero while a hand is raised — the wave plants the feet.
        if pose.walkStrength > 0.001 {
            let phase = pose.walkCycle * 2 * Float.pi
            let stride = sin(phase) * 24 * ex * pose.walkStrength
            let armSwing = sin(phase + .pi) * 10 * ex * pose.walkStrength
            let backStride = -stride
            let legPairs: [(RigRole, Float)] = [
                (.legL, stride), (.legR, backStride),
                (.legFL, stride), (.legFR, backStride),
                (.legBL, backStride), (.legBR, stride),
            ]
            for (role, angle) in legPairs {
                if let leg = bones[role] {
                    BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(1, 0, 0),
                                                      degrees: angle),
                                    bone: leg, modelRoot: root)
                }
            }
            // Forelimbs counter-swing only while they are not doing a raise.
            if pose.armRaiseLeft < 0.1 && pose.armRaiseRight < 0.1 {
                let backArm = -armSwing
                let armPairs: [(RigRole, Float)] = [(.armL, armSwing), (.armR, backArm)]
                for (role, angle) in armPairs {
                    if let arm = bones[role] {
                        BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(1, 0, 0),
                                                          degrees: angle),
                                        bone: arm, modelRoot: root)
                    }
                }
            }
            if let body = bones[.body] {
                var m = body.simdTransform
                let dip = abs(cos(phase)) * 0.022 * ex * pose.walkStrength
                m.columns.3.y += dip
                body.simdTransform = m
            }
        }

        // Tail wag (wide: the tail is the most visible limb from the front).
        if let tail = bones[.tail], abs(pose.tailSwing) > 0.001 {
            BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(0, 1, 0),
                                              degrees: pose.tailSwing * 46 * ex),
                            bone: tail, modelRoot: root)
        }

        // Head.
        if let head = bones[.head] {
            if abs(pose.headYaw) > 0.0005 {
                BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(0, 1, 0),
                                                  degrees: pose.headYaw * 180 / .pi),
                                bone: head, modelRoot: root)
            }
            if abs(pose.headPitch) > 0.0005 {
                // 1.4× boost: a natural head nod spans a narrow Vision range, so a plain
                // 1:1 mapping read as "the dinosaur barely moves" in real use.
                BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(1, 0, 0),
                                                  degrees: -pose.headPitch * 1.4 * 180 / .pi),
                                bone: head, modelRoot: root)
            }
            if abs(pose.headRoll) > 0.0005 {
                BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(0, 0, 1),
                                                  degrees: -pose.headRoll * 180 / .pi),
                                bone: head, modelRoot: root)
            }
        }

        // Keep the jaw independent of the skull and rotate about the local
        // hinge, so a head turn does not dislocate the chin.
        if let jaw = bones[.jaw], pose.jawOpen > 0.001 {
            let open = min(pose.jawOpen, 1)
            if species.usesGeneratedRig {
                jaw.simdOrientation *= BonePose.rotation(axis: [1,0,0], degrees: open * jawOpenDegrees)
            } else {
                BonePose.rotate(BonePose.rotation(axis: [1,0,0], degrees: open * jawOpenDegrees),
                                bone: jaw, modelRoot: root)
            }
        }

        // Eyes. Two mechanisms, depending on what the model actually has:
        //  * eyelid bones — the lids slide over the eyeballs, which is a real blink;
        //  * no lids — the eye part is squashed vertically, which is all a part-based model
        //    can do and why those models look like their eyes are being flattened.
        let squint = 0.18 * pose.smile * ex
        if bones[.lidUL] != nil || bones[.lidUR] != nil {
            applyEyelids(blinkLeft: pose.blinkLeft, blinkRight: pose.blinkRight,
                         squint: squint, modelRoot: root)
        } else {
            if let eyeL = bones[.eyeL] {
                let s = max(0.08, 1 - 0.92 * pose.blinkLeft - squint)
                BonePose.scale(SIMD3<Float>(1, s, 1), bone: eyeL, modelRoot: root)
            }
            if let eyeR = bones[.eyeR] {
                let s = max(0.08, 1 - 0.92 * pose.blinkRight - squint)
                BonePose.scale(SIMD3<Float>(1, s, 1), bone: eyeR, modelRoot: root)
            }
        }

        // Brows / horns: lift.
        for (role, value) in [(RigRole.browL, pose.browLeft), (RigRole.browR, pose.browRight)] {
            guard let brow = bones[role], value > 0.001 else { continue }
            var m = brow.simdTransform
            m.columns.3.y += 0.058 * value * ex
            brow.simdTransform = m
        }

        // Bring the wrist out to the side before lifting, keeping claws clear of the snout.
        for (role, raise, swing) in [(RigRole.armL, pose.armRaiseLeft, pose.armSwingLeft),
                                     (RigRole.armR, pose.armRaiseRight, pose.armSwingRight)] {
            guard let arm = bones[role] else { continue }
            let sign: Float = role == .armL ? 1 : -1
            let lift = min(max(raise, 0), 1)
            guard lift > 0.001 else { continue }
            let outside = sign * min(1, max(-1, swing))
            // Aim the limb along the shoulder-to-tip ray of its Blender rest pose.
            // Spread laterally before lifting so forefeet clear the chest.
            let leg = (pivots[role]?.z ?? 0) > 0.50
            let rest: SIMD3<Float>
            let upper: Float
            let forward: Float
            switch species.id {
            case "gen-pterodactylus":
                rest = [sign*1.53, 0.44, -1.03]
                upper = 0.86 - outside * 0.52
                forward = -0.12
            case "gen-plesiosaurus":
                rest = [sign*0.98, -0.75, -0.84]
                upper = 0.84 - outside * 0.50
                forward = 0.08
            default:
                rest = leg ? [-sign*0.06, -1.14, 0.28] : [sign*0.33, -0.47, 0.53]
                let longClaws = species.id == "gen-therizinosaurus"
                upper = (leg ? 0.77 : 0.72) - outside * (longClaws ? 0.48 : (leg ? 0.41 : 0.39))
                forward = leg ? 0.51 : 0.34
                // Short toy arms unfold along the shoulder-to-claw axis. Keep
                // their girth and the shoulder joint fixed as the hand reaches out.
                if !leg && species.usesGeneratedRig {
                    let axis = simd_normalize(rest)
                    let extent: Float = (longClaws ? 0.30 : 0.59)*lift
                    var stretch = matrix_identity_float4x4
                    let delta = SIMD4<Float>(axis * extent, 0)
                    stretch.columns.0 += delta*axis.x
                    stretch.columns.1 += delta*axis.y
                    stretch.columns.2 += delta*axis.z
                    arm.simdTransform = arm.simdTransform * stretch
                }
            }
            let ray = SIMD3<Float>(sign*cos(upper),sin(upper),forward)
            let aim = simd_quatf(from: simd_normalize(rest), to: simd_normalize(ray))
            let rotation = simd_slerp(simd_quatf(real: 1, imag: .zero), aim, lift)
            BonePose.rotate(rotation, bone: arm, modelRoot: root)
        }
    }

    // MARK: - Eyelids

    /// Slides the upper lid down and the lower lid up over each eyeball.
    ///
    /// The generated lids are mirror images of each other (both shells wrap their eyeball
    /// with "up" pointing along world +Y), so the closing rotation needs the **same** sign
    /// for both eyes: upper lids rotate forward/down, lower lids rotate backward/up. The
    /// angles come from the model (`lidCloseUpper` / `lidCloseLower`).
    private func applyEyelids(blinkLeft: Float, blinkRight: Float, squint: Float,
                              modelRoot: SCNNode) {
        // A smile narrows the eye a little, exactly like a real one.
        let left = min(max(blinkLeft + squint, 0), 1)
        let right = min(max(blinkRight + squint, 0), 1)
        for (role, amount, sign) in [
            (RigRole.lidUL, left, Float(1)),
            (RigRole.lidLL, left, Float(-1)),
            (RigRole.lidUR, right, Float(1)),
            (RigRole.lidLR, right, Float(-1)),
        ] {
            guard let lid = bones[role], amount > 0.001 else { continue }
            let degrees = (role == .lidUL || role == .lidUR) ? lidCloseUpper : lidCloseLower
            BonePose.rotate(BonePose.rotation(axis: SIMD3<Float>(1, 0, 0),
                                              degrees: sign * amount * degrees),
                            bone: lid, modelRoot: modelRoot)
        }
    }

    // MARK: - Verification helpers

    /// CPU skinning of the current pose in model space (used by tests and the probe).
    ///
    /// Only the dominant role per vertex is used, which is exact for part-based rigs and an
    /// approximation for region rigs (whose real weights blend up to 4 roles). It is accurate
    /// enough for verification: at rest every matrix is identity, so the rest pose always
    /// reproduces `restPositions` exactly.
    public func skinnedPositions() -> [SIMD3<Float>] {
        let roles = RigRole.allCases.filter { bones[$0] != nil }
        var index: [RigRole: Int] = [:]
        for (i, r) in roles.enumerated() { index[r] = i }
        var matrices = [simd_float4x4](repeating: matrix_identity_float4x4, count: roles.count)
        for (i, r) in roles.enumerated() {
            let bone = bones[r]!
            let model = root.composedWorldMatrix.inverse * bone.composedWorldMatrix
            matrices[i] = model * (restModel[r]?.inverse ?? matrix_identity_float4x4)
        }
        var out = [SIMD3<Float>](repeating: .zero, count: restPositions.count)
        for v in 0..<restPositions.count {
            let role = vertexRoles[v]
            let m = matrices[index[role] ?? 0]
            let p = m * SIMD4<Float>(restPositions[v].x, restPositions[v].y,
                                     restPositions[v].z, 1)
            out[v] = SIMD3(p.x, p.y, p.z)
        }
        return out
    }

    /// Mean model-space position of the vertices owned by a role (current pose).
    public func centroid(of role: RigRole) -> SIMD3<Float>? {
        let positions = skinnedPositions()
        var acc = SIMD3<Float>.zero
        var n: Float = 0
        for (v, r) in vertexRoles.enumerated() where r == role {
            acc += positions[v]
            n += 1
        }
        return n > 0 ? acc / n : nil
    }
}
