import Foundation
import SceneKit
import simd

/// Semantic roles a mesh part can play in the re-rigged skeleton.
public enum RigRole: String, CaseIterable {
    case body, tail
    case head, jaw
    case eyeL, eyeR
    case browL, browR
    case armL, armR
    case legFL, legFR, legBL, legBR
    /// Hind-leg pair of the procedurally generated models ("legL"/"legR" node names).
    case legL, legR
    /// Upper / lower eyelids. Only the procedurally generated models have these: their eyes
    /// are real geometry with lids that slide over them, which is what makes a blink read as
    /// a blink. Models whose eyes are painted into the texture have no lid bones.
    case lidUL, lidLL, lidUR, lidLR

    public var isLeft: Bool {
        switch self {
        case .eyeL, .browL, .armL, .legFL, .legBL, .legL, .lidUL, .lidLL: return true
        default: return false
        }
    }

    /// True for the eyelid roles, which are driven by blink rather than by a transform.
    public var isEyelid: Bool {
        switch self {
        case .lidUL, .lidLL, .lidUR, .lidLR: return true
        default: return false
        }
    }
}

/// Where the forelimbs (the limbs that follow the user's hands) come from.
public enum ForelimbSource {
    /// Separate arm parts bound to the body (T-rex arms, pterosaur wings).
    case spineArms
    /// The front legs of a quadruped, or wings that were authored as front legs.
    case frontLegs
}

/// How the lower jaw is obtained.
public enum JawHint {
    /// No separate jaw: the mouth cannot be opened.
    case none
    /// The head-group part with this vertex count (and the largest volume among matches).
    case part(vertexCount: Int)
    /// Split the head part: vertices below `yFraction` of the head height and in front of
    /// `hingeZFraction` of the head depth become the jaw.
    case splitHead(yFraction: Float, hingeZFraction: Float)
}

/// Per-species hints for the automatic rig. The generic rules do the rest.
public struct RigHints {
    public var forelimb: ForelimbSource
    public var jaw: JawHint
    /// Vertex counts of the eye parts (the pack reuses one eye template for every model).
    public var eyeVertexCounts: [Int]
    /// Vertex counts of optional brow parts (horns / crests) used for the "brow raise" expression.
    public var browVertexCounts: [Int]

    public init(forelimb: ForelimbSource = .frontLegs,
                jaw: JawHint = .none,
                eyeVertexCounts: [Int] = [20, 24],
                browVertexCounts: [Int] = []) {
        self.forelimb = forelimb
        self.jaw = jaw
        self.eyeVertexCounts = eyeVertexCounts
        self.browVertexCounts = browVertexCounts
    }
}

/// Result of re-rigging a model.
public struct RigBuildResult {
    /// Container node in unscaled model space; scale/position it to place the dinosaur.
    public let root: SCNNode
    public let meshNode: SCNNode
    public let bones: [RigRole: SCNNode]
    public let restLocal: [RigRole: simd_float4x4]
    /// Rest transform of each bone in model space (container space).
    public let restModel: [RigRole: simd_float4x4]
    public let pivots: [RigRole: SIMD3<Float>]
    /// Part index → role.
    public let partRoles: [Int: RigRole]
    /// Vertex index → role (differs from the part role only for split jaws).
    public let vertexRoles: [RigRole]
    public let analysis: MeshAnalysis
    public let warnings: [String]
}

public enum RigError: LocalizedError {
    case noMesh
    case noBody

    public var errorDescription: String? {
        switch self {
        case .noMesh: return "模型缺少蒙皮网格"
        case .noBody: return "无法识别模型躯干"
        }
    }
}

/// Re-rigs a Gobkit dinosaur model.
///
/// The shipped skin weights only cover the body, tail and legs — head, jaw, eyes and arms
/// have no vertices bound to them, so the file's own head/mouth/hand bones are inert.
/// HiDinosaur therefore assigns the rigid mesh parts to semantic bones and builds its own
/// skeleton, which is then driven procedurally (no baked animation is ever played).
public enum RigBuilder {

    private static let legOwners: Set<String> = ["LeftLegB", "RightLegB", "LeftLegF", "RightLegF"]

    public static func build(loaded: GLTFLoadResult, hints: RigHints) throws -> RigBuildResult {
        guard let analysis = MeshAnalysis.analyze(loaded) else { throw RigError.noMesh }
        var warnings: [String] = []
        let parts = analysis.parts

        // MARK: 1. Body / tail / legs
        let spineParts = parts.filter { $0.originalOwner == "Spine" }
        guard let body = spineParts.max(by: { $0.volume < $1.volume }) else { throw RigError.noBody }

        var partRoles: [Int: RigRole] = [:]
        partRoles[body.index] = .body

        for p in parts where p.originalOwner == "Tail" { partRoles[p.index] = .tail }
        for p in parts where legOwners.contains(p.originalOwner) {
            switch p.originalOwner {
            case "LeftLegF": partRoles[p.index] = .legFL
            case "RightLegF": partRoles[p.index] = .legFR
            case "LeftLegB": partRoles[p.index] = .legBL
            default: partRoles[p.index] = .legBR
            }
        }

        // MARK: 2. Head
        // The head is the largest spine part in the front half of the body. Picking the part
        // with the largest z extent instead would mistake beaks / jaws for the skull.
        let bodyCenter = body.center
        let frontCandidates = spineParts.filter { $0.index != body.index && $0.center.z > bodyCenter.z }
        let head = frontCandidates.max(by: { $0.volume < $1.volume })
            ?? spineParts.filter { $0.index != body.index }.max(by: { $0.max.z < $1.max.z })
        var headGroup: [MeshPart] = []
        if let head {
            partRoles[head.index] = .head
            // Parts around the head belong to it; nothing *below* the head does (that is where
            // arms and chest parts live), so the vertical margin is zero.
            let margin = head.size * 0.2
            for p in parts where partRoles[p.index] == nil {
                let inHead = p.center.x >= head.min.x - margin.x && p.center.x <= head.max.x + margin.x
                    && p.center.y >= head.min.y && p.center.y <= head.max.y + margin.y * 1.75
                    && p.center.z >= head.min.z - margin.z && p.center.z <= head.max.z + margin.z
                if inHead || p.overlap(with: head) > 0.5 {
                    headGroup.append(p)
                }
            }
        } else {
            warnings.append("未识别到独立头部部件，头部动作将不可用")
        }

        // MARK: 3. Eyes
        var eyeParts: (left: [MeshPart], right: [MeshPart]) = ([], [])
        if let head {
            let halfWidth = Swift.max(head.size.x / 2, 0.001)
            let candidates = headGroup.filter { p in
                hints.eyeVertexCounts.contains(p.vertexCount)
                    && abs(p.center.x) > 0.3 * halfWidth
                    && p.center.y > head.min.y + 0.35 * head.size.y
            }
            for p in candidates {
                if p.center.x > 0 { eyeParts.left.append(p) } else { eyeParts.right.append(p) }
            }
            if eyeParts.left.isEmpty || eyeParts.right.isEmpty {
                warnings.append("未识别到完整的双眼部件，眨眼将不可用")
            }
        }
        for p in eyeParts.left { partRoles[p.index] = .eyeL }
        for p in eyeParts.right { partRoles[p.index] = .eyeR }

        // MARK: 4. Brows (horns / crests)
        if let head, !hints.browVertexCounts.isEmpty {
            let halfWidth = Swift.max(head.size.x / 2, 0.001)
            let candidates = headGroup.filter { p in
                partRoles[p.index] == nil
                    && hints.browVertexCounts.contains(p.vertexCount)
                    && abs(p.center.x) > 0.25 * halfWidth
            }
            for p in candidates {
                partRoles[p.index] = p.center.x > 0 ? .browL : .browR
            }
        }

        // MARK: 5. Jaw
        var jawVertices: [Int] = []
        var jawPart: MeshPart?
        if let head {
            switch hints.jaw {
            case .none:
                break
            case .part(let count):
                let matches = headGroup.filter { $0.vertexCount == count && partRoles[$0.index] == nil }
                // Several parts can share a vertex count; the jaw / beak is the forward-most one.
                if let p = matches.max(by: { $0.max.z < $1.max.z }) {
                    partRoles[p.index] = .jaw
                    jawPart = p
                } else {
                    warnings.append("未找到下颌部件（顶点数 \(count)），张嘴将不可用")
                }
            case .splitHead(let yFraction, let hingeZFraction):
                let planeY = head.min.y + yFraction * head.size.y
                let hingeZ = head.min.z + hingeZFraction * head.size.z
                for v in head.vertexIndices {
                    let p = analysis.restPositions[v]
                    if p.y < planeY && p.z > hingeZ { jawVertices.append(v) }
                }
                if jawVertices.isEmpty {
                    warnings.append("下颌切分为空，张嘴将不可用")
                }
            }
        }

        // MARK: 6. Forelimbs
        var armParts: (left: [MeshPart], right: [MeshPart]) = ([], [])
        let headGroupIndices = Set(headGroup.map(\.index))
        switch hints.forelimb {
        case .frontLegs:
            // Every part authored as a front leg (including toes / claws) follows the hands.
            for p in parts {
                if partRoles[p.index] == .legFL { partRoles[p.index] = .armL; armParts.left.append(p) }
                if partRoles[p.index] == .legFR { partRoles[p.index] = .armR; armParts.right.append(p) }
            }
            if armParts.left.isEmpty || armParts.right.isEmpty {
                warnings.append("未识别到前肢部件，手部动作将不可用")
            }
        case .spineArms:
            let candidates = parts.filter { partRoles[$0.index] == nil && !headGroupIndices.contains($0.index) }
            // Pick the largest mirror pair that is not centred on the body.
            var best: (MeshPart, MeshPart)?
            for a in candidates where a.center.x > 0 {
                for b in candidates where b.center.x < 0 {
                    guard isMirrorPair(a, b) else { continue }
                    if best == nil || a.volume + b.volume > best!.0.volume + best!.1.volume {
                        best = (a, b)
                    }
                }
            }
            if let best {
                armParts.left = [best.0]
                armParts.right = [best.1]
                partRoles[best.0.index] = .armL
                partRoles[best.1.index] = .armR
                // Claws and other small parts attached to the limb follow it.
                let margin = SIMD3<Float>(repeating: 0.6)
                for p in candidates where partRoles[p.index] == nil {
                    let nearLeft = p.center.x > 0 && best.0.contains(p.center, margin: 0)
                        && p.center.x >= best.0.min.x - margin.x && p.center.x <= best.0.max.x + margin.x
                        && p.center.y >= best.0.min.y - margin.y && p.center.y <= best.0.max.y + margin.y
                        && p.center.z >= best.0.min.z - margin.z && p.center.z <= best.0.max.z + margin.z
                    let nearRight = p.center.x < 0 && best.1.contains(p.center, margin: 0)
                        && p.center.x >= best.1.min.x - margin.x && p.center.x <= best.1.max.x + margin.x
                        && p.center.y >= best.1.min.y - margin.y && p.center.y <= best.1.max.y + margin.y
                        && p.center.z >= best.1.min.z - margin.z && p.center.z <= best.1.max.z + margin.z
                    if nearLeft { partRoles[p.index] = .armL; armParts.left.append(p) }
                    if nearRight { partRoles[p.index] = .armR; armParts.right.append(p) }
                }
            } else {
                warnings.append("未识别到前肢部件，手部动作将不可用")
            }
        }

        // MARK: 7. Remaining parts: head group → head, everything else → body
        for p in parts where partRoles[p.index] == nil {
            partRoles[p.index] = headGroupIndices.contains(p.index) ? .head : .body
        }

        // MARK: 8. Vertex roles
        var vertexRoles = [RigRole](repeating: .body, count: analysis.restPositions.count)
        for p in parts {
            let role = partRoles[p.index] ?? .body
            for v in p.vertexIndices { vertexRoles[v] = role }
        }
        if !jawVertices.isEmpty {
            for v in jawVertices { vertexRoles[v] = .jaw }
        }
        // A split jaw also claims teeth / mouth interior that sit below the mouth plane.
        if case .splitHead(let yFraction, let hingeZFraction) = hints.jaw, let head {
            let planeY = head.min.y + yFraction * head.size.y
            let hingeZ = head.min.z + hingeZFraction * head.size.z
            for v in 0..<vertexRoles.count where vertexRoles[v] == .head {
                let p = analysis.restPositions[v]
                if p.y < planeY && p.z > hingeZ { vertexRoles[v] = .jaw }
            }
        }

        // MARK: 9. Skeleton
        let bounds = analysis.bounds
        let bodyCentroid = analysis.centroid(of: body)
        var pivots: [RigRole: SIMD3<Float>] = [:]

        func pivotForParts(_ ps: [MeshPart], fallback: SIMD3<Float>) -> SIMD3<Float> {
            guard let first = ps.first else { return fallback }
            // The vertex of the group closest to the body centroid is the natural joint.
            var best = analysis.restPositions[first.vertexIndices[0]]
            var bestD = Float.greatestFiniteMagnitude
            for p in ps {
                for v in p.vertexIndices {
                    let d = simd_distance(analysis.restPositions[v], bodyCentroid)
                    if d < bestD { bestD = d; best = analysis.restPositions[v] }
                }
            }
            return best
        }

        pivots[.body] = SIMD3<Float>(0, bodyCentroid.y, bodyCentroid.z)
        pivots[.tail] = pivotForParts(parts.filter { partRoles[$0.index] == .tail },
                                      fallback: SIMD3(0, bodyCentroid.y, bounds.min.z))
        for role in [RigRole.legFL, .legFR, .legBL, .legBR] {
            let ps = parts.filter { partRoles[$0.index] == role }
            if !ps.isEmpty { pivots[role] = pivotForParts(ps, fallback: bodyCentroid) }
        }
        if let head {
            pivots[.head] = pivotForParts([head], fallback: bodyCentroid)
            if let c = centroidOf(eyeParts.left, analysis: analysis) { pivots[.eyeL] = c }
            if let c = centroidOf(eyeParts.right, analysis: analysis) { pivots[.eyeR] = c }

            let headCentroid = analysis.centroid(of: head)
            switch hints.jaw {
            case .part:
                if let jawPart {
                    var best = analysis.restPositions[jawPart.vertexIndices[0]]
                    var bestD = Float.greatestFiniteMagnitude
                    for v in jawPart.vertexIndices {
                        let d = simd_distance(analysis.restPositions[v], headCentroid)
                        if d < bestD { bestD = d; best = analysis.restPositions[v] }
                    }
                    pivots[.jaw] = best
                }
            case .splitHead(let yFraction, let hingeZFraction):
                pivots[.jaw] = SIMD3<Float>(0,
                                            head.min.y + yFraction * head.size.y,
                                            head.min.z + hingeZFraction * head.size.z)
            case .none:
                break
            }
            let browL = parts.filter { partRoles[$0.index] == .browL }
            let browR = parts.filter { partRoles[$0.index] == .browR }
            if !browL.isEmpty { pivots[.browL] = centroidOf(browL, analysis: analysis) }
            if !browR.isEmpty { pivots[.browR] = centroidOf(browR, analysis: analysis) }
        }
        if !armParts.left.isEmpty { pivots[.armL] = pivotForParts(armParts.left, fallback: bodyCentroid) }
        if !armParts.right.isEmpty { pivots[.armR] = pivotForParts(armParts.right, fallback: bodyCentroid) }

        // Build nodes
        let container = SCNNode()
        container.name = "DinoRoot"
        var bones: [RigRole: SCNNode] = [:]
        var restLocal: [RigRole: simd_float4x4] = [:]

        func makeBone(_ role: RigRole, parent: SCNNode, parentPivot: SIMD3<Float>) {
            guard let pivot = pivots[role] else { return }
            let node = SCNNode()
            node.name = role.rawValue
            let local = BonePose.translation(pivot - parentPivot)
            node.simdTransform = local
            parent.addChildNode(node)
            bones[role] = node
            restLocal[role] = local
        }

        makeBone(.body, parent: container, parentPivot: .zero)
        let bodyNode = bones[.body]!
        let bodyPivot = pivots[.body]!
        for role in [RigRole.tail, .head, .armL, .armR, .legFL, .legFR, .legBL, .legBR] {
            makeBone(role, parent: bodyNode, parentPivot: bodyPivot)
        }
        if let headNode = bones[.head], let headPivot = pivots[.head] {
            for role in [RigRole.jaw, .eyeL, .eyeR, .browL, .browR] {
                makeBone(role, parent: headNode, parentPivot: headPivot)
            }
        }

        // Model-space rest transforms (compose the local chain from the container down).
        var restModel: [RigRole: simd_float4x4] = [:]
        for role in RigRole.allCases {
            guard let node = bones[role] else { continue }
            var m = matrix_identity_float4x4
            var current: SCNNode? = node
            while let n = current, n !== container {
                m = n.simdTransform * m
                current = n.parent
            }
            restModel[role] = m
        }

        // MARK: 10. Geometry + skinner
        let orderedRoles = RigRole.allCases.filter { bones[$0] != nil }
        var roleIndex: [RigRole: UInt8] = [:]
        for (i, r) in orderedRoles.enumerated() { roleIndex[r] = UInt8(i) }

        var jointData = [UInt8](repeating: 0, count: analysis.restPositions.count * 4)
        var weightData = [Float](repeating: 0, count: analysis.restPositions.count * 4)
        for v in 0..<analysis.restPositions.count {
            let idx = roleIndex[vertexRoles[v]] ?? 0
            jointData[v * 4] = idx
            weightData[v * 4] = 1
        }

        guard let skinned = loaded.skinned.first, let original = skinned.node.geometry else {
            throw RigError.noMesh
        }
        var sources = original.sources.filter {
            $0.semantic != .boneIndices && $0.semantic != .boneWeights
        }
        sources.append(SCNGeometrySource(
            data: jointData.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .boneIndices, vectorCount: analysis.restPositions.count,
            usesFloatComponents: false, componentsPerVector: 4,
            bytesPerComponent: 1, dataOffset: 0, dataStride: 4))
        sources.append(SCNGeometrySource(
            data: weightData.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .boneWeights, vectorCount: analysis.restPositions.count,
            usesFloatComponents: true, componentsPerVector: 4,
            bytesPerComponent: 4, dataOffset: 0, dataStride: 16))

        let geometry = SCNGeometry(sources: sources, elements: original.elements)
        geometry.name = original.name
        geometry.materials = original.materials

        let meshNode = SCNNode()
        meshNode.name = "DinoMesh"
        meshNode.geometry = geometry
        container.addChildNode(meshNode)

        var inverse: [NSValue] = []
        var boneNodes: [SCNNode] = []
        for role in orderedRoles {
            let node = bones[role]!
            boneNodes.append(node)
            // IBM maps mesh-object space → bone space: inverse(boneRestInModelSpace) * bindMatrix
            let ibm = (restModel[role] ?? matrix_identity_float4x4).inverse * analysis.bindMatrix
            inverse.append(NSValue(scnMatrix4: ibm.scn))
        }
        if let weights = geometry.sources(for: .boneWeights).first,
           let indices = geometry.sources(for: .boneIndices).first {
            let skinner = SCNSkinner(baseGeometry: geometry,
                                     bones: boneNodes,
                                     boneInverseBindTransforms: inverse,
                                     boneWeights: weights,
                                     boneIndices: indices)
            skinner.skeleton = bodyNode
            skinner.baseGeometryBindTransform = SCNMatrix4Identity
            meshNode.skinner = skinner
        }

        return RigBuildResult(root: container, meshNode: meshNode, bones: bones,
                              restLocal: restLocal, restModel: restModel, pivots: pivots,
                              partRoles: partRoles,
                              vertexRoles: vertexRoles, analysis: analysis, warnings: warnings)
    }

    // MARK: - Helpers

    private static func centroidOf(_ parts: [MeshPart], analysis: MeshAnalysis) -> SIMD3<Float>? {
        guard !parts.isEmpty else { return nil }
        var acc = SIMD3<Float>.zero
        var n: Float = 0
        for p in parts {
            for v in p.vertexIndices { acc += analysis.restPositions[v]; n += 1 }
        }
        return n > 0 ? acc / n : nil
    }

    static func isMirrorPair(_ a: MeshPart, _ b: MeshPart) -> Bool {
        let tolerance: Float = 0.05
        guard abs(a.min.x + b.max.x) < tolerance, abs(a.max.x + b.min.x) < tolerance else { return false }
        guard abs(a.min.y - b.min.y) < tolerance, abs(a.max.y - b.max.y) < tolerance else { return false }
        guard abs(a.min.z - b.min.z) < tolerance, abs(a.max.z - b.max.z) < tolerance else { return false }
        return true
    }
}
