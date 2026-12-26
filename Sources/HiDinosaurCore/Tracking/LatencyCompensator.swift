import Foundation

/// Compensates the capture → analysis latency by extrapolating the pose forward.
///
/// Vision needs a few tens of milliseconds per frame. By the time a `TrackingFrame` reaches
/// the renderer the user's face has already moved on, so applying the pose as-is makes the
/// dinosaur trail the user. Predicting the pose by `latency × velocity` removes most of that
/// trailing error.
///
/// The prediction is deliberately conservative:
/// * only channels that represent *continuous motion* are extrapolated (head angles, arms);
///   blinks and jaw opening are near-instant events and are left alone, because predicting a
///   blink forward produces visible double-blinks;
/// * the correction is capped, so a noisy velocity can never fling the dinosaur;
/// * a missing, stale or implausible latency disables compensation entirely.
public struct LatencyCompensator {

    /// Latency above this is treated as a measurement glitch, not a real delay.
    public var maxLatencyMs: Double = 120
    /// Largest fraction of the latency that is ever compensated.
    public var maxCompensationFraction: Float = 0.8
    /// Upper bound on the predicted change, per channel, in that channel's own units.
    public var maxHeadCorrection: Float = 0.12
    public var maxArmCorrection: Float = 0.15
    /// Two samples further apart than this are not used to estimate velocity.
    public var maxSampleGap: Float = 0.25

    private var previous: DinosaurPose?
    private var previousTimestamp: TimeInterval?

    public init() {}

    /// Clears the velocity history. Call when the input source changes or tracking restarts.
    public mutating func reset() {
        previous = nil
        previousTimestamp = nil
    }

    /// Returns `pose` advanced by `latencyMs`, using the velocity between this and the
    /// previous call. `timestamp` is the capture time of the frame that produced `pose`.
    public mutating func extrapolate(_ pose: DinosaurPose,
                                     timestamp: TimeInterval,
                                     latencyMs: Double?) -> DinosaurPose {
        guard let latencyMs, latencyMs.isFinite, latencyMs > 0, latencyMs <= maxLatencyMs else {
            // No usable latency: track the sample so the next call can still estimate velocity.
            previous = pose
            previousTimestamp = timestamp
            return pose
        }
        guard let previous, let previousTimestamp else {
            self.previous = pose
            self.previousTimestamp = timestamp
            return pose
        }

        let dt = Float(timestamp - previousTimestamp)
        self.previous = pose
        self.previousTimestamp = timestamp
        // Non-monotonic or too-wide a gap would produce a meaningless velocity.
        guard dt > 1e-4, dt < maxSampleGap else { return pose }

        let horizon = Float(latencyMs / 1000) * maxCompensationFraction

        func advance(_ current: Float, _ old: Float, cap: Float) -> Float {
            let velocity = (current - old) / dt
            return current + min(max(velocity * horizon, -cap), cap)
        }

        var out = pose
        out.headYaw = advance(pose.headYaw, previous.headYaw, cap: maxHeadCorrection)
        out.headPitch = advance(pose.headPitch, previous.headPitch, cap: maxHeadCorrection)
        out.headRoll = advance(pose.headRoll, previous.headRoll, cap: maxHeadCorrection)
        out.armRaiseLeft = advance(pose.armRaiseLeft, previous.armRaiseLeft, cap: maxArmCorrection)
        out.armRaiseRight = advance(pose.armRaiseRight, previous.armRaiseRight, cap: maxArmCorrection)
        out.armSwingLeft = advance(pose.armSwingLeft, previous.armSwingLeft, cap: maxArmCorrection)
        out.armSwingRight = advance(pose.armSwingRight, previous.armSwingRight, cap: maxArmCorrection)
        return out
    }
}
