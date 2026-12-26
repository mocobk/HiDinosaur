import Foundation
import CoreGraphics

/// One face observation, already converted to *view space*:
/// normalised image coordinates, origin bottom-left, **mirrored** like a selfie preview
/// (x = 0 is the left edge of the screen, x = 1 the right edge).
public struct FaceSample: Equatable {
    public var isPresent: Bool = false
    /// Radians. Positive turns the face towards the right of the screen.
    public var yaw: Float = 0
    /// Radians. Positive looks up.
    public var pitch: Float = 0
    /// Radians. Positive tilts the head towards the right of the screen.
    public var roll: Float = 0
    /// 0 = closed mouth, 1 = wide open.
    public var jawOpen: Float = 0
    /// 0 = neutral, 1 = broad smile.
    public var smile: Float = 0
    /// 0 = open, 1 = closed. "Left"/"right" refer to the screen.
    public var blinkLeft: Float = 0
    public var blinkRight: Float = 0
    /// 0 = neutral, 1 = raised.
    public var browLeft: Float = 0
    public var browRight: Float = 0
    /// Face bounding box in view space.
    public var boundingBox: CGRect = .zero
    public var confidence: Float = 0
    /// Landmark points for the camera-preview overlay, in view space (mirrored,
    /// origin bottom-left). Empty when the source does not provide them.
    public var landmarks: [CGPoint] = []

    public init() {}
}

/// Named body joints, in view space. Names refer to **screen** sides (the mirrored view),
/// so "left" is on the left of the screen.
public enum BodyJoint: String, Equatable, CaseIterable {
    case nose, neck
    case shoulderLeft, shoulderRight
    case elbowLeft, elbowRight
    case wristLeft, wristRight
    case hipLeft, hipRight
    case kneeLeft, kneeRight
    case ankleLeft, ankleRight
}

public struct BodyJointSample: Equatable {
    public var joint: BodyJoint
    public var position: CGPoint
    public var confidence: Float

    public init(joint: BodyJoint, position: CGPoint, confidence: Float) {
        self.joint = joint
        self.position = position
        self.confidence = confidence
    }
}

/// One detected body (multiple people supported).
public struct BodySample: Equatable {
    public var joints: [BodyJointSample] = []
    public var confidence: Float = 0

    public init(joints: [BodyJointSample], confidence: Float = 0) {
        self.joints = joints
        self.confidence = confidence
    }

    public func position(of joint: BodyJoint) -> CGPoint? {
        joints.first { $0.joint == joint }?.position
    }

    /// Mean position of the torso joints, or the first joint when the torso is incomplete.
    public var centre: CGPoint? {
        let torso = joints.filter {
            [.neck, .shoulderLeft, .shoulderRight, .hipLeft, .hipRight].contains($0.joint)
        }
        let points = torso.map(\.position)
        return ExpressionExtractor.centroid(points) ?? joints.first?.position
    }
}

/// Which side of the screen a hand was seen on.
public enum HandSide: String, Equatable {
    case left, right
}

public struct HandSample: Equatable {
    public var side: HandSide
    /// Palm centre in view space (origin bottom-left, mirrored).
    public var position: CGPoint
    /// 0 = fist, 1 = fully open hand.
    public var openness: Float
    /// Index and middle extended, ring and little finger folded.
    public var victory = false
    /// Radians, palm roll.
    public var roll: Float
    public var confidence: Float

    public init(side: HandSide, position: CGPoint, openness: Float, roll: Float, confidence: Float) {
        self.side = side
        self.position = position
        self.openness = openness
        self.roll = roll
        self.confidence = confidence
    }
}

/// One tracking result.
public struct TrackingFrame: Equatable {
    /// Dimensions after AVCapture rotation, before aspect-fill cropping.
    public var imageSize: CGSize?
    var cameraRevision: Int?
    public var timestamp: TimeInterval
    /// All detected faces (multi-person). Sorted front-to-back by the source.
    public var faces: [FaceSample]
    /// All detected bodies, one per person where available.
    public var bodies: [BodySample]
    public var hands: [HandSample]
    /// Capture → result latency in milliseconds, when the source can measure it.
    public var latencyMs: Double?

    /// The primary face: the first detected one. Kept for the single-person code paths.
    public var face: FaceSample? { faces.first }

    public init(timestamp: TimeInterval, face: FaceSample?, hands: [HandSample], latencyMs: Double? = nil) {
        self.timestamp = timestamp
        self.faces = face.map { [$0] } ?? []
        self.bodies = []
        self.hands = hands
        self.latencyMs = latencyMs
    }

    /// Full multi-person initialiser.
    public init(timestamp: TimeInterval, faces: [FaceSample], bodies: [BodySample],
                hands: [HandSample], latencyMs: Double? = nil) {
        self.timestamp = timestamp
        self.faces = faces
        self.bodies = bodies
        self.hands = hands
        self.latencyMs = latencyMs
    }

    public static func empty(at timestamp: TimeInterval) -> TrackingFrame {
        TrackingFrame(timestamp: timestamp, face: nil, hands: [])
    }
}

/// Anything that can produce tracking frames (real camera + Vision, or a mock).
public protocol TrackingSource: AnyObject {
    var onFrame: ((TrackingFrame) -> Void)? { get set }
    var isRunning: Bool { get }
    func start()
    func stop()
}

/// Raw landmark input for `ExpressionExtractor`, independent of Vision so that it can be
/// unit tested. All points are in view space (mirrored, origin bottom-left).
public struct FaceLandmarkInput {
    public var boundingBox: CGRect
    public var yaw: Float?
    public var pitch: Float?
    public var roll: Float?
    public var innerLips: [CGPoint]
    public var outerLips: [CGPoint]
    public var leftEye: [CGPoint]      // screen-left eye
    public var rightEye: [CGPoint]     // screen-right eye
    public var leftBrow: [CGPoint]
    public var rightBrow: [CGPoint]
    public var nose: [CGPoint]
    public var faceContour: [CGPoint]
    public var confidence: Float

    public init(boundingBox: CGRect,
                yaw: Float? = nil, pitch: Float? = nil, roll: Float? = nil,
                innerLips: [CGPoint] = [], outerLips: [CGPoint] = [],
                leftEye: [CGPoint] = [], rightEye: [CGPoint] = [],
                leftBrow: [CGPoint] = [], rightBrow: [CGPoint] = [],
                nose: [CGPoint] = [], faceContour: [CGPoint] = [],
                confidence: Float = 1) {
        self.boundingBox = boundingBox
        self.yaw = yaw
        self.pitch = pitch
        self.roll = roll
        self.innerLips = innerLips
        self.outerLips = outerLips
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftBrow = leftBrow
        self.rightBrow = rightBrow
        self.nose = nose
        self.faceContour = faceContour
        self.confidence = confidence
    }
}

/// Raw hand landmark input for `HandMetrics`.
public struct HandLandmarkInput {
    public var wrist: CGPoint?
    public var indexMCP: CGPoint?
    public var middleMCP: CGPoint?
    public var littleMCP: CGPoint?
    public var thumbTip: CGPoint?
    public var indexTip: CGPoint?
    public var middleTip: CGPoint?
    public var ringTip: CGPoint?
    public var littleTip: CGPoint?
    public var confidence: Float

    public init(wrist: CGPoint? = nil, indexMCP: CGPoint? = nil, middleMCP: CGPoint? = nil,
                littleMCP: CGPoint? = nil, thumbTip: CGPoint? = nil, indexTip: CGPoint? = nil,
                middleTip: CGPoint? = nil, ringTip: CGPoint? = nil, littleTip: CGPoint? = nil,
                confidence: Float = 1) {
        self.wrist = wrist
        self.indexMCP = indexMCP
        self.middleMCP = middleMCP
        self.littleMCP = littleMCP
        self.thumbTip = thumbTip
        self.indexTip = indexTip
        self.middleTip = middleTip
        self.ringTip = ringTip
        self.littleTip = littleTip
        self.confidence = confidence
    }
}
