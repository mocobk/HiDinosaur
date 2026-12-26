import Foundation
import CoreGraphics

/// A synthetic face used by the mock tracking source.
///
/// The mock does **not** bypass the production code: it builds landmark geometry and pushes it
/// through `ExpressionExtractor`, so the same extraction code runs in tests and in the app's
/// demo mode. It is still simulated input — never a substitute for a real camera.
public struct SyntheticFace: Equatable {
    public var present: Bool = true
    public var center: CGPoint = CGPoint(x: 0.5, y: 0.55)
    public var size: CGSize = CGSize(width: 0.28, height: 0.42)
    public var yaw: Float = 0
    public var pitch: Float = 0
    public var roll: Float = 0
    public var jawOpen: Float = 0
    public var smile: Float = 0
    public var blinkLeft: Float = 0
    public var blinkRight: Float = 0
    public var browLeft: Float = 0
    public var browRight: Float = 0

    public init() {}
}

/// One synthetic hand for the mock tracking source.
public struct SyntheticHand: Equatable {
    public var present: Bool = true
    public var side: HandSide = .right
    /// Palm centre in view space (origin bottom-left).
    public var position: CGPoint = CGPoint(x: 0.7, y: 0.6)
    public var openness: Float = 1

    public init(side: HandSide, position: CGPoint, openness: Float = 1) {
        self.side = side
        self.position = position
        self.openness = openness
    }
}

/// One synthetic participant (face + optional hands), used for multi-person scenarios.
public struct SyntheticPerson: Equatable {
    public var face: SyntheticFace
    public var hands: [SyntheticHand]

    public init(face: SyntheticFace = SyntheticFace(), hands: [SyntheticHand] = []) {
        self.face = face
        self.hands = hands
    }
}

/// Builds landmark inputs from synthetic parameters.
public enum SyntheticLandmarks {

    public static func face(_ f: SyntheticFace,
                            calibration: ExpressionExtractor.Calibration = .init()) -> FaceLandmarkInput {
        let w = f.size.width, h = f.size.height
        let box = CGRect(x: f.center.x - w / 2, y: f.center.y - h / 2, width: w, height: h)
        func p(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
            CGPoint(x: box.origin.x + nx * w, y: box.origin.y + ny * h)
        }

        // Mouth: inner lip height drives jawOpen, outer lip width drives smile.
        let innerHeight = CGFloat(calibration.mouthClosed
            + (calibration.mouthOpen - calibration.mouthClosed) * f.jawOpen) * h
        let outerWidth = CGFloat(calibration.mouthNeutralWidth
            + (calibration.mouthSmileWidth - calibration.mouthNeutralWidth) * f.smile) * w
        let innerWidth = outerWidth * 0.72
        let mouthY: CGFloat = 0.26
        let innerLips = [
            p(0.5 - innerWidth / 2 / w, mouthY),
            p(0.5, mouthY + innerHeight / 2 / h),
            p(0.5 + innerWidth / 2 / w, mouthY),
            p(0.5, mouthY - innerHeight / 2 / h),
        ]
        let outerHeight = innerHeight + 0.05 * h
        let outerLips = [
            p(0.5 - outerWidth / 2 / w, mouthY),
            p(0.5, mouthY + outerHeight / 2 / h),
            p(0.5 + outerWidth / 2 / w, mouthY),
            p(0.5, mouthY - outerHeight / 2 / h),
        ]

        func eye(blink: Float, cx: CGFloat) -> [CGPoint] {
            let ratio = CGFloat(calibration.eyeOpenRatio
                + (calibration.eyeClosedRatio - calibration.eyeOpenRatio) * blink)
            let eyeW: CGFloat = 0.16 * w
            let eyeH = eyeW * ratio
            let cy: CGFloat = 0.62
            return [
                p(cx - eyeW / 2 / w, cy),
                p(cx, cy + eyeH / 2 / h),
                p(cx + eyeW / 2 / w, cy),
                p(cx, cy - eyeH / 2 / h),
            ]
        }
        func brow(amount: Float, cx: CGFloat) -> [CGPoint] {
            let d = CGFloat(calibration.browNeutral
                + (calibration.browRaised - calibration.browNeutral) * amount) * h
            let cy: CGFloat = 0.62
            return [p(cx - 0.08, cy + d / h), p(cx, cy + d / h), p(cx + 0.08, cy + d / h)]
        }

        return FaceLandmarkInput(
            boundingBox: box,
            yaw: f.yaw, pitch: f.pitch, roll: f.roll,
            innerLips: innerLips, outerLips: outerLips,
            leftEye: eye(blink: f.blinkLeft, cx: 0.32),
            rightEye: eye(blink: f.blinkRight, cx: 0.68),
            leftBrow: brow(amount: f.browLeft, cx: 0.32),
            rightBrow: brow(amount: f.browRight, cx: 0.68),
            nose: [p(0.5, 0.45), p(0.48, 0.4), p(0.52, 0.4)],
            faceContour: [p(0.1, 0.5), p(0.5, 0.05), p(0.9, 0.5), p(0.5, 0.95)],
            confidence: 0.99)
    }

    /// All landmark points of a synthetic face, flattened, for the preview overlay.
    public static func faceLandmarks(_ f: SyntheticFace) -> [CGPoint] {
        let input = face(f)
        return input.innerLips + input.outerLips + input.leftEye + input.rightEye
            + input.leftBrow + input.rightBrow + input.nose + input.faceContour
    }

    /// A synthetic body for a synthetic face: joints derived from the face bounding box so
    /// the preview overlay has something meaningful to draw for every participant.
    public static func body(for f: SyntheticFace) -> BodySample {
        let box = CGRect(x: f.center.x - f.size.width / 2, y: f.center.y - f.size.height / 2,
                         width: f.size.width, height: f.size.height)
        func j(_ joint: BodyJoint, _ x: CGFloat, _ y: CGFloat, _ c: Float = 0.9) -> BodyJointSample {
            BodyJointSample(joint: joint, position: CGPoint(x: x, y: y), confidence: c)
        }
        let cx = box.midX
        let shouldersY = box.minY - box.height * 0.28
        let hipsY = shouldersY - box.height * 0.55
        let halfShoulder = box.width * 0.75
        let halfHip = box.width * 0.6
        let joints: [BodyJointSample] = [
            j(.nose, cx, box.midY),
            j(.neck, cx, box.minY - box.height * 0.12),
            j(.shoulderLeft, cx - halfShoulder, shouldersY),
            j(.shoulderRight, cx + halfShoulder, shouldersY),
            j(.hipLeft, cx - halfHip, hipsY),
            j(.hipRight, cx + halfHip, hipsY),
        ]
        return BodySample(joints: joints, confidence: 0.9)
    }

    public static func hand(_ hand: SyntheticHand) -> HandLandmarkInput {
        let c = hand.position
        // Palm length ~0.12 of the frame; fingertips extend by `openness`.
        let palm: CGFloat = 0.12
        let wrist = CGPoint(x: c.x, y: c.y - palm / 2)
        let indexMCP = CGPoint(x: c.x - palm * 0.35, y: c.y + palm / 2)
        let middleMCP = CGPoint(x: c.x, y: c.y + palm / 2)
        let littleMCP = CGPoint(x: c.x + palm * 0.35, y: c.y + palm / 2)
        let reach = palm * CGFloat(1.15 + (1.9 - 1.15) * hand.openness)
        return HandLandmarkInput(
            wrist: wrist, indexMCP: indexMCP, middleMCP: middleMCP, littleMCP: littleMCP,
            thumbTip: CGPoint(x: c.x - palm * 0.6, y: c.y + reach * 0.6),
            indexTip: CGPoint(x: c.x - palm * 0.3, y: c.y + reach),
            middleTip: CGPoint(x: c.x, y: c.y + reach),
            ringTip: CGPoint(x: c.x + palm * 0.25, y: c.y + reach * 0.95),
            littleTip: CGPoint(x: c.x + palm * 0.45, y: c.y + reach * 0.85),
            confidence: 0.95)
    }
}

/// Simulated tracking input.
///
/// Everything produced here is synthetic. It exists so that the pipeline (expression
/// extraction → pose mapping → rig → rendering) can be exercised without a camera and without
/// a person in front of it.
public final class MockTrackingSource: TrackingSource {
    public var onFrame: ((TrackingFrame) -> Void)?
    public private(set) var isRunning = false

    public var face = SyntheticFace()
    public var hands: [SyntheticHand] = []
    /// Multi-person mode: when non-empty, each entry becomes one detected participant and
    /// the single-person `face`/`hands` fields are ignored.
    public var people: [SyntheticPerson] = []
    public var frameRate: Double = 30
    /// Reported latency is meaningless for simulated input; kept nil on purpose.
    public private(set) var simulatedFrameCount = 0

    // UI controls and the synthetic input clock share the same queue. The face
    // extraction below uses only a handful of synthetic landmark coordinates.
    private let queue = DispatchQueue.main
    public var demoCount = 0

    public static func choreography(time: Double, count: Int) -> [SyntheticPerson] {
        (0..<max(0, min(count, 3))).map { n in
            var face = SyntheticFace()
            let t = time + Double(n) * 2.5
            let x = [0.50, 0.18, 0.82][n]
            face.center.x = x
            if n != 0 { face.size = CGSize(width: 0.22, height: 0.33) }
            face.yaw = Float(0.5 * sin(t * 1.16) - 0.11)
            face.pitch = Float(0.15 * cos(t * 1.63))
            face.roll = Float(0.16 * sin(t * 1.9))
            face.jawOpen = Float(0.16 + 0.78 * pow(max(0, sin(t * 0.93)), 6))
            face.smile = Float(0.32 + 0.28 * sin(t * 1.5))
            face.blinkLeft = cos(t * 1.58 + 2) > 0.986 ? 1 : 0
            face.blinkRight = face.blinkLeft
            face.browLeft = max(face.jawOpen, face.smile)
            face.browRight = face.jawOpen
            let side: HandSide = n == 1 ? .left : .right
            var hands: [SyntheticHand] = []
            if sin(t * 1.44) > -0.32 {
                let dx = (n == 1 ? -1.0 : 1.0) * (count == 1 ? 0.211 + 0.118 * sin(t * 7.4) : 0.113 + 0.072 * sin(t * 7.4))
                let y = 0.36 + 0.44 * max(0,sin(1.44*t))
                hands.append(SyntheticHand(side: side, position: CGPoint(x: x+dx, y: y)))
            }
            return SyntheticPerson(face: face, hands: hands)
        }
    }
    private var timer: DispatchSourceTimer?
    private var startTime: TimeInterval = 0

    public init() {}

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        startTime = ProcessInfo.processInfo.systemUptime
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / max(frameRate, 1))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.emit(at: now)
        }
        timer = t
        t.resume()
    }

    public func stop() {
        isRunning = false
        timer?.cancel()
        timer = nil
    }

    /// Produces one frame synchronously. Tests use this to step deterministically.
    public func emit(at time: TimeInterval) {
        simulatedFrameCount += 1
        let frame: TrackingFrame
        if demoCount > 0 {
            frame = MultiPersonSynthesis.frame(people: Self.choreography(time: time-startTime, count: demoCount), at: time)
        } else if !people.isEmpty {
            frame = MultiPersonSynthesis.frame(people: people, at: time)
        } else if face.present {
            let input = SyntheticLandmarks.face(face)
            var sample = ExpressionExtractor.analyze(input)
            sample.yaw = face.yaw
            sample.pitch = face.pitch
            sample.roll = face.roll
            sample.landmarks = SyntheticLandmarks.faceLandmarks(face)
            let handSamples = hands.filter(\.present).compactMap { HandMetrics.analyze(SyntheticLandmarks.hand($0)) }
            frame = TrackingFrame(timestamp: time, faces: [sample],
                                  bodies: [SyntheticLandmarks.body(for: face)],
                                  hands: handSamples, latencyMs: nil)
        } else {
            let handSamples = hands.filter(\.present).compactMap { HandMetrics.analyze(SyntheticLandmarks.hand($0)) }
            frame = TrackingFrame(timestamp: time, face: nil, hands: handSamples, latencyMs: nil)
        }
        onFrame?(frame)
    }
}

/// Builds multi-person tracking frames from synthetic participants.
public enum MultiPersonSynthesis {

    public static func frame(people: [SyntheticPerson], at time: TimeInterval) -> TrackingFrame {
        var faces: [FaceSample] = []
        var bodies: [BodySample] = []
        var hands: [HandSample] = []
        for person in people where person.face.present {
            var sample = ExpressionExtractor.analyze(SyntheticLandmarks.face(person.face))
            sample.yaw = person.face.yaw
            sample.pitch = person.face.pitch
            sample.roll = person.face.roll
            sample.landmarks = SyntheticLandmarks.faceLandmarks(person.face)
            faces.append(sample)
            bodies.append(SyntheticLandmarks.body(for: person.face))
            for hand in person.hands where hand.present {
                if let h = HandMetrics.analyze(SyntheticLandmarks.hand(hand)) {
                    hands.append(h)
                }
            }
        }
        return TrackingFrame(timestamp: time, faces: faces, bodies: bodies,
                             hands: hands, latencyMs: nil)
    }
}
