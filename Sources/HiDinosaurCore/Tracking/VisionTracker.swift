import Foundation
import CoreGraphics
import Vision
import CoreVideo

/// Runs Apple's Vision face-landmark and hand-pose requests on an image and converts the
/// result into a `TrackingFrame` in view space (mirrored, origin bottom-left).
///
/// The tracker itself is stateless and synchronous; threading and frame dropping are handled
/// by `CameraTrackingSource`.
public final class VisionTracker {

    private let faceRequest: VNDetectFaceLandmarksRequest
    private let handRequest: VNDetectHumanHandPoseRequest
    private let bodyRequest: VNDetectHumanBodyPoseRequest
    private let calibration: ExpressionExtractor.Calibration
    /// Self-calibrated neutral mouth-to-chin span (fraction of face height). Set on the
    /// first tracked face, then slowly tracked while the head stays near level.
    private var neutralMouthSpan: Float?
    /// Landmark noise smoothing for the mouth-chin span (≈70 ms time constant at 30 fps).
    private var smoothedMouthSpan: Float?
    /// Hysteresis: the nod drive turns on only beyond this deviation and turns off again
    /// below the smaller exit threshold, so landmark noise at the band edge cannot make
    /// the dinosaur nod rhythmically on its own.
    private var nodActive = false
    private static let nodEnterThreshold: Float = 0.026
    private static let nodExitThreshold: Float = 0.014
    /// Max pitch change per frame (rad). Turns any residual step into a smooth ramp:
    /// full travel takes ~0.7 s, and high-frequency noise is completely absorbed.
    private static let nodSlewPerFrame: Float = 0.035
    private var lastNodOutput: Float = 0

    func resetCalibration() {
        neutralMouthSpan = nil
        smoothedMouthSpan = nil
        lastNodOutput = 0
        nodActive = false
    }

    private func clampPitch(_ value: Float) -> Float {
        min(max(value, -0.7), 0.7)
    }

    /// Pure nod mapping: dead zone then a linear ramp, clamped. Kept for unit tests and
    /// for tuning the thresholds; the live path adds hysteresis and slew limiting on top.
    static func nodPitch(_ spanRatio: Float, neutral: Float, deadZone: Float = 0.02,
                         gain: Float = 6.5, limit: Float = 0.7) -> Float {
        let dev = spanRatio - neutral
        let magnitude = min(max(abs(dev) - deadZone, 0) * gain, limit)
        return (dev >= 0 ? 1 : -1) * magnitude
    }
    /// Vision returns coordinates for the unmirrored image; the app shows a mirrored preview.
    public var mirrors: Bool
    /// Multi-person support: at most this many faces are analysed per frame. Four covers the
    /// three-dinosaur stage plus one extra for robustness; more faces cost time without use.
    public var maxFaces: Int = 4

    public init(calibration: ExpressionExtractor.Calibration = ExpressionExtractor.Calibration(),
                mirrors: Bool = true) {
        faceRequest = VNDetectFaceLandmarksRequest()
        faceRequest.constellation = .constellation76Points
        handRequest = VNDetectHumanHandPoseRequest()
        handRequest.maximumHandCount = 4
        bodyRequest = VNDetectHumanBodyPoseRequest()
        self.calibration = calibration
        self.mirrors = mirrors
    }

    public func process(pixelBuffer: CVPixelBuffer,
                        orientation: CGImagePropertyOrientation = .up,
                        timestamp: TimeInterval,
                        captureTime: TimeInterval? = nil) -> TrackingFrame {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        return run(handler, timestamp: timestamp, captureTime: captureTime)
    }

    public func process(cgImage: CGImage,
                        orientation: CGImagePropertyOrientation = .up,
                        timestamp: TimeInterval) -> TrackingFrame {
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        return run(handler, timestamp: timestamp, captureTime: nil)
    }

    private func run(_ handler: VNImageRequestHandler,
                     timestamp: TimeInterval,
                     captureTime: TimeInterval?) -> TrackingFrame {
        var faces: [FaceSample] = []
        var bodies: [BodySample] = []
        var hands: [HandSample] = []
        do {
            try handler.perform([faceRequest, handRequest, bodyRequest])
            let faceCount = faceRequest.results?.count ?? 0
            let handCount = handRequest.results?.count ?? 0
            let bodyCount = bodyRequest.results?.count ?? 0
            TrackingDiagnostics.count("vision.performed",
                                     "faces=\(faceCount) hands=\(handCount) bodies=\(bodyCount)")
            for observation in (faceRequest.results ?? []).prefix(maxFaces) {
                if let face = faceSample(from: observation) {
                    faces.append(face)
                } else {
                    TrackingDiagnostics.count("vision.face.dropped.noLandmarks")
                }
            }
            for observation in bodyRequest.results ?? [] {
                if let body = bodySample(from: observation) { bodies.append(body) }
            }
            for observation in handRequest.results ?? [] {
                if let hand = handSample(from: observation) { hands.append(hand) }
            }
        } catch {
            // A failed Vision pass is treated like "nothing detected" — never a crash.
            TrackingDiagnostics.count("vision.threw", "\(error)")
            faces = []
            bodies = []
            hands = []
        }
        var latency: Double?
        if let captureTime {
            latency = (timestamp - captureTime) * 1000
        }
        return TrackingFrame(timestamp: timestamp, faces: faces, bodies: bodies,
                             hands: hands, latencyMs: latency)
    }

    // MARK: - Face

    private func faceSample(from observation: VNFaceObservation) -> FaceSample? {
        guard let landmarks = observation.landmarks else { return nil }
        let bbox = viewRect(observation.boundingBox)

        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            guard let region, region.pointCount > 0 else { return [] }
            let buffer = region.normalizedPoints
            return (0..<region.pointCount).map { i in
                // Landmarks are normalised inside the face bounding box.
                let p = buffer[i]
                let image = CGPoint(x: observation.boundingBox.origin.x + p.x * observation.boundingBox.size.width,
                                    y: observation.boundingBox.origin.y + p.y * observation.boundingBox.size.height)
                return viewPoint(image)
            }
        }

        let leftEyePoints = points(landmarks.leftEye)
        let rightEyePoints = points(landmarks.rightEye)
        let leftBrowPoints = points(landmarks.leftEyebrow)
        let rightBrowPoints = points(landmarks.rightEyebrow)

        // Vision's "left"/"right" refer to the subject; in the mirrored view the screen sides
        // are what matter, so decide by geometry.
        func screenSide(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
            let ca = ExpressionExtractor.centroid(a)?.x ?? 0
            let cb = ExpressionExtractor.centroid(b)?.x ?? 1
            return ca <= cb
        }
        let eyeLeftIsA = screenSide(leftEyePoints, rightEyePoints)
        let browLeftIsA = screenSide(leftBrowPoints, rightBrowPoints)

        // VNFaceObservation.pitch is unreliable on device — it often stays near zero no
        // matter how the head nods, which read as "the dinosaur never looks up or down".
        // Estimate the nod geometrically instead: the mouth-to-chin span (as a fraction of
        // the face-box height) shrinks when the chin tucks down and grows when it lifts.
        // The neutral span self-calibrates with a slow EMA so different face shapes all
        // start level; large deliberate nods (|ratio - neutral| > 0.05) do not pollute it.
        let mouthPoints = points(landmarks.innerLips) + points(landmarks.outerLips)
        let contour = points(landmarks.faceContour)
        var pitch: Float = observation.pitch.map { Float($0.doubleValue) } ?? 0
        let faceHeight = Float(bbox.height)
        if faceHeight > 0.02,
           let mouthY = ExpressionExtractor.centroid(mouthPoints)?.y,
           let chinY = contour.map(\.y).min() {
            let spanRatio = Float(mouthY - chinY) / faceHeight
            // Smooth the landmark jitter before anything else.
            smoothedMouthSpan = smoothedMouthSpan.map { $0 * 0.75 + spanRatio * 0.25 } ?? spanRatio
            let smoothed = smoothedMouthSpan!
            if neutralMouthSpan == nil {
                // First tracked face defines "level".
                neutralMouthSpan = smoothed
            } else {
                let dev = smoothed - neutralMouthSpan!
                let magnitude = abs(dev)
                // Hysteresis: enter the nod drive only for a clear nod, leave it only when
                // the head is back near level. Between the two thresholds the previous
                // state holds — no chattering at the band edge.
                if nodActive {
                    if magnitude < Self.nodExitThreshold { nodActive = false }
                } else if magnitude > Self.nodEnterThreshold {
                    nodActive = true
                }
                // The neutral value only creeps along while idle (dead-zone band, ~7 s
                // time constant), so a held nod never redefines "level".
                if !nodActive, magnitude < Self.nodExitThreshold {
                    neutralMouthSpan = neutralMouthSpan! * 0.995 + smoothed * 0.005
                }
                var target: Float = 0
                if nodActive {
                    let over = max(magnitude - Self.nodExitThreshold, 0)
                    target = (dev >= 0 ? 1 : -1) * min(over * 6.5, 0.7)
                }
                // Slew-rate limit: any residual step becomes a gentle ramp.
                let delta = target - lastNodOutput
                lastNodOutput += min(max(delta, -Self.nodSlewPerFrame), Self.nodSlewPerFrame)
                pitch = clampPitch(lastNodOutput)
            }
        }

        let input = FaceLandmarkInput(
            boundingBox: bbox,
            yaw: observation.yaw.map { mirrors ? -Float($0.doubleValue) : Float($0.doubleValue) },
            pitch: pitch,
            roll: observation.roll.map { mirrors ? -Float($0.doubleValue) : Float($0.doubleValue) },
            innerLips: points(landmarks.innerLips),
            outerLips: points(landmarks.outerLips),
            leftEye: eyeLeftIsA ? leftEyePoints : rightEyePoints,
            rightEye: eyeLeftIsA ? rightEyePoints : leftEyePoints,
            leftBrow: browLeftIsA ? leftBrowPoints : rightBrowPoints,
            rightBrow: browLeftIsA ? rightBrowPoints : leftBrowPoints,
            nose: points(landmarks.nose),
            faceContour: contour,
            confidence: Float(observation.confidence))

        var sample = ExpressionExtractor.analyze(input, calibration: calibration)
        // Overlay points: every landmark region, in view space.
        sample.landmarks = input.innerLips + input.outerLips + input.leftEye + input.rightEye
            + input.leftBrow + input.rightBrow + input.nose + input.faceContour
        return sample
    }

    // MARK: - Body

    private func bodySample(from observation: VNHumanBodyPoseObservation) -> BodySample? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }

        // A player facing the camera sees their anatomical right on the
        // right in a mirrored preview. viewPoint already reflects the x axis.
        func sample(_ screen: BodyJoint, from vision: VNHumanBodyPoseObservation.JointName) -> BodyJointSample? {
            guard let p = points[vision], p.confidence > 0.2 else { return nil }
            return BodyJointSample(joint: screen, position: viewPoint(p.location),
                                   confidence: p.confidence)
        }
        func pick(_ screen: BodyJoint,
                  _ left: VNHumanBodyPoseObservation.JointName,
                  _ right: VNHumanBodyPoseObservation.JointName) -> BodyJointSample? {
            sample(screen, from: mirrors ? left : right)
        }

        let joints: [BodyJointSample] = [
            sample(.nose, from: .nose),
            sample(.neck, from: .neck),
            pick(.shoulderLeft, .leftShoulder, .rightShoulder),
            pick(.shoulderRight, .rightShoulder, .leftShoulder),
            pick(.elbowLeft, .leftElbow, .rightElbow),
            pick(.elbowRight, .rightElbow, .leftElbow),
            pick(.wristLeft, .leftWrist, .rightWrist),
            pick(.wristRight, .rightWrist, .leftWrist),
            pick(.hipLeft, .leftHip, .rightHip),
            pick(.hipRight, .rightHip, .leftHip),
            pick(.kneeLeft, .leftKnee, .rightKnee),
            pick(.kneeRight, .rightKnee, .leftKnee),
            pick(.ankleLeft, .leftAnkle, .rightAnkle),
            pick(.ankleRight, .rightAnkle, .leftAnkle),
        ].compactMap { $0 }
        guard !joints.isEmpty else { return nil }
        let confidence = joints.map(\.confidence).reduce(0, +) / Float(joints.count)
        return BodySample(joints: joints, confidence: confidence)
    }

    // MARK: - Hand

    private func handSample(from observation: VNHumanHandPoseObservation) -> HandSample? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }

        func point(_ key: VNHumanHandPoseObservation.JointName) -> CGPoint? {
            guard let p = points[key], p.confidence > 0.2 else { return nil }
            return viewPoint(p.location)
        }

        let input = HandLandmarkInput(
            wrist: point(.wrist),
            indexMCP: point(.indexMCP),
            middleMCP: point(.middleMCP),
            littleMCP: point(.littleMCP),
            thumbTip: point(.thumbTip),
            indexTip: point(.indexTip),
            middleTip: point(.middleTip),
            ringTip: point(.ringTip),
            littleTip: point(.littleTip),
            confidence: Float(observation.confidence))
        return HandMetrics.analyze(input)
    }

    // MARK: - View space

    func viewPoint(_ p: CGPoint) -> CGPoint {
        mirrors ? CGPoint(x: 1 - p.x, y: p.y) : p
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        mirrors ? CGRect(x: 1 - r.origin.x - r.size.width, y: r.origin.y,
                         width: r.size.width, height: r.size.height) : r
    }
}
