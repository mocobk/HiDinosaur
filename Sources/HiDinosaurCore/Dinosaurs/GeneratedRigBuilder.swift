import Foundation
import SceneKit
import simd

/// Adopts the skeleton that ships inside a procedurally generated model.
///
/// Unlike the Gobkit and Mint models, a model from `tools/dino/gen_dino.py` already has the
/// exact skeleton it needs — including the eyelid bones — so there is nothing to rebuild.
/// This reads the bone nodes by name and records their rest transforms; posing then works
/// through the same `DinosaurRig.apply` path as the other rigs.
public enum GeneratedRigBuilder {

    public static func build(loaded: GLTFLoadResult) throws -> RegionRigResult {
        var bones: [RigRole: SCNNode] = [:]
        var restLocal: [RigRole: simd_float4x4] = [:]
        var restModel: [RigRole: simd_float4x4] = [:]
        var pivots: [RigRole: SIMD3<Float>] = [:]
        var warnings: [String] = []

        for node in loaded.nodes {
            guard let name = node.name, node.geometry == nil,
                  let role = RigRole(rawValue: name) else { continue }
            bones[role] = node
            restLocal[role] = node.simdTransform
            // Rest transform in model space: compose the chain up to (but not including) the
            // loader's container.
            var m = node.simdTransform
            var current = node.parent
            while let n = current, n !== loaded.root {
                m = n.simdTransform * m
                current = n.parent
            }
            restModel[role] = m
            pivots[role] = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }

        guard bones[.body] != nil else { throw RegionRigError.noBody }
        for required in [RigRole.head, .jaw, .eyeL, .eyeR] where bones[required] == nil {
            warnings.append("模型缺少 \(required.rawValue) 骨骼")
        }

        // Collect every skinned mesh, in model space, so verification tools can read the
        // geometry the same way they do for the rebuilt rigs.
        var restPositions: [SIMD3<Float>] = []
        var restNormals: [SIMD3<Float>] = []
        var triangles: [UInt32] = []
        var vertexRoles: [RigRole] = []
        var jointIndices: [UInt8] = []
        var jointWeights: [Float] = []

        // Bone node → role index, in the order the skinner's bone array uses.
        let skinnerBones = loaded.skinned.first?.node.skinner?.bones ?? []
        var boneIndex: [ObjectIdentifier: UInt8] = [:]
        for (i, b) in skinnerBones.enumerated() { boneIndex[ObjectIdentifier(b)] = UInt8(i) }
        var indexRole: [RigRole] = []
        for b in skinnerBones {
            indexRole.append(b.name.flatMap(RigRole.init(rawValue:)) ?? .body)
        }

        for (meshEntry, _) in loaded.skinned {
            let skinned = meshEntry
            guard let geometry = skinned.geometry,
                  let vertexSource = geometry.sources(for: .vertex).first else { continue }
            let world = skinned.composedWorldMatrix
            let count = vertexSource.vectorCount
            let normalSource = geometry.sources(for: .normal).first
            let weightSource = geometry.sources(for: .boneWeights).first
            let indexSource = geometry.sources(for: .boneIndices).first

            for v in 0..<count {
                var p = SIMD3<Float>.zero
                vertexSource.data.withUnsafeBytes { ptr in
                    let src = ptr.bindMemory(to: Float.self)
                    let base = v * (vertexSource.dataStride / 4) + vertexSource.dataOffset / 4
                    p = SIMD3(src[base], src[base + 1], src[base + 2])
                }
                let wp = world * SIMD4<Float>(p.x, p.y, p.z, 1)
                restPositions.append(SIMD3(wp.x, wp.y, wp.z))

                var n = SIMD3<Float>(0, 1, 0)
                if let normalSource {
                    normalSource.data.withUnsafeBytes { ptr in
                        let src = ptr.bindMemory(to: Float.self)
                        let base = v * (normalSource.dataStride / 4) + normalSource.dataOffset / 4
                        n = SIMD3(src[base], src[base + 1], src[base + 2])
                    }
                }
                restNormals.append(simd_normalize(n))

                // Dominant influence → the role used for verification colouring.
                var bestRole = RigRole.body
                var bestWeight: Float = -1
                var indices = [UInt8](repeating: 0, count: 4)
                var weights = [Float](repeating: 0, count: 4)
                if let weightSource, let indexSource {
                    weightSource.data.withUnsafeBytes { wptr in
                        let wsrc = wptr.bindMemory(to: Float.self)
                        indexSource.data.withUnsafeBytes { iptr in
                            let isrc = iptr.bindMemory(to: UInt8.self)
                            for k in 0..<4 {
                                let w = wsrc[v * 4 + k]
                                let idx = isrc[v * 4 + k]
                                weights[k] = w
                                indices[k] = idx
                                if w > bestWeight, Int(idx) < indexRole.count {
                                    bestWeight = w
                                    bestRole = indexRole[Int(idx)]
                                }
                            }
                        }
                    }
                }
                vertexRoles.append(bestRole)
                jointIndices.append(contentsOf: indices)
                jointWeights.append(contentsOf: weights)
            }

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
        }

        // The meshes stay exactly where the loader put them; `root` is the loader container
        // and `meshNode` is the first skinned mesh (used only for visibility toggles).
        return RegionRigResult(root: loaded.root,
                               meshNode: loaded.skinned.first?.node ?? loaded.root,
                               bones: bones, restLocal: restLocal, restModel: restModel,
                               pivots: pivots,
                               jointIndices: jointIndices, jointWeights: jointWeights,
                               vertexCount: restPositions.count, warnings: warnings,
                               vertexRoles: vertexRoles, restPositions: restPositions,
                               restNormals: restNormals, triangleIndices: triangles)
    }
}
