import Foundation
#if os(macOS)
import AppKit
#endif
import SceneKit
import simd

// MARK: - Errors

public enum GLTFError: LocalizedError, Equatable {
    case invalidHeader
    case unsupportedVersion(Int)
    case missingChunk(String)
    case malformedJSON(String)
    case badReference(String)
    case unsupportedFeature(String)
    case dataInconsistent(String)

    public var errorDescription: String? {
        switch self {
        case .invalidHeader: return "文件不是有效的 glTF 二进制（.glb）"
        case .unsupportedVersion(let v): return "不支持的 glTF 版本 \(v)"
        case .missingChunk(let n): return "缺少 glTF 数据块：\(n)"
        case .malformedJSON(let m): return "glTF JSON 解析失败：\(m)"
        case .badReference(let m): return "glTF 引用越界：\(m)"
        case .unsupportedFeature(let m): return "不支持的 glTF 特性：\(m)"
        case .dataInconsistent(let m): return "glTF 数据不一致：\(m)"
        }
    }
}

// MARK: - Parsed document

public struct GLTFAccessor {
    public let bufferView: Int?
    public let byteOffset: Int
    public let componentType: Int
    public let count: Int
    public let type: String
    public let normalized: Bool
    public let min: [Float]?
    public let max: [Float]?

    public var componentCount: Int {
        switch type {
        case "SCALAR": return 1
        case "VEC2": return 2
        case "VEC3": return 3
        case "VEC4": return 4
        case "MAT2": return 4
        case "MAT3": return 9
        case "MAT4": return 16
        default: return 0
        }
    }

    public var bytesPerComponent: Int {
        switch componentType {
        case 5120, 5121: return 1
        case 5122, 5123: return 2
        case 5125, 5126: return 4
        default: return 0
        }
    }
}

public struct GLTFBufferView {
    public let buffer: Int
    public let byteOffset: Int
    public let byteLength: Int
    public let byteStride: Int?
}

public struct GLTFPrimitive {
    public let attributes: [String: Int]
    public let indices: Int?
    public let material: Int?
    public let mode: Int
}

public struct GLTFMesh {
    public let name: String?
    public let primitives: [GLTFPrimitive]
}

public struct GLTFMaterial {
    public let name: String?
    public let baseColorFactor: [Float]
    public let baseColorTexture: Int?
    public let metallicFactor: Float
    public let roughnessFactor: Float
    /// glTF `metallicRoughnessTexture`: G = roughness, B = metalness (may be packed with AO).
    public let metallicRoughnessTexture: Int?
    /// glTF `normalTexture` (tangent-space normal map).
    public let normalTexture: Int?
    public let normalScale: Float
    /// glTF `occlusionTexture` (R = ambient occlusion).
    public let occlusionTexture: Int?
    public let unlit: Bool
    public let doubleSided: Bool
    public let alphaMode: String
}

public struct GLTFImage {
    public let bufferView: Int?
    public let mimeType: String?
    public let uri: String?
}

public struct GLTFNode {
    public let name: String?
    public let children: [Int]
    public let translation: [Float]?
    public let rotation: [Float]?
    public let scale: [Float]?
    public let matrix: [Float]?
    public let mesh: Int?
    public let skin: Int?
}

public struct GLTFSkin {
    public let name: String?
    public let joints: [Int]
    public let inverseBindMatrices: Int?
    public let skeleton: Int?
}

public struct GLTFDocument {
    public let accessors: [GLTFAccessor]
    public let bufferViews: [GLTFBufferView]
    public let meshes: [GLTFMesh]
    public let materials: [GLTFMaterial]
    public let images: [GLTFImage]
    public let textures: [[String: Any]]
    public let nodes: [GLTFNode]
    public let skins: [GLTFSkin]
    public let sceneRoots: [Int]
    /// `extras` of the active scene. The procedural generator uses it to carry rig metadata
    /// (eyelid close angles, jaw range) so the runtime does not hardcode it.
    public let sceneExtras: [String: Any]
    public let binary: Data
    public let generator: String?
    public let copyright: String?
}

// MARK: - Parser

enum GLTFParser {
    static func parse(data: Data) throws -> GLTFDocument {
        guard data.count >= 12 else { throw GLTFError.invalidHeader }
        let magic = data.readUInt32LE(at: 0)
        guard magic == 0x46546C67 else { throw GLTFError.invalidHeader } // "glTF"
        let version = Int(data.readUInt32LE(at: 4))
        guard version == 2 else { throw GLTFError.unsupportedVersion(version) }

        var offset = 12
        var jsonChunk: Data?
        var binChunk: Data?
        while offset + 8 <= data.count {
            let length = Int(data.readUInt32LE(at: offset))
            let type = data.readUInt32LE(at: offset + 4)
            let start = offset + 8
            guard start + length <= data.count else { throw GLTFError.dataInconsistent("chunk 越界") }
            let payload = data.subdata(in: start..<(start + length))
            if type == 0x4E4F534A { jsonChunk = payload }       // "JSON"
            else if type == 0x004E4942 { binChunk = payload }   // "BIN\0"
            offset = start + length
        }
        guard let jsonChunk else { throw GLTFError.missingChunk("JSON") }

        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: jsonChunk, options: [])
        } catch {
            throw GLTFError.malformedJSON(error.localizedDescription)
        }
        guard let json = raw as? [String: Any] else { throw GLTFError.malformedJSON("根节点不是对象") }

        func arr(_ key: String) -> [[String: Any]] { (json[key] as? [[String: Any]]) ?? [] }

        let accessors: [GLTFAccessor] = try arr("accessors").map { a in
            guard let componentType = a["componentType"] as? Int,
                  let count = a["count"] as? Int,
                  let type = a["type"] as? String else {
                throw GLTFError.malformedJSON("accessor 缺少必需字段")
            }
            return GLTFAccessor(
                bufferView: a["bufferView"] as? Int,
                byteOffset: (a["byteOffset"] as? Int) ?? 0,
                componentType: componentType,
                count: count,
                type: type,
                normalized: (a["normalized"] as? Bool) ?? false,
                min: (a["min"] as? [NSNumber])?.map { $0.floatValue },
                max: (a["max"] as? [NSNumber])?.map { $0.floatValue }
            )
        }

        let bufferViews: [GLTFBufferView] = try arr("bufferViews").map { bv in
            guard let buffer = bv["buffer"] as? Int,
                  let byteLength = bv["byteLength"] as? Int else {
                throw GLTFError.malformedJSON("bufferView 缺少必需字段")
            }
            return GLTFBufferView(
                buffer: buffer,
                byteOffset: (bv["byteOffset"] as? Int) ?? 0,
                byteLength: byteLength,
                byteStride: bv["byteStride"] as? Int
            )
        }

        let meshes: [GLTFMesh] = try arr("meshes").map { m in
            let prims = try ((m["primitives"] as? [[String: Any]]) ?? []).map { p -> GLTFPrimitive in
                guard let attributes = p["attributes"] as? [String: Any] else {
                    throw GLTFError.malformedJSON("primitive 缺少 attributes")
                }
                var attrs: [String: Int] = [:]
                for (k, v) in attributes {
                    if let i = v as? Int { attrs[k] = i }
                }
                return GLTFPrimitive(
                    attributes: attrs,
                    indices: p["indices"] as? Int,
                    material: p["material"] as? Int,
                    mode: (p["mode"] as? Int) ?? 4
                )
            }
            return GLTFMesh(name: m["name"] as? String, primitives: prims)
        }

        let materials: [GLTFMaterial] = arr("materials").map { m in
            let pbr = (m["pbrMetallicRoughness"] as? [String: Any]) ?? [:]
            let tex = (pbr["baseColorTexture"] as? [String: Any])?["index"] as? Int
            let mrTex = (pbr["metallicRoughnessTexture"] as? [String: Any])?["index"] as? Int
            let normalTex = (m["normalTexture"] as? [String: Any])?["index"] as? Int
            let normalScale = ((m["normalTexture"] as? [String: Any])?["scale"] as? NSNumber)?.floatValue ?? 1
            let occlusionTex = (m["occlusionTexture"] as? [String: Any])?["index"] as? Int
            let factor = (pbr["baseColorFactor"] as? [NSNumber])?.map { $0.floatValue } ?? [1, 1, 1, 1]
            let extensions = (m["extensions"] as? [String: Any]) ?? [:]
            return GLTFMaterial(
                name: m["name"] as? String,
                baseColorFactor: factor.count == 4 ? factor : [1, 1, 1, 1],
                baseColorTexture: tex,
                metallicFactor: (pbr["metallicFactor"] as? NSNumber)?.floatValue ?? 1,
                roughnessFactor: (pbr["roughnessFactor"] as? NSNumber)?.floatValue ?? 1,
                metallicRoughnessTexture: mrTex,
                normalTexture: normalTex,
                normalScale: normalScale,
                occlusionTexture: occlusionTex,
                unlit: extensions["KHR_materials_unlit"] != nil,
                doubleSided: (m["doubleSided"] as? Bool) ?? false,
                alphaMode: (m["alphaMode"] as? String) ?? "OPAQUE"
            )
        }

        let images: [GLTFImage] = arr("images").map { i in
            GLTFImage(bufferView: i["bufferView"] as? Int,
                      mimeType: i["mimeType"] as? String,
                      uri: i["uri"] as? String)
        }

        let nodes: [GLTFNode] = try arr("nodes").map { n in
            guard let name = n["name"] as? String else {
                throw GLTFError.malformedJSON("node 缺少 name")
            }
            return GLTFNode(
                name: name,
                children: (n["children"] as? [Int]) ?? [],
                translation: (n["translation"] as? [NSNumber])?.map { $0.floatValue },
                rotation: (n["rotation"] as? [NSNumber])?.map { $0.floatValue },
                scale: (n["scale"] as? [NSNumber])?.map { $0.floatValue },
                matrix: (n["matrix"] as? [NSNumber])?.map { $0.floatValue },
                mesh: n["mesh"] as? Int,
                skin: n["skin"] as? Int
            )
        }

        let skins: [GLTFSkin] = try arr("skins").map { s in
            guard let joints = s["joints"] as? [Int] else {
                throw GLTFError.malformedJSON("skin 缺少 joints")
            }
            return GLTFSkin(name: s["name"] as? String,
                            joints: joints,
                            inverseBindMatrices: s["inverseBindMatrices"] as? Int,
                            skeleton: s["skeleton"] as? Int)
        }

        var sceneRoots: [Int] = []
        var sceneExtras: [String: Any] = [:]
        if let scenes = json["scenes"] as? [[String: Any]], !scenes.isEmpty {
            let idx = (json["scene"] as? Int) ?? 0
            if idx < scenes.count {
                sceneRoots = (scenes[idx]["nodes"] as? [Int]) ?? []
                sceneExtras = (scenes[idx]["extras"] as? [String: Any]) ?? [:]
            }
        }
        if sceneRoots.isEmpty {
            sceneRoots = nodes.indices.filter { i in
                !nodes.contains { $0.children.contains(i) }
            }
        }

        let asset = (json["asset"] as? [String: Any]) ?? [:]
        return GLTFDocument(
            accessors: accessors,
            bufferViews: bufferViews,
            meshes: meshes,
            materials: materials,
            images: images,
            textures: arr("textures"),
            nodes: nodes,
            skins: skins,
            sceneRoots: sceneRoots,
            sceneExtras: sceneExtras,
            binary: binChunk ?? Data(),
            generator: asset["generator"] as? String,
            copyright: asset["copyright"] as? String
        )
    }
}

// MARK: - Raw data access

extension GLTFDocument {
    /// Returns tightly packed raw bytes for an accessor (de-interleaving if a byteStride is set).
    func rawData(accessor index: Int) throws -> (data: Data, accessor: GLTFAccessor) {
        guard index >= 0, index < accessors.count else {
            throw GLTFError.badReference("accessor \(index)")
        }
        let acc = accessors[index]
        guard let bvIndex = acc.bufferView else {
            throw GLTFError.dataInconsistent("accessor \(index) 无 bufferView（稀疏访问器不支持）")
        }
        guard bvIndex < bufferViews.count else { throw GLTFError.badReference("bufferView \(bvIndex)") }
        let bv = bufferViews[bvIndex]
        let comps = acc.componentCount
        let bpc = acc.bytesPerComponent
        guard comps > 0, bpc > 0 else {
            throw GLTFError.unsupportedFeature("accessor 类型 \(acc.type)/\(acc.componentType)")
        }
        let elementSize = comps * bpc
        let stride = bv.byteStride ?? elementSize
        let base = bv.byteOffset + acc.byteOffset
        let needed = base + stride * (acc.count - 1) + elementSize
        guard needed <= binary.count else {
            throw GLTFError.dataInconsistent("accessor \(index) 超出缓冲区范围")
        }
        if stride == elementSize {
            return (binary.subdata(in: base..<(base + elementSize * acc.count)), acc)
        }
        var out = Data(capacity: elementSize * acc.count)
        for i in 0..<acc.count {
            let start = base + stride * i
            out.append(binary.subdata(in: start..<(start + elementSize)))
        }
        return (out, acc)
    }

    func floats(accessor index: Int) throws -> [Float] {
        let (data, acc) = try rawData(accessor: index)
        let comps = acc.componentCount
        var out = [Float](repeating: 0, count: acc.count * comps)
        try data.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
            switch acc.componentType {
            case 5126:
                let src = ptr.bindMemory(to: Float.self)
                for i in 0..<out.count { out[i] = src[i] }
            case 5121:
                let src = ptr.bindMemory(to: UInt8.self)
                let scale: Float = acc.normalized ? 1.0 / 255.0 : 1.0
                for i in 0..<out.count { out[i] = Float(src[i]) * scale }
            case 5123:
                let src = ptr.bindMemory(to: UInt16.self)
                let scale: Float = acc.normalized ? 1.0 / 65535.0 : 1.0
                for i in 0..<out.count { out[i] = Float(src[i]) * scale }
            case 5120:
                let src = ptr.bindMemory(to: Int8.self)
                let scale: Float = acc.normalized ? 1.0 / 127.0 : 1.0
                for i in 0..<out.count { out[i] = Float(src[i]) * scale }
            case 5122:
                let src = ptr.bindMemory(to: Int16.self)
                let scale: Float = acc.normalized ? 1.0 / 32767.0 : 1.0
                for i in 0..<out.count { out[i] = Float(src[i]) * scale }
            case 5125:
                let src = ptr.bindMemory(to: UInt32.self)
                for i in 0..<out.count { out[i] = Float(src[i]) }
            default:
                throw GLTFError.unsupportedFeature("componentType \(acc.componentType)")
            }
        }
        return out
    }

    func indices(accessor index: Int) throws -> (data: Data, bytesPerIndex: Int, count: Int) {
        let (data, acc) = try rawData(accessor: index)
        switch acc.componentType {
        case 5125: return (data, 4, acc.count)
        case 5123: return (data, 2, acc.count)
        case 5121:
            var widened = Data(capacity: acc.count * 4)
            data.withUnsafeBytes { ptr in
                let src = ptr.bindMemory(to: UInt8.self)
                for i in 0..<acc.count {
                    var v = UInt32(src[i])
                    withUnsafeBytes(of: &v) { widened.append(contentsOf: $0) }
                }
            }
            return (widened, 4, acc.count)
        default:
            throw GLTFError.unsupportedFeature("索引 componentType \(acc.componentType)")
        }
    }
}

private extension Data {
    func readUInt32LE(at offset: Int) -> UInt32 {
        let b = subdata(in: offset..<(offset + 4))
        return b.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian }
    }
}

// MARK: - Loader result

public struct GLTFLoadResult {
    /// Container node holding the glTF scene roots.
    public let root: SCNNode
    /// SceneKit nodes, index-aligned with glTF node indices.
    public let nodes: [SCNNode]
    /// Skinned mesh nodes paired with their skin index.
    public let skinned: [(node: SCNNode, skin: Int)]
    public let document: GLTFDocument

    public func node(named name: String) -> SCNNode? {
        nodes.first { $0.name == name }
    }
}

// MARK: - Loader

public enum GLTFLoader {
    /// Loads a binary glTF 2.0 file into a SceneKit node hierarchy.
    ///
    /// Scope: geometry, materials (base colour / unlit), node hierarchy and skins.
    /// Animations are intentionally ignored — HiDinosaur drives every bone procedurally.
    public static func load(contentsOf url: URL) throws -> GLTFLoadResult {
        try load(data: try Data(contentsOf: url))
    }

    public static func load(data: Data) throws -> GLTFLoadResult {
        let doc = try GLTFParser.parse(data: data)
        let container = SCNNode()
        container.name = "GLTFRoot"

        // 1. Create nodes with local transforms.
        var scnNodes: [SCNNode] = []
        scnNodes.reserveCapacity(doc.nodes.count)
        for (i, n) in doc.nodes.enumerated() {
            let node = SCNNode()
            node.name = n.name ?? "node\(i)"
            node.transform = localTransform(for: n)
            scnNodes.append(node)
        }

        // 2. Wire hierarchy.
        for (i, n) in doc.nodes.enumerated() {
            for c in n.children {
                guard c >= 0, c < scnNodes.count else { throw GLTFError.badReference("node child \(c)") }
                scnNodes[i].addChildNode(scnNodes[c])
            }
        }
        for r in doc.sceneRoots {
            guard r >= 0, r < scnNodes.count else { throw GLTFError.badReference("scene root \(r)") }
            container.addChildNode(scnNodes[r])
        }

        // 3. Geometry + materials.
        var imageCache: [Int: Any] = [:]
        for (i, n) in doc.nodes.enumerated() {
            guard let meshIndex = n.mesh, meshIndex < doc.meshes.count else { continue }
            let mesh = doc.meshes[meshIndex]
            let geometry = try buildGeometry(mesh: mesh, doc: doc, imageCache: &imageCache)
            let node = scnNodes[i]
            if n.skin != nil {
                // Skinned meshes ignore their own node transform per glTF spec.
                // Geometry stays on this node; the skinner is attached below.
                node.geometry = geometry
            } else if mesh.primitives.count > 1 {
                node.geometry = geometry
            } else {
                node.geometry = geometry
            }
        }

        // 4. Skins.
        var skinned: [(node: SCNNode, skin: Int)] = []
        for (i, n) in doc.nodes.enumerated() {
            guard let skinIndex = n.skin, skinIndex < doc.skins.count else { continue }
            let skin = doc.skins[skinIndex]
            var bones: [SCNNode] = []
            for j in skin.joints {
                guard j >= 0, j < scnNodes.count else { throw GLTFError.badReference("skin joint \(j)") }
                bones.append(scnNodes[j])
            }
            var inverse: [NSValue] = []
            if let ibmIndex = skin.inverseBindMatrices {
                let m = try doc.floats(accessor: ibmIndex)
                guard m.count == bones.count * 16 else {
                    throw GLTFError.dataInconsistent("inverseBindMatrices 数量与 joints 不匹配")
                }
                for b in 0..<bones.count {
                    let o = b * 16
                    var mat = SCNMatrix4()
                    mat.m11 = SCNFloat(m[o + 0]);  mat.m12 = SCNFloat(m[o + 1])
                    mat.m13 = SCNFloat(m[o + 2]);  mat.m14 = SCNFloat(m[o + 3])
                    mat.m21 = SCNFloat(m[o + 4]);  mat.m22 = SCNFloat(m[o + 5])
                    mat.m23 = SCNFloat(m[o + 6]);  mat.m24 = SCNFloat(m[o + 7])
                    mat.m31 = SCNFloat(m[o + 8]);  mat.m32 = SCNFloat(m[o + 9])
                    mat.m33 = SCNFloat(m[o + 10]); mat.m34 = SCNFloat(m[o + 11])
                    mat.m41 = SCNFloat(m[o + 12]); mat.m42 = SCNFloat(m[o + 13])
                    mat.m43 = SCNFloat(m[o + 14]); mat.m44 = SCNFloat(m[o + 15])
                    inverse.append(NSValue(scnMatrix4: mat))
                }
            } else {
                for _ in bones { inverse.append(NSValue(scnMatrix4: SCNMatrix4Identity)) }
            }

            let meshNode = scnNodes[i]
            let skeletonNode: SCNNode? = {
                if let s = skin.skeleton, s >= 0, s < scnNodes.count { return scnNodes[s] }
                return bones.first
            }()

            // Per glTF, a skinned mesh's own node transform is ignored by the skinning maths —
            // the exported inverse bind matrices already contain the mesh's bind transform
            // (verified numerically: jointWorld * IBM is identical for every joint). The mesh
            // node is therefore re-parented next to the skeleton root with an identity
            // transform, and `baseGeometryBindTransform` stays identity.
            let meshParent = skeletonNode?.parent ?? container
            meshNode.removeFromParentNode()
            meshNode.transform = SCNMatrix4Identity
            meshParent.addChildNode(meshNode)

            if let geometry = meshNode.geometry,
               let weights = geometry.sources(for: .boneWeights).first,
               let indices = geometry.sources(for: .boneIndices).first {
                let skinner = SCNSkinner(baseGeometry: geometry,
                                         bones: bones,
                                         boneInverseBindTransforms: inverse,
                                         boneWeights: weights,
                                         boneIndices: indices)
                skinner.skeleton = skeletonNode
                skinner.baseGeometryBindTransform = SCNMatrix4Identity
                meshNode.skinner = skinner
            }
            skinned.append((meshNode, skinIndex))
        }

        return GLTFLoadResult(root: container, nodes: scnNodes, skinned: skinned, document: doc)
    }

    // MARK: - Helpers

    private static func localTransform(for node: GLTFNode) -> SCNMatrix4 {
        if let m = node.matrix, m.count == 16 {
            var mat = SCNMatrix4()
            mat.m11 = SCNFloat(m[0]);  mat.m12 = SCNFloat(m[1]);  mat.m13 = SCNFloat(m[2]);  mat.m14 = SCNFloat(m[3])
            mat.m21 = SCNFloat(m[4]);  mat.m22 = SCNFloat(m[5]);  mat.m23 = SCNFloat(m[6]);  mat.m24 = SCNFloat(m[7])
            mat.m31 = SCNFloat(m[8]);  mat.m32 = SCNFloat(m[9]);  mat.m33 = SCNFloat(m[10]); mat.m34 = SCNFloat(m[11])
            mat.m41 = SCNFloat(m[12]); mat.m42 = SCNFloat(m[13]); mat.m43 = SCNFloat(m[14]); mat.m44 = SCNFloat(m[15])
            return mat
        }
        let t = node.translation ?? [0, 0, 0]
        let r = node.rotation ?? [0, 0, 0, 1]
        let s = node.scale ?? [1, 1, 1]
        let translation = SCNMatrix4MakeTranslation(SCNFloat(t[0]), SCNFloat(t[1]), SCNFloat(t[2]))
        let rotation = rotationMatrix(x: r[0], y: r[1], z: r[2], w: r[3])
        let scale = SCNMatrix4MakeScale(SCNFloat(s[0]), SCNFloat(s[1]), SCNFloat(s[2]))
        return SCNMatrix4Mult(SCNMatrix4Mult(translation, rotation), scale)
    }

    /// Quaternion (x, y, z, w) → rotation matrix. SCNMatrix4 stores columns, so the
    /// mathematical R[row][col] entries land on m<col+1><row+1>.
    static func rotationMatrix(x: Float, y: Float, z: Float, w: Float) -> SCNMatrix4 {
        let n = (x * x + y * y + z * z + w * w).squareRoot()
        guard n > 1e-8 else { return SCNMatrix4Identity }
        let qx = x / n, qy = y / n, qz = z / n, qw = w / n
        var m = SCNMatrix4Identity
        m.m11 = SCNFloat(1 - 2 * (qy * qy + qz * qz))
        m.m12 = SCNFloat(2 * (qx * qy + qz * qw))
        m.m13 = SCNFloat(2 * (qx * qz - qy * qw))
        m.m21 = SCNFloat(2 * (qx * qy - qz * qw))
        m.m22 = SCNFloat(1 - 2 * (qx * qx + qz * qz))
        m.m23 = SCNFloat(2 * (qy * qz + qx * qw))
        m.m31 = SCNFloat(2 * (qx * qz + qy * qw))
        m.m32 = SCNFloat(2 * (qy * qz - qx * qw))
        m.m33 = SCNFloat(1 - 2 * (qx * qx + qy * qy))
        return m
    }

    private static func buildGeometry(mesh: GLTFMesh,
                                      doc: GLTFDocument,
                                      imageCache: inout [Int: Any]) throws -> SCNGeometry {
        // All primitives are concatenated into one vertex stream so that a single
        // SCNGeometry (and therefore a single SCNSkinner) can represent the whole mesh.
        var positions = [Float]()
        var normals = [Float]()
        var uvs = [Float]()
        var colors = [Float]()
        var jointsRaw = Data()
        var jointsBytesPerComponent = 1
        var weights = [Float]()
        var elements: [SCNGeometryElement] = []
        var materials: [SCNMaterial] = []
        var hasNormals = true, hasUVs = true, hasJoints = true, hasWeights = true
        var hasColors = true

        for prim in mesh.primitives {
            guard prim.mode == 4 else {
                throw GLTFError.unsupportedFeature("仅支持三角形图元（mode 4），实际 \(prim.mode)")
            }
            guard let posIndex = prim.attributes["POSITION"] else {
                throw GLTFError.dataInconsistent("primitive 缺少 POSITION")
            }
            let pos = try doc.floats(accessor: posIndex)
            let count = pos.count / 3
            positions.append(contentsOf: pos)

            if let nIndex = prim.attributes["NORMAL"] {
                normals.append(contentsOf: try doc.floats(accessor: nIndex))
            } else {
                hasNormals = false
            }
            if let uvIndex = prim.attributes["TEXCOORD_0"] {
                uvs.append(contentsOf: try doc.floats(accessor: uvIndex))
            } else {
                hasUVs = false
            }
            if let cIndex = prim.attributes["COLOR_0"] {
                let raw = try doc.floats(accessor: cIndex)
                let comps = doc.accessors[cIndex].componentCount
                // Normalise to RGBA: glTF allows VEC3 or VEC4, and SceneKit wants 4 components.
                for i in 0..<count {
                    let base = i * comps
                    colors.append(raw[base])
                    colors.append(raw[base + 1])
                    colors.append(raw[base + 2])
                    colors.append(comps == 4 ? raw[base + 3] : 1)
                }
            } else {
                hasColors = false
            }
            if let jIndex = prim.attributes["JOINTS_0"] {
                let (raw, acc) = try doc.rawData(accessor: jIndex)
                let bpc = acc.bytesPerComponent
                guard bpc == 1 || bpc == 2, acc.componentCount == 4 else {
                    throw GLTFError.unsupportedFeature("JOINTS_0 仅支持 u8/u16 vec4")
                }
                if jointsRaw.isEmpty { jointsBytesPerComponent = bpc }
                if bpc != jointsBytesPerComponent {
                    throw GLTFError.unsupportedFeature("同一网格的 JOINTS_0 分量宽度不一致")
                }
                jointsRaw.append(raw)
            } else {
                hasJoints = false
            }
            if let wIndex = prim.attributes["WEIGHTS_0"] {
                weights.append(contentsOf: try doc.floats(accessor: wIndex))
            } else {
                hasWeights = false
            }

            let vertexOffset = positions.count / 3 - count
            if let iIndex = prim.indices {
                let (data, bpi, indexCount) = try doc.indices(accessor: iIndex)
                let widened = widenIndices(data, bytesPerIndex: bpi, count: indexCount,
                                           vertexOffset: vertexOffset)
                elements.append(SCNGeometryElement(data: widened,
                                                   primitiveType: .triangles,
                                                   primitiveCount: indexCount / 3,
                                                   bytesPerIndex: 4))
            } else {
                var sequential = Data(capacity: count * 4)
                for i in 0..<count {
                    var v = UInt32(i + vertexOffset)
                    withUnsafeBytes(of: &v) { sequential.append(contentsOf: $0) }
                }
                elements.append(SCNGeometryElement(data: sequential,
                                                   primitiveType: .triangles,
                                                   primitiveCount: count / 3,
                                                   bytesPerIndex: 4))
            }

            materials.append(try buildMaterial(index: prim.material, doc: doc, imageCache: &imageCache))
        }

        var sources: [SCNGeometrySource] = []
        sources.append(SCNGeometrySource(
            data: positions.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: .vertex, vectorCount: positions.count / 3,
            usesFloatComponents: true, componentsPerVector: 3,
            bytesPerComponent: 4, dataOffset: 0, dataStride: 12))
        if hasNormals, !normals.isEmpty {
            sources.append(SCNGeometrySource(
                data: normals.withUnsafeBufferPointer { Data(buffer: $0) },
                semantic: .normal, vectorCount: normals.count / 3,
                usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: 4, dataOffset: 0, dataStride: 12))
        }
        if hasUVs, !uvs.isEmpty {
            sources.append(SCNGeometrySource(
                data: uvs.withUnsafeBufferPointer { Data(buffer: $0) },
                semantic: .texcoord, vectorCount: uvs.count / 2,
                usesFloatComponents: true, componentsPerVector: 2,
                bytesPerComponent: 4, dataOffset: 0, dataStride: 8))
        }
        if hasColors, !colors.isEmpty {
            sources.append(SCNGeometrySource(
                data: colors.withUnsafeBufferPointer { Data(buffer: $0) },
                semantic: .color, vectorCount: colors.count / 4,
                usesFloatComponents: true, componentsPerVector: 4,
                bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
        }
        if hasJoints, !jointsRaw.isEmpty {
            sources.append(SCNGeometrySource(
                data: jointsRaw, semantic: .boneIndices, vectorCount: jointsRaw.count / (4 * jointsBytesPerComponent),
                usesFloatComponents: false, componentsPerVector: 4,
                bytesPerComponent: jointsBytesPerComponent, dataOffset: 0,
                dataStride: 4 * jointsBytesPerComponent))
        }
        if hasWeights, !weights.isEmpty {
            sources.append(SCNGeometrySource(
                data: weights.withUnsafeBufferPointer { Data(buffer: $0) },
                semantic: .boneWeights, vectorCount: weights.count / 4,
                usesFloatComponents: true, componentsPerVector: 4,
                bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
        }

        let geometry = SCNGeometry(sources: sources, elements: elements)
        geometry.name = mesh.name
        geometry.materials = materials
        return geometry
    }

    private static func widenIndices(_ data: Data, bytesPerIndex: Int, count: Int,
                                     vertexOffset: Int) -> Data {
        var out = Data(capacity: count * 4)
        data.withUnsafeBytes { ptr in
            if bytesPerIndex == 4 {
                let src = ptr.bindMemory(to: UInt32.self)
                for i in 0..<count {
                    var v = src[i] + UInt32(vertexOffset)
                    withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
                }
            } else {
                let src = ptr.bindMemory(to: UInt16.self)
                for i in 0..<count {
                    var v = UInt32(src[i]) + UInt32(vertexOffset)
                    withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
                }
            }
        }
        return out
    }

    private static func buildMaterial(index: Int?,
                                      doc: GLTFDocument,
                                      imageCache: inout [Int: Any]) throws -> SCNMaterial {
        let material = SCNMaterial()
        guard let index, index < doc.materials.count else {
            material.lightingModel = .physicallyBased
            material.diffuse.contents = NSColor.white
            return material
        }
        let m = doc.materials[index]
        material.name = m.name
        let factor = m.baseColorFactor
        let color = NSColor(srgbRed: CGFloat(factor[0]), green: CGFloat(factor[1]),
                            blue: CGFloat(factor[2]), alpha: CGFloat(factor[3]))
        material.lightingModel = m.unlit ? .constant : .physicallyBased
        material.diffuse.contents = color
        material.metalness.contents = CGFloat(m.metallicFactor)
        material.roughness.contents = CGFloat(m.roughnessFactor)
        // Double-sided on purpose: the carved mouth cavity and eyelid shells show their
        // interior surfaces from the front, and single-sided materials punch holes there.
        material.isDoubleSided = true

        // Resolves a glTF texture index to a SceneKit image, decoding each image once.
        func image(forTexture texIndex: Int?) -> Any? {
            guard let texIndex, texIndex >= 0, texIndex < doc.textures.count,
                  let sourceIndex = doc.textures[texIndex]["source"] as? Int,
                  sourceIndex >= 0, sourceIndex < doc.images.count else { return nil }
            if let cached = imageCache[sourceIndex] { return cached }
            let image = doc.images[sourceIndex]
            guard let bvIndex = image.bufferView, bvIndex < doc.bufferViews.count else { return nil }
            let bv = doc.bufferViews[bvIndex]
            let start = bv.byteOffset
            let end = start + bv.byteLength
            guard end <= doc.binary.count else { return nil }
            let imgData = doc.binary.subdata(in: start..<end)
            guard let img = NSImage(data: imgData) else { return nil }
            imageCache[sourceIndex] = img
            return img
        }

        // glTF UV origin is top-left; SceneKit/CoreGraphics images are bottom-left.
        func applyUVConvention(_ property: SCNMaterialProperty) {
            property.contentsTransform = SCNMatrix4MakeTranslation(0, 1, 0)
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.mipFilter = .linear
            property.magnificationFilter = .linear
            property.minificationFilter = .linear
        }

        if let img = image(forTexture: m.baseColorTexture) {
            material.diffuse.contents = img
            applyUVConvention(material.diffuse)
        }
        if let img = image(forTexture: m.metallicRoughnessTexture) {
            // glTF packs roughness in G and metalness in B; SceneKit reads the same channels
            // for `.roughness` / `.metalness` when given an image.
            material.roughness.contents = img
            material.metalness.contents = img
            applyUVConvention(material.roughness)
            applyUVConvention(material.metalness)
            // The texture supplies the actual values, so the factors must not scale them away.
            material.roughness.contents = img
            material.metalness.contents = img
        }
        if let img = image(forTexture: m.normalTexture) {
            material.normal.contents = img
            material.normal.intensity = CGFloat(m.normalScale)
            applyUVConvention(material.normal)
        }
        if let img = image(forTexture: m.occlusionTexture) {
            material.ambientOcclusion.contents = img
            applyUVConvention(material.ambientOcclusion)
        } else if let img = image(forTexture: m.metallicRoughnessTexture) {
            // Many exporters pack AO into the R channel of the ORM texture. SceneKit's
            // `.ambientOcclusion` reads R, so the same image can serve both.
            material.ambientOcclusion.contents = img
            applyUVConvention(material.ambientOcclusion)
        }
        if m.alphaMode == "BLEND" {
            material.blendMode = .alpha
            material.writesToDepthBuffer = false
        }
        return material
    }
}
