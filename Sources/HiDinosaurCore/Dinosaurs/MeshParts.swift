import Foundation
import SceneKit
import simd

/// A connected component of the model mesh.
///
/// The Gobkit models are built from rigid, separate parts (head, jaw, eyes, horns, legs, …)
/// that are welded only inside a part. Because the shipped skin weights only reference the
/// body/tail/leg bones, HiDinosaur re-rigs the mesh at load time by assigning whole parts to
/// semantic bones. This type is the input of that classification.
public struct MeshPart {
    public let index: Int
    public let vertexIndices: [Int]
    public let min: SIMD3<Float>
    public let max: SIMD3<Float>
    /// Name of the glTF bone that owns every vertex of this part.
    public let originalOwner: String

    public var center: SIMD3<Float> { (min + max) / 2 }
    public var size: SIMD3<Float> { max - min }
    public var volume: Float { Swift.max(size.x, 0) * Swift.max(size.y, 0) * Swift.max(size.z, 0) }
    public var vertexCount: Int { vertexIndices.count }

    public func contains(_ p: SIMD3<Float>, margin: Float = 0) -> Bool {
        p.x >= min.x - margin && p.x <= max.x + margin &&
        p.y >= min.y - margin && p.y <= max.y + margin &&
        p.z >= min.z - margin && p.z <= max.z + margin
    }

    /// Fraction of this part's bounding box volume that overlaps `other`'s box.
    public func overlap(with other: MeshPart) -> Float {
        let lo = simd_max(min, other.min)
        let hi = simd_min(max, other.max)
        let s = hi - lo
        guard s.x > 0, s.y > 0, s.z > 0 else { return 0 }
        return (s.x * s.y * s.z) / Swift.max(volume, 1e-6)
    }
}

/// Result of analysing a loaded model's mesh.
public struct MeshAnalysis {
    public let parts: [MeshPart]
    /// Vertex positions in model space at rest (character space: +Y up, +Z forward).
    public let restPositions: [SIMD3<Float>]
    public let restNormals: [SIMD3<Float>]
    /// Maps the geometry's object space into model space (`jointWorld * inverseBind`).
    public let bindMatrix: simd_float4x4
    public let originalBoneNames: [String]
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

    public func part(_ index: Int) -> MeshPart { parts[index] }

    /// Vertex of `part` closest to `point` (used to derive joint pivots).
    public func closestVertex(of part: MeshPart, to point: SIMD3<Float>) -> SIMD3<Float> {
        var best = restPositions[part.vertexIndices[0]]
        var bestD = simd_distance(best, point)
        for i in part.vertexIndices.dropFirst() {
            let d = simd_distance(restPositions[i], point)
            if d < bestD { bestD = d; best = restPositions[i] }
        }
        return best
    }

    public func centroid(of part: MeshPart) -> SIMD3<Float> {
        var acc = SIMD3<Float>.zero
        for i in part.vertexIndices { acc += restPositions[i] }
        return acc / Float(max(part.vertexCount, 1))
    }

    public static func analyze(_ result: GLTFLoadResult) -> MeshAnalysis? {
        guard let skinned = result.skinned.first,
              let skinner = skinned.node.skinner,
              let geometry = skinned.node.geometry,
              let skinData = SkinnedMeshData(result: result) else { return nil }

        // Bind matrix: jointWorld * inverseBind at rest (identical for every joint).
        let boneWorld = skinner.bones.map { $0.composedWorldMatrix }
        let bindMatrix = boneWorld[0] * skinData.inverseBinds[0]

        var restPositions = [SIMD3<Float>](repeating: .zero, count: skinData.vertexCount)
        var restNormals = [SIMD3<Float>](repeating: .zero, count: skinData.vertexCount)
        let normalMatrix = simd_float3x3(
            SIMD3(bindMatrix.columns.0.x, bindMatrix.columns.0.y, bindMatrix.columns.0.z),
            SIMD3(bindMatrix.columns.1.x, bindMatrix.columns.1.y, bindMatrix.columns.1.z),
            SIMD3(bindMatrix.columns.2.x, bindMatrix.columns.2.y, bindMatrix.columns.2.z))
        for i in 0..<skinData.vertexCount {
            let p = bindMatrix * SIMD4<Float>(skinData.restPositions[i].x,
                                              skinData.restPositions[i].y,
                                              skinData.restPositions[i].z, 1)
            restPositions[i] = SIMD3(p.x, p.y, p.z)
            restNormals[i] = simd_normalize(normalMatrix * skinData.normals[i])
        }

        // Triangles
        var triangles = [UInt32]()
        for element in geometry.elements {
            let count = element.primitiveCount * 3
            element.data.withUnsafeBytes { ptr in
                if element.bytesPerIndex == 4 {
                    let src = ptr.bindMemory(to: UInt32.self)
                    for i in 0..<count { triangles.append(src[i]) }
                } else {
                    let src = ptr.bindMemory(to: UInt16.self)
                    for i in 0..<count { triangles.append(UInt32(src[i])) }
                }
            }
        }

        // Union-find over vertices
        var parent = (0..<skinData.vertexCount).map { $0 }
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        for t in stride(from: 0, to: triangles.count - 2, by: 3) {
            let a = find(Int(triangles[t]))
            let b = find(Int(triangles[t + 1]))
            let c = find(Int(triangles[t + 2]))
            parent[a] = b
            parent[find(c)] = b
        }
        var groups: [Int: [Int]] = [:]
        for i in 0..<skinData.vertexCount { groups[find(i), default: []].append(i) }

        let dominant = skinData.dominantBonePerVertex()
        var parts: [MeshPart] = []
        for (_, indices) in groups {
            var mn = restPositions[indices[0]]
            var mx = mn
            for i in indices {
                mn = simd_min(mn, restPositions[i])
                mx = simd_max(mx, restPositions[i])
            }
            let owner = skinData.boneNames[dominant[indices[0]]]
            parts.append(MeshPart(index: parts.count, vertexIndices: indices.sorted(),
                                  min: mn, max: mx, originalOwner: owner))
        }
        parts.sort { $0.volume > $1.volume }
        for (i, p) in parts.enumerated() {
            parts[i] = MeshPart(index: i, vertexIndices: p.vertexIndices, min: p.min, max: p.max,
                                originalOwner: p.originalOwner)
        }

        return MeshAnalysis(parts: parts, restPositions: restPositions, restNormals: restNormals,
                            bindMatrix: bindMatrix, originalBoneNames: skinData.boneNames,
                            triangleIndices: triangles)
    }
}
