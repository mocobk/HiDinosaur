import Foundation
import CoreGraphics

/// Turns raw face landmarks into expression metrics.
///
/// Pure functions only: no Vision types are involved, which makes the mapping unit-testable
/// and lets the mock tracker reuse exactly the same code path as the real one.
public enum ExpressionExtractor {

    /// Thresholds are expressed in units of the face bounding box so that they are
    /// independent of image resolution and of how far the user sits from the camera.
    public struct Calibration {
        /// Inner-lip height (fraction of face height) for a closed / wide-open mouth.
        public var mouthClosed: Float = 0.012
        public var mouthOpen: Float = 0.13
        /// Outer-lip width (fraction of face width) for a neutral / smiling mouth.
        public var mouthNeutralWidth: Float = 0.36
        public var mouthSmileWidth: Float = 0.52
        /// Eye height / width ratio for a closed / open eye.
        public var eyeClosedRatio: Float = 0.10
        public var eyeOpenRatio: Float = 0.26
        /// Brow-to-eye distance (fraction of face height) for neutral / raised brows.
        public var browNeutral: Float = 0.085
        public var browRaised: Float = 0.135

        public init() {}
    }

    public static func analyze(_ input: FaceLandmarkInput,
                               calibration: Calibration = Calibration()) -> FaceSample {
        var sample = FaceSample()
        sample.isPresent = true
        sample.boundingBox = input.boundingBox
        sample.confidence = input.confidence

        let faceW = Float(max(input.boundingBox.width, 1e-5))
        let faceH = Float(max(input.boundingBox.height, 1e-5))

        sample.yaw = input.yaw ?? 0
        sample.pitch = input.pitch ?? 0
        sample.roll = input.roll ?? 0

        // Mouth opening: inner lip box height relative to the face height.
        if let lips = boundingBox(input.innerLips) {
            let h = Float(lips.height) / faceH
            sample.jawOpen = normalize(h, calibration.mouthClosed, calibration.mouthOpen)
        }
        // Smile: outer lip width relative to the face width, plus corner lift.
        if let lips = boundingBox(input.outerLips) {
            let w = Float(lips.width) / faceW
            var smile = normalize(w, calibration.mouthNeutralWidth, calibration.mouthSmileWidth)
            if let inner = boundingBox(input.innerLips) {
                // Corners of the inner lips sit higher than the centre when smiling.
                let centre = CGPoint(x: inner.midX, y: inner.midY)
                let leftCorner = input.innerLips.min(by: { $0.x < $1.x })
                let rightCorner = input.innerLips.max(by: { $0.x < $1.x })
                if let l = leftCorner, let r = rightCorner {
                    let lift = (Float(l.y - centre.y) + Float(r.y - centre.y)) / 2 / faceH
                    smile = max(smile, normalize(lift, 0.0, 0.05))
                }
            }
            sample.smile = smile
        }

        // Blink: eye height / width ratio.
        sample.blinkLeft = blink(of: input.leftEye, calibration: calibration)
        sample.blinkRight = blink(of: input.rightEye, calibration: calibration)

        // Brow raise: distance between brow centre and eye centre.
        sample.browLeft = brow(of: input.leftBrow, eye: input.leftEye, faceHeight: faceH,
                               calibration: calibration)
        sample.browRight = brow(of: input.rightBrow, eye: input.rightEye, faceHeight: faceH,
                                calibration: calibration)

        return sample
    }

    // MARK: - Helpers

    static func boundingBox(_ points: [CGPoint]) -> CGRect? {
        guard let first = points.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func centroid(_ points: [CGPoint]) -> CGPoint? {
        guard !points.isEmpty else { return nil }
        var sx: CGFloat = 0, sy: CGFloat = 0
        for p in points { sx += p.x; sy += p.y }
        return CGPoint(x: sx / CGFloat(points.count), y: sy / CGFloat(points.count))
    }

    static func normalize(_ value: Float, _ low: Float, _ high: Float) -> Float {
        guard high > low else { return value >= high ? 1 : 0 }
        return min(max((value - low) / (high - low), 0), 1)
    }

    private static func blink(of eye: [CGPoint], calibration: Calibration) -> Float {
        guard let box = boundingBox(eye), box.width > 1e-5 else { return 0 }
        let ratio = Float(box.height / box.width)
        return 1 - normalize(ratio, calibration.eyeClosedRatio, calibration.eyeOpenRatio)
    }

    private static func brow(of brow: [CGPoint], eye: [CGPoint], faceHeight: Float,
                             calibration: Calibration) -> Float {
        guard let b = centroid(brow), let e = centroid(eye) else { return 0 }
        let d = Float(abs(b.y - e.y)) / faceHeight
        return normalize(d, calibration.browNeutral, calibration.browRaised)
    }
}

/// Turns raw hand landmarks into a `HandSample`.
public enum HandMetrics {
    public static func analyze(_ input: HandLandmarkInput) -> HandSample? {
        guard let wrist = input.wrist,
              let indexMCP = input.indexMCP,
              let middleMCP = input.middleMCP,
              let littleMCP = input.littleMCP else { return nil }

        let palm = CGPoint(x: (wrist.x + indexMCP.x + middleMCP.x + littleMCP.x) / 4,
                           y: (wrist.y + indexMCP.y + middleMCP.y + littleMCP.y) / 4)
        let scale = max(distance(wrist, middleMCP), 1e-4)

        var tipDistances: [CGFloat] = []
        for tip in [input.indexTip, input.middleTip, input.ringTip, input.littleTip] {
            if let tip { tipDistances.append(distance(tip, wrist)) }
        }
        let openness: Float
        if tipDistances.isEmpty {
            openness = 0.5
        } else {
            let mean = tipDistances.reduce(0, +) / CGFloat(tipDistances.count)
            // A fist gives ~1.0 × palm length, an open hand ~2.0 ×.
            openness = ExpressionExtractor.normalize(Float(mean / scale), 1.15, 1.9)
        }

        let roll = Float(atan2(littleMCP.y - indexMCP.y, littleMCP.x - indexMCP.x))
        let side: HandSide = palm.x < 0.5 ? .left : .right
        var hand = HandSample(side: side, position: palm, openness: openness,
                              roll: roll, confidence: input.confidence)
        if let i = input.indexTip, let m = input.middleTip, let r = input.ringTip, let l = input.littleTip {
            hand.victory = min(distance(wrist,i), distance(wrist,m)) > 1.54 * scale
                && max(distance(wrist,r), distance(wrist,l)) < 1.31 * scale
                && distance(i,m) > 0.29 * scale
        }
        return hand
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x, dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
