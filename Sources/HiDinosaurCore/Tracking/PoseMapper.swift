import Foundation
import CoreGraphics

/// Converts a tracking frame into a dinosaur pose.
///
/// Correspondence (never altered by the exaggeration layer):
/// * face yaw / pitch / roll  → head yaw / pitch / roll
/// * mouth opening            → jaw
/// * eye closure              → eyelids (screen side preserved)
/// * brow raise               → horns / crests
/// * hand height              → forelimb raise
/// * hand lateral position    → forelimb swing
///
/// The "cute" layer only *adds* motion (body bounce, tail wag, body lean, eye squint);
/// it never changes the direction or magnitude of the mappings above.
public struct PoseMapper {

    public struct Tuning {
        /// Walk-cycle tempo, in full strides per second.
        public var walkStepRate: Double = 1.5
        /// Forelimb raise below which the dinosaur marches at full stride and above which
        /// the feet are planted (smoothstep band). 0.10 ≈ the hand just leaving its
        /// natural hang, 0.35 ≈ mid-chest height — any deliberate wave is past both, so
        /// waving always stops the march.
        public var walkStopLow: Float = 0.10
        public var walkStopHigh: Float = 0.35
        public var headYawGain: Float = 1.0
        public var headPitchGain: Float = 1.0
        public var headRollGain: Float = 1.0
        public var maxYaw: Float = 0.95
        public var maxPitch: Float = 0.65
        public var maxRoll: Float = 0.55

        /// Hand height (view space, 0 = bottom) at which the forelimb is at rest / fully raised.
        public var armLowY: Float = 0.28
        public var armHighY: Float = 0.65
        /// Horizontal distance from the neutral hand that produces a full swing. A smaller
        /// range means a small wave of the hand already swings the whole forelimb.
        public var armSwingRange: Float = 0.116

        /// Idle motion amplitudes (0 disables).
        public var idleBreathing: Float = 0.18
        public var idleTailWag: Float = 0.36
        public var idleBlinkInterval: Float = 4.2

        /// Exaggeration layer.
        public var bounceFromSmile: Float = 0.35
        public var bounceFromJaw: Float = 0.30
        public var bounceFromArms: Float = 0.40
        public var tailFromYaw: Float = 0.65
        public var leanFromArms: Float = 0.5

        public init() {}
    }

    public var tuning = Tuning()

    public init(tuning: Tuning = Tuning()) {
        self.tuning = tuning
    }

    public func map(frame: TrackingFrame, time: TimeInterval,
                    species: DinosaurSpecies) -> DinosaurPose {
        var pose = DinosaurPose()
        let ex = species.exaggeration

        // MARK: Idle layer (always present, small)
        let breathing = Float(sin(time * 2.1)) * tuning.idleBreathing
        let wag = Float(sin(time * 3.4)) * tuning.idleTailWag
        var idleBlink: Float = 0
        let phase = Float(time).truncatingRemainder(dividingBy: tuning.idleBlinkInterval)
        if phase < 0.14 { idleBlink = 1 }

        // MARK: Face → head, jaw, eyes, brows
        if let face = frame.face, face.isPresent {
            pose.headYaw = clamp(face.yaw * tuning.headYawGain, -tuning.maxYaw, tuning.maxYaw)
            pose.headPitch = clamp(face.pitch * tuning.headPitchGain, -tuning.maxPitch, tuning.maxPitch)
            pose.headRoll = clamp(face.roll * tuning.headRollGain, -tuning.maxRoll, tuning.maxRoll)
            let jaw = clamp((face.jawOpen - 0.035) / 0.965, 0, 1)
            // Keep the mouth sealed at rest and expand the range of ordinary speech.
            pose.jawOpen = jaw * (1.72 - 0.72 * jaw)
            // A full roar gives the head a little lift, independent of the jaw joint.
            pose.headPitch = min(tuning.maxPitch, pose.headPitch + 0.072 * smoothstep(pose.jawOpen, 0.58, 1))
            // The dinosaur faces the user, so screen-left on the user is the dinosaur's right.
            pose.blinkRight = clamp(max(face.blinkLeft, idleBlink), 0, 1)
            pose.blinkLeft = clamp(max(face.blinkRight, idleBlink), 0, 1)
            pose.browRight = clamp(face.browLeft, 0, 1)
            pose.browLeft = clamp(face.browRight, 0, 1)
            pose.smile = clamp(face.smile, 0, 1)
        } else {
            pose.blinkLeft = idleBlink
            pose.blinkRight = idleBlink
        }

        // MARK: Hands → forelimbs
        let box = frame.face?.boundingBox ?? .zero
        let faceX = box.width > 0 ? box.midX : 0.5
        let body = frame.bodies.first
        let left = body?.position(of: .shoulderLeft)
        let right = body?.position(of: .shoulderRight)
        let span = abs((right?.x ?? 0) - (left?.x ?? 0))
        let shoulders = left != nil && right != nil && span > 0.09
        let halfWidth = shoulders ? min(0.255, span / 2) : min(0.22, max(0.105, box.width * 0.81))
        let centre = shoulders ? (left!.x + right!.x) / 2 : faceX
        let reach = max(0.065, min(CGFloat(tuning.armSwingRange), halfWidth * 0.66))
        let high = box.height > 0 ? Float(min(0.84, max(0.5, box.midY + box.height * 0.24))) : tuning.armHighY
        let low = box.height > 0 ? min(tuning.armLowY, Float(box.minY) - 0.045) : tuning.armLowY
        for side in [HandSide.left, .right] {
            let hand = frame.hands.first { $0.side == side }
            let wrist = body?.joints.first { $0.joint == (side == .left ? .wristLeft : .wristRight) && $0.confidence > 0.45 }
            guard let point = hand?.position ?? wrist?.position else { continue }
            let raise = ExpressionExtractor.normalize(Float(point.y), low, high)
            let neutralX = centre + (side == .right ? 1 : -1) * halfWidth
            let swing = tanh(Float((point.x - neutralX) / reach) * 1.24)
            if side == .right {
                pose.armRaiseLeft = raise
                pose.armSwingLeft = swing
            } else {
                pose.armRaiseRight = raise
                pose.armSwingRight = swing
            }
        }

        // MARK: Exaggeration layer (additive only)
        let bothArms = min(pose.armRaiseLeft, pose.armRaiseRight)
        pose.bodyBounce = clamp(breathing
            + tuning.bounceFromSmile * pose.smile * ex
            + tuning.bounceFromJaw * pose.jawOpen * ex
            + tuning.bounceFromArms * bothArms * ex, -1, 1)
        pose.tailSwing = clamp(wag - tuning.tailFromYaw * (pose.headYaw / max(tuning.maxYaw, 0.001)), -1, 1)
        pose.bodyLean = clamp(tuning.leanFromArms * (pose.armRaiseLeft - pose.armRaiseRight), -1, 1)

        // MARK: Walk cycle (default locomotion)
        // The dinosaur marches in place by default; raising a hand plants the feet (the
        // wave is the gesture), lowering it starts the step again. `walkStrength` collapses
        // smoothly through a smoothstep band, so the transition has no pop, and the phase
        // comes from the interaction clock so each dinosaur keeps its own steady beat.
        let raise = max(pose.armRaiseLeft, pose.armRaiseRight)
        pose.walkCycle = Float(time * tuning.walkStepRate).truncatingRemainder(dividingBy: 1)
        pose.walkStrength = 1 - smoothstep(raise, tuning.walkStopLow, tuning.walkStopHigh)

        return pose
    }

    private func smoothstep(_ x: Float, _ e0: Float, _ e1: Float) -> Float {
        let t = clamp((x - e0) / max(e1 - e0, 0.0001), 0, 1)
        return t * t * (3 - 2 * t)
    }

    private func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
        min(max(v, lo), hi)
    }
}

/// Exponential smoothing between tracking updates.
///
/// The time constant is deliberately short (≈60 ms) so the dinosaur stays in sync with the
/// user while still removing landmark jitter.
public struct PoseSmoother {
    public var timeConstant: Float
    private(set) public var current = DinosaurPose()

    public init(timeConstant: Float = 0.06) {
        self.timeConstant = timeConstant
    }

    public mutating func reset(_ pose: DinosaurPose = .neutral) {
        current = pose
    }

    public mutating func update(_ target: DinosaurPose, dt: Float) -> DinosaurPose {
        let alpha = dt <= 0 ? 1 : 1 - exp(-dt / max(timeConstant, 0.001))
        func mix(_ a: Float, _ b: Float) -> Float { a + (b - a) * alpha }
        var next = DinosaurPose()
        next.headYaw = mix(current.headYaw, target.headYaw)
        next.headPitch = mix(current.headPitch, target.headPitch)
        next.headRoll = mix(current.headRoll, target.headRoll)
        next.jawOpen = mix(current.jawOpen, target.jawOpen)
        next.blinkLeft = mix(current.blinkLeft, target.blinkLeft)
        next.blinkRight = mix(current.blinkRight, target.blinkRight)
        next.browLeft = mix(current.browLeft, target.browLeft)
        next.browRight = mix(current.browRight, target.browRight)
        next.armRaiseLeft = mix(current.armRaiseLeft, target.armRaiseLeft)
        next.armRaiseRight = mix(current.armRaiseRight, target.armRaiseRight)
        next.armSwingLeft = mix(current.armSwingLeft, target.armSwingLeft)
        next.armSwingRight = mix(current.armSwingRight, target.armSwingRight)
        next.tailSwing = mix(current.tailSwing, target.tailSwing)
        next.bodyBounce = mix(current.bodyBounce, target.bodyBounce)
        next.bodyLean = mix(current.bodyLean, target.bodyLean)
        next.smile = mix(current.smile, target.smile)
        // Walk phase must NOT be smoothed — it is a clock, and smoothing it would slow
        // the stride. The strength is smoothed so starting/stopping the march eases in.
        next.walkCycle = target.walkCycle
        next.walkStrength = mix(current.walkStrength, target.walkStrength)
        current = next
        return next
    }
}
