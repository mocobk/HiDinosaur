import XCTest
import simd
@testable import HiDinosaurCore

/// Quantifies the "silky tracking" claim: the adaptive filter must remove jitter at rest
/// without adding lag during fast motion, which a fixed time constant cannot do.
///
/// The parameters used here are the ones `AdaptivePoseSmoother` applies to head angles
/// (`minCutoff` 1.0, `beta` 9.0). The One-Euro paper's defaults (`beta` ≈ 0.007) are tuned
/// for pixel coordinates; angles in radians move several orders of magnitude less, so they
/// need a much larger `beta` to stay responsive.
final class OneEuroFilterTests: XCTestCase {

    /// Jitter amplitude of the output must be far below the input noise when the signal is still.
    func testSuppressesJitterAtRest() {
        var filter = OneEuroFilter(minCutoff: 1.0, beta: 9.0)
        let dt = 1.0 / 60.0
        var inputRMS: Float = 0
        var outputRMS: Float = 0
        var previousOut: Float = 0
        // Warm up so the filter has settled.
        for i in 0..<60 {
            _ = filter.filter(0, timestamp: Double(i) * dt)
        }
        for i in 60..<180 {
            // Deterministic pseudo-noise around a constant signal.
            let noise = Float(sin(Double(i) * 12.9898) * 0.5) * 0.05
            let out = filter.filter(noise, timestamp: Double(i) * dt)
            inputRMS += noise * noise
            outputRMS += (out - previousOut) * (out - previousOut)
            previousOut = out
        }
        inputRMS = (inputRMS / 120).squareRoot()
        outputRMS = (outputRMS / 120).squareRoot()
        XCTAssertLessThan(outputRMS, inputRMS * 0.7,
                          "静止时的输出抖动应显著低于输入噪声（输入 \(inputRMS)，输出 \(outputRMS)）")
    }

    /// A fast step must be followed closely: the whole point of the adaptive cutoff.
    func testTracksFastMotionWithLittleLag() {
        var filter = OneEuroFilter(minCutoff: 1.0, beta: 9.0)
        let dt = 1.0 / 60.0
        // Ramp at 2 rad/s — a brisk head turn.
        var lastOut: Float = 0
        var worstLag: Float = 0
        for i in 0..<90 {
            let t = Double(i) * dt
            let target = Float(t) * 2.0
            let out = filter.filter(target, timestamp: t)
            if i > 10 { worstLag = max(worstLag, abs(target - out)) }
            lastOut = out
        }
        // At 2 rad/s a 60 ms lag would be 0.12 rad; require well under that.
        XCTAssertLessThan(worstLag, 0.05,
                          "快速运动时的滞后应远小于固定时间常数的结果（最差 \(worstLag) rad）")
        XCTAssertGreaterThan(lastOut, 2.9)
    }

    /// A fixed 60 ms low-pass on the same ramp lags by ~0.12 rad; the adaptive filter must beat it.
    func testBeatsFixedTimeConstantOnLag() {
        let dt = 1.0 / 60.0
        let speed: Float = 2.0

        var adaptive = OneEuroFilter(minCutoff: 1.0, beta: 9.0)
        var fixed = OneEuroFilter(minCutoff: 1.0 / (2 * .pi * 0.06), beta: 0)
        var adaptiveLag: Float = 0
        var fixedLag: Float = 0
        for i in 0..<90 {
            let t = Double(i) * dt
            let target = Float(t) * speed
            let a = adaptive.filter(target, timestamp: t)
            let f = fixed.filter(target, timestamp: t)
            if i > 20 {
                adaptiveLag = max(adaptiveLag, abs(target - a))
                fixedLag = max(fixedLag, abs(target - f))
            }
        }
        XCTAssertLessThan(adaptiveLag, fixedLag * 0.4,
                          "自适应滤波的滞后应明显低于固定时间常数（自适应 \(adaptiveLag)，固定 \(fixedLag)）")
    }

    func testFirstSamplePassesThrough() {
        var filter = OneEuroFilter()
        XCTAssertEqual(filter.filter(0.42, timestamp: 0), 0.42, accuracy: 1e-6)
    }

    func testResetClearsHistory() {
        var filter = OneEuroFilter(minCutoff: 1.0, beta: 0.007)
        for i in 0..<30 { _ = filter.filter(1.0, timestamp: Double(i) / 60) }
        filter.reset()
        XCTAssertEqual(filter.filter(0, timestamp: 5), 0, accuracy: 1e-6)
    }
}

final class AdaptivePoseSmootherTests: XCTestCase {

    /// A jump in the input must be followed within a few frames (head turns must not feel
    /// like they are dragging behind the user).
    func testConvergesOnStepQuickly() {
        var smoother = AdaptivePoseSmoother()
        var target = DinosaurPose()
        target.headYaw = 0.5
        var frames = 0
        for i in 0..<60 {
            let pose = smoother.update(target, timestamp: Double(i) / 60.0)
            frames += 1
            if abs(pose.headYaw - 0.5) < 0.025 { break }
        }
        XCTAssertLessThanOrEqual(frames, 12, "转头应在 12 帧内跟上（实际 \(frames) 帧）")
    }

    /// Blinks must stay crisp: a fixed slow filter turns them into a mushy fade.
    func testBlinkStaysCrisp() {
        var smoother = AdaptivePoseSmoother()
        var target = DinosaurPose()
        target.blinkLeft = 1
        var reached = false
        for i in 0..<20 {
            let pose = smoother.update(target, timestamp: Double(i) / 60.0)
            if pose.blinkLeft > 0.85 { reached = true; break }
        }
        XCTAssertTrue(reached, "眨眼应在 20 帧内达到 0.85 以上")
    }

    /// A long gap means the input was interrupted: the filter must restart instead of
    /// interpolating across the gap.
    func testRestartsAfterLongGap() {
        var smoother = AdaptivePoseSmoother()
        var target = DinosaurPose()
        target.headYaw = 0.5
        for i in 0..<30 { _ = smoother.update(target, timestamp: Double(i) / 60.0) }
        var after = DinosaurPose()
        after.headYaw = -0.3
        let pose = smoother.update(after, timestamp: 5.0)
        XCTAssertEqual(pose.headYaw, -0.3, accuracy: 1e-5,
                       "输入中断后应直接采用新值，不跨间隙插值")
    }

    func testResetReturnsToNeutral() {
        var smoother = AdaptivePoseSmoother()
        var target = DinosaurPose()
        target.headYaw = 0.5
        for i in 0..<30 { _ = smoother.update(target, timestamp: Double(i) / 60.0) }
        smoother.reset()
        XCTAssertEqual(smoother.current.headYaw, 0, accuracy: 1e-6)
    }
}

final class LatencyCompensatorTests: XCTestCase {

    /// A steadily turning head must be advanced by roughly latency × velocity.
    func testExtrapolatesHeadRotation() {
        var comp = LatencyCompensator()
        var pose = DinosaurPose()
        pose.headYaw = 0.2
        // First call only records the sample.
        _ = comp.extrapolate(pose, timestamp: 0, latencyMs: 50)
        // Second call: 1/60 s later, 2 rad/s → velocity 2 rad/s, horizon 0.05 × 0.8 = 0.04 s.
        pose.headYaw = 0.2 + 2.0 / 60.0
        let out = comp.extrapolate(pose, timestamp: 1.0 / 60.0, latencyMs: 50)
        XCTAssertGreaterThan(out.headYaw, pose.headYaw,
                             "补偿后的偏航应超前于原始值")
        XCTAssertEqual(out.headYaw - pose.headYaw, 2.0 * 0.05 * 0.8, accuracy: 0.01,
                       "补偿量应约等于 速度 × 延迟 × 0.8")
    }

    /// Blinks must never be predicted forward, or they double up.
    func testDoesNotExtrapolateBlinks() {
        var comp = LatencyCompensator()
        var pose = DinosaurPose()
        pose.blinkLeft = 0
        _ = comp.extrapolate(pose, timestamp: 0, latencyMs: 50)
        pose.blinkLeft = 1
        let out = comp.extrapolate(pose, timestamp: 1.0 / 60.0, latencyMs: 50)
        XCTAssertEqual(out.blinkLeft, 1, accuracy: 1e-6, "眨眼不应被外推")
    }

    func testNoLatencyLeavesPoseUnchanged() {
        var comp = LatencyCompensator()
        var pose = DinosaurPose()
        pose.headYaw = 0.2
        _ = comp.extrapolate(pose, timestamp: 0, latencyMs: nil)
        pose.headYaw = 0.25
        let out = comp.extrapolate(pose, timestamp: 1.0 / 60.0, latencyMs: nil)
        XCTAssertEqual(out.headYaw, 0.25, accuracy: 1e-6)
    }

    /// An implausible latency is a measurement glitch and must be ignored.
    func testImplausibleLatencyIsIgnored() {
        var comp = LatencyCompensator()
        var pose = DinosaurPose()
        pose.headYaw = 0.2
        _ = comp.extrapolate(pose, timestamp: 0, latencyMs: 5000)
        pose.headYaw = 0.25
        let out = comp.extrapolate(pose, timestamp: 1.0 / 60.0, latencyMs: 5000)
        XCTAssertEqual(out.headYaw, 0.25, accuracy: 1e-6)
    }

    /// A noisy velocity must not be able to fling the dinosaur.
    func testCorrectionIsCapped() {
        var comp = LatencyCompensator()
        var pose = DinosaurPose()
        pose.headYaw = 0
        _ = comp.extrapolate(pose, timestamp: 0, latencyMs: 100)
        pose.headYaw = 1.0
        let out = comp.extrapolate(pose, timestamp: 0.002, latencyMs: 100)
        XCTAssertLessThanOrEqual(abs(out.headYaw - pose.headYaw), comp.maxHeadCorrection + 1e-5,
                                 "补偿量必须被限制在上限内")
    }

    func testResetClearsHistory() {
        var comp = LatencyCompensator()
        var pose = DinosaurPose()
        pose.headYaw = 0.2
        _ = comp.extrapolate(pose, timestamp: 0, latencyMs: 50)
        comp.reset()
        pose.headYaw = 0.25
        let out = comp.extrapolate(pose, timestamp: 1.0 / 60.0, latencyMs: 50)
        XCTAssertEqual(out.headYaw, 0.25, accuracy: 1e-6, "重置后第一帧不应外推")
    }
}
