import Foundation
import SceneKit
import simd

public extension SCNNode {
    /// World matrix composed from the local transforms of the node and all its ancestors.
    /// SceneKit computes world transforms lazily, so this explicit version keeps the
    /// procedural animation maths deterministic (and testable) at any point in the frame.
    var composedWorldMatrix: simd_float4x4 {
        var m = simdTransform
        var p = parent
        while let node = p {
            m = node.simdTransform * m
            p = node.parent
        }
        return m
    }
}

/// Helpers that pose bones in *character space* (the coordinate space of the model root:
/// +Y up, +Z forward, +X to the character's left) instead of bone-local space.
///
/// The rig shipped with the models uses FBX-style bone orientations (most bones are rotated
/// 180° around Z in their rest pose), so bone-local Euler angles are not meaningful.
/// All HiDinosaur motion is therefore authored in character space and converted here.
public enum BonePose {
    /// Applies a character-space rotation to `bone`, pivoting around the bone's own joint.
    public static func rotate(_ rotation: simd_quatf, bone: SCNNode, modelRoot: SCNNode) {
        let inv = modelRoot.composedWorldMatrix.inverse
        let boneModel = inv * bone.composedWorldMatrix
        let parentModel = inv * (bone.parent?.composedWorldMatrix ?? matrix_identity_float4x4)
        let pivot = SIMD3<Float>(boneModel.columns.3.x, boneModel.columns.3.y, boneModel.columns.3.z)
        let newBoneModel = translation(pivot) * simd_float4x4(rotation)
            * translation(-pivot) * boneModel
        bone.simdTransform = parentModel.inverse * newBoneModel
    }

    /// Applies a character-space non-uniform scale to `bone`, pivoting around the bone's joint.
    public static func scale(_ scale: SIMD3<Float>, bone: SCNNode, modelRoot: SCNNode) {
        let inv = modelRoot.composedWorldMatrix.inverse
        let boneModel = inv * bone.composedWorldMatrix
        let parentModel = inv * (bone.parent?.composedWorldMatrix ?? matrix_identity_float4x4)
        let pivot = SIMD3<Float>(boneModel.columns.3.x, boneModel.columns.3.y, boneModel.columns.3.z)
        var s = matrix_identity_float4x4
        s.columns.0.x = scale.x
        s.columns.1.y = scale.y
        s.columns.2.z = scale.z
        let newBoneModel = translation(pivot) * s * translation(-pivot) * boneModel
        bone.simdTransform = parentModel.inverse * newBoneModel
    }

    /// Character-space position of a bone's joint.
    public static func jointPosition(_ bone: SCNNode, modelRoot: SCNNode) -> SIMD3<Float> {
        let m = modelRoot.composedWorldMatrix.inverse * bone.composedWorldMatrix
        return SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    public static func translation(_ v: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(v.x, v.y, v.z, 1)
        return m
    }

    public static func rotation(axis: SIMD3<Float>, degrees: Float) -> simd_quatf {
        let a = simd_normalize(axis)
        return simd_quatf(angle: degrees * .pi / 180, axis: a)
    }
}
