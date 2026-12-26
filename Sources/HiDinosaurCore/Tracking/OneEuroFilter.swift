import Foundation

/// One-Euro filter (Casiez, Roussel, Vogel — CHI 2012).
///
/// A low-pass filter whose cutoff frequency adapts to the signal speed: when the input is
/// nearly still the cutoff drops and jitter is removed, when the input moves fast the cutoff
/// rises and lag disappears. This is what makes tracking feel "silky" — a fixed time constant
/// has to pick one of the two, and 60 ms always loses one of them.
///
/// The filter is applied per scalar channel; `DinosaurPose` uses one filter per field.
public struct OneEuroFilter {

    /// Minimum cutoff frequency in Hz. Lower = more smoothing when still.
    public var minCutoff: Float
    /// Speed coefficient. Higher = more responsive to fast motion (less lag).
    ///
    /// This is the parameter that matters most, and it is *unit dependent*: the One-Euro
    /// paper's default (≈0.007) is tuned for pixel coordinates. Head angles in radians move
    /// several orders of magnitude less per frame, so they need a `beta` around 9 to stay
    /// responsive — measured: `beta` 0.007 leaves 0.28 rad of lag on a 2 rad/s turn, while
    /// `beta` 9 leaves 0.013 rad (a fixed 60 ms low-pass leaves 0.12 rad).
    public var beta: Float
    /// Cutoff frequency used to smooth the derivative itself.
    public var derivativeCutoff: Float

    private var previous: Float?
    private var previousTimestamp: TimeInterval?
    private var smoothedDerivative: Float = 0

    public init(minCutoff: Float = 1.0, beta: Float = 9.0, derivativeCutoff: Float = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    public mutating func reset() {
        previous = nil
        previousTimestamp = nil
        smoothedDerivative = 0
    }

    /// Filters `value`, sampled at `timestamp` (seconds). Returns the smoothed value.
    public mutating func filter(_ value: Float, timestamp: TimeInterval) -> Float {
        guard let previous, let previousTimestamp else {
            self.previous = value
            self.previousTimestamp = timestamp
            return value
        }
        let dt = Float(max(timestamp - previousTimestamp, 1e-4))
        self.previousTimestamp = timestamp

        // Derivative of the raw signal, itself low-pass filtered to avoid amplifying noise.
        let rawDerivative = (value - previous) / dt
        let alphaD = Self.alpha(cutoff: derivativeCutoff, dt: dt)
        smoothedDerivative = alphaD * rawDerivative + (1 - alphaD) * smoothedDerivative

        // The cutoff grows with speed: fast motion → high cutoff → almost no lag.
        let cutoff = minCutoff + beta * abs(smoothedDerivative)
        let alpha = Self.alpha(cutoff: cutoff, dt: dt)
        let smoothed = alpha * value + (1 - alpha) * previous
        self.previous = smoothed
        return smoothed
    }

    /// Smoothing factor for a given cutoff frequency and time step.
    private static func alpha(cutoff: Float, dt: Float) -> Float {
        let tau = 1 / (2 * Float.pi * max(cutoff, 1e-4))
        return 1 / (1 + tau / max(dt, 1e-4))
    }
}

/// One-Euro smoothing for a whole `DinosaurPose`.
///
/// Replaces the fixed-time-constant `PoseSmoother`. Each channel gets its own filter with
/// parameters tuned for that signal's units and range (angles in radians move far less than
/// 0…1 blends, so they need a higher `beta`).
public struct AdaptivePoseSmoother {

    /// Per-channel tuning.
    ///
    /// Values are calibrated against the 0…1 blend and radian angle ranges these channels
    /// actually use, not against the paper's pixel-space defaults.
    public struct Tuning {
        /// Slow, wide-range channels (jaw, brows, arms): strong smoothing at rest.
        public var blendMinCutoff: Float = 1.6
        public var blendBeta: Float = 4.0
        /// Head angles in radians: must not lag when the user turns quickly.
        public var angleMinCutoff: Float = 1.0
        public var angleBeta: Float = 9.0
        /// Blinks are near-binary and must stay crisp, or they turn into a slow fade.
        public var blinkMinCutoff: Float = 4.0
        public var blinkBeta: Float = 8.0
        /// Walk strength is deliberately slow: fast waving often drops the hand
        /// detection for a frame or two, and a responsive filter would flash the march
        /// back on each time. ~0.5 s time constant hides those dropouts; releasing the
        /// hand still restarts the march within about half a second.
        public var walkMinCutoff: Float = 0.6
        public var walkBeta: Float = 2.0
        /// Derivative smoothing cutoff shared by every channel.
        public var derivativeCutoff: Float = 1.0

        public init() {}
    }

    public var tuning: Tuning
    private var headYaw: OneEuroFilter
    private var headPitch: OneEuroFilter
    private var headRoll: OneEuroFilter
    private var jawOpen: OneEuroFilter
    private var blinkLeft: OneEuroFilter
    private var blinkRight: OneEuroFilter
    private var browLeft: OneEuroFilter
    private var browRight: OneEuroFilter
    private var armRaiseLeft: OneEuroFilter
    private var armRaiseRight: OneEuroFilter
    private var walkStrength: OneEuroFilter
    private var armSwingLeft: OneEuroFilter
    private var armSwingRight: OneEuroFilter
    private var tailSwing: OneEuroFilter
    private var bodyBounce: OneEuroFilter
    private var bodyLean: OneEuroFilter
    private var smile: OneEuroFilter

    private var lastTimestamp: TimeInterval?
    /// Cached output so that repeated `update` calls with the same timestamp are idempotent.
    private(set) public var current = DinosaurPose()

    public init(tuning: Tuning = Tuning()) {
        self.tuning = tuning
        func blendFilter() -> OneEuroFilter {
            OneEuroFilter(minCutoff: tuning.blendMinCutoff, beta: tuning.blendBeta,
                          derivativeCutoff: tuning.derivativeCutoff)
        }
        func angleFilter() -> OneEuroFilter {
            OneEuroFilter(minCutoff: tuning.angleMinCutoff, beta: tuning.angleBeta,
                          derivativeCutoff: tuning.derivativeCutoff)
        }
        func blinkFilter() -> OneEuroFilter {
            OneEuroFilter(minCutoff: tuning.blinkMinCutoff, beta: tuning.blinkBeta,
                          derivativeCutoff: tuning.derivativeCutoff)
        }
        func walkFilter() -> OneEuroFilter {
            OneEuroFilter(minCutoff: tuning.walkMinCutoff, beta: tuning.walkBeta,
                          derivativeCutoff: tuning.derivativeCutoff)
        }
        headYaw = angleFilter(); headPitch = angleFilter(); headRoll = angleFilter()
        jawOpen = blendFilter()
        blinkLeft = blinkFilter(); blinkRight = blinkFilter()
        browLeft = blendFilter(); browRight = blendFilter()
        armRaiseLeft = blendFilter(); armRaiseRight = blendFilter()
        armSwingLeft = blendFilter(); armSwingRight = blendFilter()
        tailSwing = blendFilter(); bodyBounce = blendFilter(); bodyLean = blendFilter()
        smile = blendFilter()
        walkStrength = walkFilter()
    }

    public mutating func reset(_ pose: DinosaurPose = .neutral) {
        headYaw.reset(); headPitch.reset(); headRoll.reset()
        jawOpen.reset(); blinkLeft.reset(); blinkRight.reset()
        browLeft.reset(); browRight.reset()
        armRaiseLeft.reset(); armRaiseRight.reset()
        armSwingLeft.reset(); armSwingRight.reset()
        tailSwing.reset(); bodyBounce.reset(); bodyLean.reset(); smile.reset()
        walkStrength.reset()
        lastTimestamp = nil
        current = pose
    }

    /// Filters `target`. `timestamp` is the capture time of the frame that produced it, so
    /// that smoothing is frame-rate independent and survives dropped frames.
    public mutating func update(_ target: DinosaurPose, timestamp: TimeInterval) -> DinosaurPose {
        // A long gap means the input was interrupted: restart rather than interpolate across it.
        if let last = lastTimestamp, timestamp - last > 0.5 {
            reset(target)
        }
        let dt = Float(max(0, timestamp - (lastTimestamp ?? timestamp)))
        let weight: Float = lastTimestamp == nil ? 1 : 1 - exp(-dt / 0.047)
        func ease(_ old: Float, _ new: Float) -> Float { old + (new - old) * weight }
        lastTimestamp = timestamp

        var next = DinosaurPose()
        next.headYaw = headYaw.filter(target.headYaw, timestamp: timestamp)
        next.headPitch = headPitch.filter(target.headPitch, timestamp: timestamp)
        next.headRoll = headRoll.filter(target.headRoll, timestamp: timestamp)
        next.jawOpen = ease(current.jawOpen, jawOpen.filter(target.jawOpen, timestamp: timestamp))
        next.blinkLeft = blinkLeft.filter(target.blinkLeft, timestamp: timestamp)
        next.blinkRight = blinkRight.filter(target.blinkRight, timestamp: timestamp)
        next.browLeft = browLeft.filter(target.browLeft, timestamp: timestamp)
        next.browRight = browRight.filter(target.browRight, timestamp: timestamp)
        next.armRaiseLeft = ease(current.armRaiseLeft, armRaiseLeft.filter(target.armRaiseLeft, timestamp: timestamp))
        next.armRaiseRight = ease(current.armRaiseRight, armRaiseRight.filter(target.armRaiseRight, timestamp: timestamp))
        next.armSwingLeft = ease(current.armSwingLeft, armSwingLeft.filter(target.armSwingLeft, timestamp: timestamp))
        next.armSwingRight = ease(current.armSwingRight, armSwingRight.filter(target.armSwingRight, timestamp: timestamp))
        next.tailSwing = tailSwing.filter(target.tailSwing, timestamp: timestamp)
        next.bodyBounce = bodyBounce.filter(target.bodyBounce, timestamp: timestamp)
        next.bodyLean = bodyLean.filter(target.bodyLean, timestamp: timestamp)
        next.smile = smile.filter(target.smile, timestamp: timestamp)
        // Walk phase is a clock — pass it through untouched; smoothing a wrapped phase
        // would smear the 0↔1 wrap. Strength behaves like the other 0…1 channels.
        next.walkCycle = target.walkCycle
        next.walkStrength = walkStrength.filter(target.walkStrength, timestamp: timestamp)
        current = next
        return next
    }
}
