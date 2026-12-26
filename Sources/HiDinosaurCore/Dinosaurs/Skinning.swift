import Foundation
import SceneKit
import simd

/// CPU-side copy of a skinned mesh, used for verification (tests, probe tool) and as an
/// independent reference for the GPU skinning that SceneKit performs.
public struct SkinnedMeshData {
    public let restPositions: [SIMD3<Float>]
    public let normals: [SIMD3<Float>]
    public let joints: [SIMD4<UInt16>]
    public let weights: [SIMD4<Float>]
    public let boneNames: [String]
    public let inverseBinds: [simd_float4x4]
    /// Transform that maps the geometry's object space into the space the inverse bind
    /// matrices were authored in (glTF mesh node transform at bind time).
    public let bindTransform: simd_float4x4

    public var vertexCount: Int { restPositions.count }

    public init(restPositions: [SIMD3<Float>],
                normals: [SIMD3<Float>],
                joints: [SIMD4<UInt16>],
                weights: [SIMD4<Float>],
                boneNames: [String],
                inverseBinds: [simd_float4x4],
                bindTransform: simd_float4x4 = matrix_identity_float4x4) {
        self.restPositions = restPositions
        self.normals = normals
        self.joints = joints
        self.weights = weights
        self.boneNames = boneNames
        self.inverseBinds = inverseBinds
        self.bindTransform = bindTransform
    }

    /// Extracts skinning data from a loaded glTF result.
    public init?(result: GLTFLoadResult) {
        guard let skinned = result.skinned.first,
              let skinner = skinned.node.skinner,
              let geometry = skinned.node.geometry else { return nil }
        let doc = result.document
        let skin = doc.skins[skinned.skin]

        guard let vertexSource = geometry.sources(for: .vertex).first,
              let jointSource = geometry.sources(for: .boneIndices).first,
              let weightSource = geometry.sources(for: .boneWeights).first else { return nil }

        let count = vertexSource.vectorCount
        var positions = [SIMD3<Float>](repeating: .zero, count: count)
        var normals = [SIMD3<Float>](repeating: .zero, count: count)
        var joints = [SIMD4<UInt16>](repeating: .zero, count: count)
        var weights = [SIMD4<Float>](repeating: .zero, count: count)

        vertexSource.data.withUnsafeBytes { ptr in
            let floats = ptr.bindMemory(to: Float.self)
            for i in 0..<count {
                positions[i] = SIMD3(floats[i * 3], floats[i * 3 + 1], floats[i * 3 + 2])
            }
        }
        if let normalSource = geometry.sources(for: .normal).first {
            normalSource.data.withUnsafeBytes { ptr in
                let floats = ptr.bindMemory(to: Float.self)
                for i in 0..<min(count, normalSource.vectorCount) {
                    normals[i] = SIMD3(floats[i * 3], floats[i * 3 + 1], floats[i * 3 + 2])
                }
            }
        }
        let bpc = jointSource.bytesPerComponent
        jointSource.data.withUnsafeBytes { ptr in
            if bpc == 1 {
                let bytes = ptr.bindMemory(to: UInt8.self)
                for i in 0..<count {
                    joints[i] = SIMD4(UInt16(bytes[i * 4]), UInt16(bytes[i * 4 + 1]),
                                      UInt16(bytes[i * 4 + 2]), UInt16(bytes[i * 4 + 3]))
                }
            } else {
                let shorts = ptr.bindMemory(to: UInt16.self)
                for i in 0..<count {
                    joints[i] = SIMD4(shorts[i * 4], shorts[i * 4 + 1],
                                      shorts[i * 4 + 2], shorts[i * 4 + 3])
                }
            }
        }
        weightSource.data.withUnsafeBytes { ptr in
            let floats = ptr.bindMemory(to: Float.self)
            for i in 0..<count {
                weights[i] = SIMD4(floats[i * 4], floats[i * 4 + 1], floats[i * 4 + 2], floats[i * 4 + 3])
            }
        }

        var boneNames: [String] = []
        var inverseBinds: [simd_float4x4] = []
        let ibms = skinner.boneInverseBindTransforms ?? []
        for (i, bone) in skinner.bones.enumerated() {
            boneNames.append(bone.name ?? "bone\(i)")
            if i < ibms.count {
                inverseBinds.append(ibms[i].scnMatrix4Value.simd)
            } else {
                inverseBinds.append(matrix_identity_float4x4)
            }
        }
        guard !boneNames.isEmpty else { return nil }
        _ = skin
        self.init(restPositions: positions, normals: normals, joints: joints, weights: weights,
                  boneNames: boneNames, inverseBinds: inverseBinds,
                  bindTransform: skinner.baseGeometryBindTransform.simd)
    }

    /// Linear blend skinning in world space.
    public func skinnedPositions(boneWorld: [simd_float4x4]) -> [SIMD3<Float>] {
        var matrices = [simd_float4x4](repeating: matrix_identity_float4x4, count: boneNames.count)
        for i in 0..<matrices.count {
            let world = i < boneWorld.count ? boneWorld[i] : matrix_identity_float4x4
            matrices[i] = world * inverseBinds[i] * bindTransform
        }
        var out = [SIMD3<Float>](repeating: .zero, count: vertexCount)
        for i in 0..<vertexCount {
            let j = joints[i]
            let w = weights[i]
            let p = SIMD4<Float>(restPositions[i].x, restPositions[i].y, restPositions[i].z, 1)
            var acc = SIMD4<Float>.zero
            acc += matrices[Int(j.x)] * p * w.x
            acc += matrices[Int(j.y)] * p * w.y
            acc += matrices[Int(j.z)] * p * w.z
            acc += matrices[Int(j.w)] * p * w.w
            out[i] = SIMD3(acc.x, acc.y, acc.z)
        }
        return out
    }

    /// Index of the bone with the largest weight for each vertex.
    public func dominantBonePerVertex() -> [Int] {
        (0..<vertexCount).map { i in
            let w = weights[i]
            let j = joints[i]
            var best = 0
            var bestW = w.x
            if w.y > bestW { bestW = w.y; best = 1 }
            if w.z > bestW { bestW = w.z; best = 2 }
            if w.w > bestW { bestW = w.w; best = 3 }
            return Int(j[best])
        }
    }

    public func vertices(dominatedBy bone: Int) -> [Int] {
        let dom = dominantBonePerVertex()
        return (0..<vertexCount).filter { dom[$0] == bone }
    }

    public func boundingBox(positions: [SIMD3<Float>]) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let first = positions.first else { return (.zero, .zero) }
        var mn = first, mx = first
        for p in positions.dropFirst() {
            mn = SIMD3(min(mn.x, p.x), min(mn.y, p.y), min(mn.z, p.z))
            mx = SIMD3(max(mx.x, p.x), max(mx.y, p.y), max(mx.z, p.z))
        }
        return (mn, mx)
    }
}

public extension SCNMatrix4 {
    var simd: simd_float4x4 {
        simd_float4x4(
            SIMD4<Float>(Float(m11), Float(m12), Float(m13), Float(m14)),
            SIMD4<Float>(Float(m21), Float(m22), Float(m23), Float(m24)),
            SIMD4<Float>(Float(m31), Float(m32), Float(m33), Float(m34)),
            SIMD4<Float>(Float(m41), Float(m42), Float(m43), Float(m44))
        )
    }
}

public extension simd_float4x4 {
    var scn: SCNMatrix4 {
        var m = SCNMatrix4()
        m.m11 = SCNFloat(columns.0.x); m.m12 = SCNFloat(columns.0.y)
        m.m13 = SCNFloat(columns.0.z); m.m14 = SCNFloat(columns.0.w)
        m.m21 = SCNFloat(columns.1.x); m.m22 = SCNFloat(columns.1.y)
        m.m23 = SCNFloat(columns.1.z); m.m24 = SCNFloat(columns.1.w)
        m.m31 = SCNFloat(columns.2.x); m.m32 = SCNFloat(columns.2.y)
        m.m33 = SCNFloat(columns.2.z); m.m34 = SCNFloat(columns.2.w)
        m.m41 = SCNFloat(columns.3.x); m.m42 = SCNFloat(columns.3.y)
        m.m43 = SCNFloat(columns.3.z); m.m44 = SCNFloat(columns.3.w)
        return m
    }
}
