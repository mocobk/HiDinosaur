import Foundation
import SceneKit
import simd

/// Per-species description of where the regions live on a single-shell model.
///
/// High-detail models ship as ONE welded surface in an arbitrary static pose: upright
/// theropods, quadrupeds and sprawling marine reptiles all place the head differently.
/// Regions are therefore given as explicit boxes in *model-bounds fractions*: (0,0,0) is the
/// min corner of the bounding box and (1,1,1) the max corner (+Y up, +Z forward).
///
/// Boxes are half-open regions used only to decide *membership*; the actual skin weights
/// fall off smoothly across `blendFraction`, so adjacent regions never tear.
public struct RegionHints {
    /// Box that contains the head (skull, snout, horns, frill).
    public var headBox: (min: SIMD3<Float>, max: SIMD3<Float>)
    /// Box that contains the lower jaw (and the teeth / tongue attached to it).
    public var jawBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
    /// Box that contains the tail.
    public var tailBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
    /// Eye centres in model-bounds fractions, `left` = +X side.
    public var eyeCentres: (left: SIMD3<Float>, right: SIMD3<Float>)?
    public var eyeRadiusFraction: Float
    /// Brow centres (just above the eyes) in model-bounds fractions.
    public var browCentres: (left: SIMD3<Float>, right: SIMD3<Float>)?
    public var browRadiusFraction: Float
    /// Forelimb centres in model-bounds fractions.
    public var armCentres: (left: SIMD3<Float>, right: SIMD3<Float>)?
    public var armRadiusFraction: Float
    /// Weight falloff as a fraction of the bounding-box diagonal. Larger = softer joints.
    public var blendFraction: Float

    public init(headBox: (min: SIMD3<Float>, max: SIMD3<Float>),
                jawBox: (min: SIMD3<Float>, max: SIMD3<Float>)? = nil,
                tailBox: (min: SIMD3<Float>, max: SIMD3<Float>)? = nil,
                eyeCentres: (left: SIMD3<Float>, right: SIMD3<Float>)? = nil,
                eyeRadiusFraction: Float = 0.08,
                browCentres: (left: SIMD3<Float>, right: SIMD3<Float>)? = nil,
                browRadiusFraction: Float = 0.09,
                armCentres: (left: SIMD3<Float>, right: SIMD3<Float>)? = nil,
                armRadiusFraction: Float = 0.12,
                blendFraction: Float = 0.05) {
        self.headBox = headBox
        self.jawBox = jawBox
        self.tailBox = tailBox
        self.eyeCentres = eyeCentres
        self.eyeRadiusFraction = eyeRadiusFraction
        self.browCentres = browCentres
        self.browRadiusFraction = browRadiusFraction
        self.armCentres = armCentres
        self.armRadiusFraction = armRadiusFraction
        self.blendFraction = blendFraction
    }
}

/// Result of building a region rig for a single-shell model.
///
/// Exposes the same verification surface as `RigBuildResult` (`restPositions`,
/// `restNormals`, `vertexRoles`, `bounds`) so that `DinosaurRig`, the E2E runner and the
/// probe tools can treat both kinds of rig identically.
public struct RegionRigResult {
    public let root: SCNNode
    public let meshNode: SCNNode
    public let bones: [RigRole: SCNNode]
    public let restLocal: [RigRole: simd_float4x4]
    public let restModel: [RigRole: simd_float4x4]
    public let pivots: [RigRole: SIMD3<Float>]
    /// Up to 4 (role, weight) influences per vertex, flattened.
    public let jointIndices: [UInt8]
    public let jointWeights: [Float]
    public let vertexCount: Int
    public let warnings: [String]
    /// Dominant region per vertex, for verification.
    public let vertexRoles: [RigRole]
    /// Rest positions in model space (+Y up, +Z forward).
    public let restPositions: [SIMD3<Float>]
    public let restNormals: [SIMD3<Float>]
    public let triangleIndices: [UInt32]

    public var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let first = restPositions.first else { return (.zero, .zero) }
        var mn = first, mx = first
        for p in restPositions.dropFirst() {
            mn = simd_min(mn, p)
            mx = simd_max(mx, p)
        }
        return (mn, mx)
    }
}

public enum RegionRigError: LocalizedError {
    case noMesh
    case noBody
    case emptyGeometry

    public var errorDescription: String? {
        switch self {
        case .noMesh: return "模型缺少网格"
        case .noBody: return "模型缺少躯干骨骼"
        case .emptyGeometry: return "模型网格为空"
        }
    }
}

/// Builds a procedural skeleton for single-shell models.
///
/// Regions are found by geometry (bounding-box fractions) rather than by mesh connectivity,
/// and every vertex gets *smooth* weights so that rotating the head or opening the jaw bends
/// the surface instead of tearing it.
public enum RegionRigBuilder {

    /// Whether a point lies inside an optional box (no falloff).
    private static func contains(_ box: (min: SIMD3<Float>, max: SIMD3<Float>)?,
                                 _ p: SIMD3<Float>) -> Bool {
        guard let box else { return false }
        return p.x >= box.min.x && p.x <= box.max.x
            && p.y >= box.min.y && p.y <= box.max.y
            && p.z >= box.min.z && p.z <= box.max.z
    }

    /// The joint where a region attaches to the body: the point of the region box closest to
    /// the body centroid. Rotating around it keeps the region attached instead of swinging
    /// around its own centre.
    private static func neckPivot(head: (min: SIMD3<Float>, max: SIMD3<Float>),
                                  body: SIMD3<Float>) -> SIMD3<Float> {
        simd_min(simd_max(body, head.min), head.max)
    }

    /// The point of `box` closest to `pivot` — used for the jaw hinge.
    private static func clampToBox(_ box: (min: SIMD3<Float>, max: SIMD3<Float>),
                                   pivot: SIMD3<Float>) -> SIMD3<Float> {
        simd_min(simd_max(pivot, box.min), box.max)
    }

    public static func build(loaded: GLTFLoadResult, hints: RegionHints) throws -> RegionRigResult {
        // Locate the mesh geometry (single-shell models are usually not skinned).
        guard let meshNode = loaded.nodes.first(where: { $0.geometry != nil }),
              let geometry = meshNode.geometry else { throw RegionRigError.noMesh }
        guard let vertexSource = geometry.sources(for: .vertex).first,
              vertexSource.vectorCount > 0 else { throw RegionRigError.emptyGeometry }

        let count = vertexSource.vectorCount
        var positions = [SIMD3<Float>](repeating: .zero, count: count)
        vertexSource.data.withUnsafeBytes { ptr in
            let src = ptr.bindMemory(to: Float.self)
            let stride = vertexSource.dataStride / 4
            let offset = vertexSource.dataOffset / 4
            for i in 0..<count {
                let base = i * stride + offset
                positions[i] = SIMD3(src[base], src[base + 1], src[base + 2])
            }
        }

        // Model space = the mesh node's world transform applied to its vertices.
        let world = meshNode.composedWorldMatrix
        var rest = [SIMD3<Float>](repeating: .zero, count: count)
        for i in 0..<count {
            let p = world * SIMD4<Float>(positions[i].x, positions[i].y, positions[i].z, 1)
            rest[i] = SIMD3(p.x, p.y, p.z)
        }

        var bmin = rest[0], bmax = rest[0]
        for p in rest.dropFirst() {
            bmin = simd_min(bmin, p)
            bmax = simd_max(bmax, p)
        }
        let size = bmax - bmin
        var warnings: [String] = []

        // MARK: Region boxes

        /// Converts a box given in bounds fractions into model space.
        func absolute(_ box: (min: SIMD3<Float>, max: SIMD3<Float>))
            -> (min: SIMD3<Float>, max: SIMD3<Float>) {
            (bmin + box.min * size, bmin + box.max * size)
        }

        let head = absolute(hints.headBox)
        let jaw = hints.jawBox.map(absolute)
        let tail = hints.tailBox.map(absolute)

        func point(_ f: SIMD3<Float>) -> SIMD3<Float> { bmin + f * size }

        // MARK: Pivots

        var pivots: [RigRole: SIMD3<Float>] = [:]
        var bodyAcc = SIMD3<Float>.zero, bodyN: Float = 0
        for p in rest where !contains(head, p) && !contains(jaw, p) && !contains(tail, p) {
            bodyAcc += p; bodyN += 1
        }
        let bodyCentroid = bodyN > 0 ? bodyAcc / bodyN : (bmin + bmax) / 2
        pivots[.body] = SIMD3(0, bodyCentroid.y, bodyCentroid.z)

        // Head pivot = the neck: the head-box side that faces the body centroid, so the head
        // turns around the joint it actually attaches at.
        pivots[.head] = neckPivot(head: head, body: bodyCentroid)
        pivots[.tail] = tail.map { neckPivot(head: $0, body: bodyCentroid) }
            ?? SIMD3(0, bodyCentroid.y, bmin.z)
        // Jaw pivot = the hinge: the jaw-box corner nearest the head pivot.
        pivots[.jaw] = jaw.map { clampToBox($0, pivot: pivots[.head]!) }

        if let eyes = hints.eyeCentres {
            pivots[.eyeL] = point(eyes.left)
            pivots[.eyeR] = point(eyes.right)
        } else {
            warnings.append("未配置眼睛位置，眨眼将不可用")
        }
        if let brows = hints.browCentres {
            pivots[.browL] = point(brows.left)
            pivots[.browR] = point(brows.right)
        }
        if let arms = hints.armCentres {
            pivots[.armL] = point(arms.left)
            pivots[.armR] = point(arms.right)
        } else {
            warnings.append("未配置前肢位置，手部动作将不可用")
        }

        // MARK: Weights

        let diagonal = simd_length(size)
        let blend = max(hints.blendFraction * diagonal, 1e-4)
        var roles = [RigRole](repeating: .body, count: count)
        var jointIndices = [UInt8](repeating: 0, count: count * 4)
        var jointWeights = [Float](repeating: 0, count: count * 4)

        // Ordered roles → bone index. The index must address the same array that is handed to
        // the skinner below, so it is built from the roles that actually got a bone.
        let orderedRoles: [RigRole] = [.body, .tail, .head, .jaw, .eyeL, .eyeR, .browL, .browR, .armL, .armR]
        let activeRoles = orderedRoles.filter { pivots[$0] != nil }
        var roleIndex: [RigRole: UInt8] = [:]
        for (i, r) in activeRoles.enumerated() { roleIndex[r] = UInt8(i) }

        let eyeRadius = hints.eyeRadiusFraction * diagonal
        let browRadius = hints.browRadiusFraction * diagonal
        let armRadius = hints.armRadiusFraction * diagonal

        /// Smoothstep 0…1.
        func smooth(_ t: Float) -> Float { t * t * (3 - 2 * t) }

        /// 1 inside the box, falling smoothly to 0 across `blend` outside it.
        func boxWeight(_ box: (min: SIMD3<Float>, max: SIMD3<Float>)?, _ p: SIMD3<Float>) -> Float {
            guard let box else { return 0 }
            // Distance outside the box on each axis (0 when inside).
            let outside = simd_max(SIMD3<Float>(repeating: 0), simd_max(box.min - p, p - box.max))
            let d: Float = simd_length(outside)
            if d <= 0 { return 1 }
            if d >= blend { return 0 }
            return smooth(1 - d / blend)
        }

        /// Soft spherical weight around a pivot.
        func sphereWeight(_ centre: SIMD3<Float>?, _ radius: Float, _ p: SIMD3<Float>) -> Float {
            guard let centre, radius > 0 else { return 0 }
            let d: Float = simd_distance(p, centre)
            if d >= radius { return 0 }
            return smooth(1 - d / radius)
        }

        for v in 0..<count {
            let p = rest[v]
            var w: [RigRole: Float] = [:]

            let headW = boxWeight(head, p)
            let tailW = boxWeight(tail, p)
            let jawW = boxWeight(jaw, p)
            // The jaw belongs to the head, so it is carved out of the head's share.
            let headOnly = max(0, headW - jawW)
            let bodyW = max(0, 1 - headW - tailW)
            if headOnly > 0.001 { w[.head] = headOnly }
            if jawW > 0.001 { w[.jaw] = jawW }
            if tailW > 0.001 { w[.tail] = tailW }
            if bodyW > 0.001 { w[.body] = bodyW }

            // Eyes / brows / forelimbs are sub-regions: they take weight from whatever they
            // overlap, scaled so a fully-covered vertex is dominated by the sub-region.
            for (role, centre, radius) in [
                (RigRole.eyeL, pivots[.eyeL], eyeRadius),
                (RigRole.eyeR, pivots[.eyeR], eyeRadius),
                (RigRole.browL, pivots[.browL], browRadius),
                (RigRole.browR, pivots[.browR], browRadius),
                (RigRole.armL, pivots[.armL], armRadius),
                (RigRole.armR, pivots[.armR], armRadius),
            ] {
                let sw = sphereWeight(centre, radius, p)
                guard sw > 0.001 else { continue }
                // Eyes and brows live on the head: never let the head keep them.
                if role == .eyeL || role == .eyeR || role == .browL || role == .browR {
                    let fromHead = min(headOnly, sw)
                    w[.head] = max(0, (w[.head] ?? 0) - fromHead)
                    w[role] = fromHead
                } else {
                    let fromBody = min(bodyW, sw)
                    w[.body] = max(0, (w[.body] ?? 0) - fromBody)
                    w[role] = fromBody
                }
            }

            // Keep the 4 strongest influences and normalise.
            var pairs = w.filter { $0.value > 0.001 }.sorted { $0.value > $1.value }
            if pairs.isEmpty { pairs = [(.body, 1)] }
            if pairs.count > 4 { pairs = Array(pairs.prefix(4)) }
            let total = pairs.reduce(0) { $0 + $1.value }
            roles[v] = pairs[0].key
            for (i, pair) in pairs.enumerated() {
                jointIndices[v * 4 + i] = roleIndex[pair.key] ?? 0
                jointWeights[v * 4 + i] = pair.value / total
            }
        }

        // MARK: Skeleton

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
        for role in [RigRole.tail, .head, .armL, .armR] {
            makeBone(role, parent: bodyNode, parentPivot: bodyPivot)
        }
        if let headNode = bones[.head], let headPivot = pivots[.head] {
            for role in [RigRole.jaw, .eyeL, .eyeR, .browL, .browR] {
                makeBone(role, parent: headNode, parentPivot: headPivot)
            }
        }

        var restModel: [RigRole: simd_float4x4] = [:]
        for role in orderedRoles {
            guard let node = bones[role] else { continue }
            var m = matrix_identity_float4x4
            var current: SCNNode? = node
            while let n = current, n !== container {
                m = n.simdTransform * m
                current = n.parent
            }
            restModel[role] = m
        }

        // MARK: Geometry + skinner

        var sources = geometry.sources.filter {
            $0.semantic != .boneIndices && $0.semantic != .boneWeights
        }
        sources.append(SCNGeometrySource(
            data: jointIndices.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .boneIndices, vectorCount: count,
            usesFloatComponents: false, componentsPerVector: 4,
            bytesPerComponent: 1, dataOffset: 0, dataStride: 4))
        sources.append(SCNGeometrySource(
            data: jointWeights.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .boneWeights, vectorCount: count,
            usesFloatComponents: true, componentsPerVector: 4,
            bytesPerComponent: 4, dataOffset: 0, dataStride: 16))

        let rigged = SCNGeometry(sources: sources, elements: geometry.elements)
        rigged.name = geometry.name
        rigged.materials = geometry.materials

        let outMesh = SCNNode()
        outMesh.name = "DinoMesh"
        outMesh.geometry = rigged
        container.addChildNode(outMesh)

        var boneNodes: [SCNNode] = []
        var inverse: [NSValue] = []
        for role in activeRoles {
            guard let node = bones[role] else { continue }
            boneNodes.append(node)
            let ibm = (restModel[role] ?? matrix_identity_float4x4).inverse
            inverse.append(NSValue(scnMatrix4: ibm.scn))
        }
        if let weights = rigged.sources(for: .boneWeights).first,
           let indices = rigged.sources(for: .boneIndices).first {
            let skinner = SCNSkinner(baseGeometry: rigged,
                                     bones: boneNodes,
                                     boneInverseBindTransforms: inverse,
                                     boneWeights: weights,
                                     boneIndices: indices)
            skinner.skeleton = bodyNode
            skinner.baseGeometryBindTransform = SCNMatrix4Identity
            outMesh.skinner = skinner
        }

        // Rest normals and triangles, for CPU skinning and role colouring in tests / probes.
        var restNormals = [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: count)
        if let normalSource = geometry.sources(for: .normal).first {
            normalSource.data.withUnsafeBytes { ptr in
                let src = ptr.bindMemory(to: Float.self)
                let stride = normalSource.dataStride / 4
                let offset = normalSource.dataOffset / 4
                for i in 0..<count {
                    let base = i * stride + offset
                    restNormals[i] = SIMD3(src[base], src[base + 1], src[base + 2])
                }
            }
        }
        var triangles = [UInt32]()
        for element in geometry.elements {
            let n = element.primitiveCount * 3
            element.data.withUnsafeBytes { ptr in
                if element.bytesPerIndex == 4 {
                    let src = ptr.bindMemory(to: UInt32.self)
                    for i in 0..<n { triangles.append(src[i]) }
                } else {
                    let src = ptr.bindMemory(to: UInt16.self)
                    for i in 0..<n { triangles.append(UInt32(src[i])) }
                }
            }
        }

        return RegionRigResult(root: container, meshNode: outMesh, bones: bones,
                               restLocal: restLocal, restModel: restModel, pivots: pivots,
                               jointIndices: jointIndices, jointWeights: jointWeights,
                               vertexCount: count, warnings: warnings, vertexRoles: roles,
                               restPositions: rest, restNormals: restNormals,
                               triangleIndices: triangles)
    }
}
