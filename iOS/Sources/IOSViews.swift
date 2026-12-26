import SwiftUI
import SceneKit
import UIKit
import AVFoundation
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif

// MARK: - Stage view (touch gestures)

/// SceneKit view with one-finger orbit drag and two-finger pinch zoom. UIKit recognizers are
/// used instead of SwiftUI gestures so that they stay attached to the Metal-backed view and
/// do not fight SwiftUI's hit testing for the HUD above it.
final class InteractiveSCNView: SCNView {
    var onTap: ((CGPoint) -> Void)?
    var onPinch: ((CGFloat) -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onAspect: ((CGSize) -> Void)?

    private var lastPan = CGPoint.zero

    func installGestures() {
        addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(tapped(_:))))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.minimumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        addGestureRecognizer(pinch)
    }

    @objc private func tapped(_ sender:UITapGestureRecognizer) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let p = sender.location(in:self)
        onTap?(CGPoint(x:p.x/bounds.width,y:1-p.y/bounds.height))
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let t = recognizer.translation(in: self)
        if recognizer.state == .began { lastPan = .zero }
        if recognizer.state == .changed {
            // NSEvent's deltaY is positive upwards; UIKit's translation y is positive down.
            onDrag?(t.x - lastPan.x, -(t.y - lastPan.y))
            lastPan = t
        }
        if recognizer.state == .ended || recognizer.state == .cancelled { lastPan = .zero }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .changed, recognizer.scale > 0, recognizer.scale.isFinite else { return }
        onPinch?(CGFloat(recognizer.scale))
        recognizer.scale = 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, bounds.height > 0 { onAspect?(bounds.size) }
    }
}

struct IOSStageView: UIViewRepresentable {
    let scene: SCNScene
    let pointOfView: SCNNode?
    var onTap: ((CGPoint) -> Void)?
    var onPinch: ((CGFloat) -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onAspect: ((CGSize) -> Void)?

    func makeUIView(context: Context) -> InteractiveSCNView {
        let view = InteractiveSCNView()
        view.scene = scene
        view.pointOfView = pointOfView
        view.allowsCameraControl = false
        view.backgroundColor = .black
        view.isPlaying = true
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60
        view.onTap = onTap
        view.onPinch = onPinch
        view.onDrag = onDrag
        view.onAspect = onAspect
        view.installGestures()
        return view
    }

    func updateUIView(_ view: InteractiveSCNView, context: Context) {
        if view.scene !== scene { view.scene = scene }
        if view.pointOfView !== pointOfView { view.pointOfView = pointOfView }
        view.onTap = onTap
        view.onPinch = onPinch
        view.onDrag = onDrag
        view.onAspect = onAspect
    }
}

// MARK: - Camera preview + keypoint overlay

/// Green landmark overlay drawn on top of the mirrored camera preview, using the same
/// aspectFill mapping as the Mac version (`PreviewGeometry`).
final class IOSKeypointsOverlayView: UIView {
    var facePoints: [[CGPoint]] = [] { didSet { setNeedsDisplay() } }
    var imageSize = PreviewGeometry.frameSize { didSet { setNeedsDisplay() } }
    var faceRects: [CGRect] = [] { didSet { setNeedsDisplay() } }
    var bodyJoints: [[CGPoint]] = [] { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let size = bounds.size
        ctx.setFillColor(UIColor.systemGreen.cgColor)
        for face in facePoints {
            for point in face {
                let p = PreviewGeometry.screenPoint(point, in: size, frameSize:imageSize)
                ctx.fillEllipse(in: CGRect(x: p.x - 1.6, y: p.y - 1.6, width: 3.2, height: 3.2))
            }
        }
        ctx.setStrokeColor(UIColor.systemGreen.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.2)
        for rect in faceRects {
            ctx.stroke(PreviewGeometry.screenRect(rect, in: size, frameSize:imageSize))
        }
        ctx.setFillColor(UIColor(red: 0.15, green: 1.0, blue: 0.25, alpha: 1).cgColor)
        for body in bodyJoints {
            for point in body {
                let p = PreviewGeometry.screenPoint(point, in: size, frameSize:imageSize)
                ctx.fillEllipse(in: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))
            }
        }
    }
}

struct IOSCameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var overlay: PreviewOverlayData = .empty
    var layout: StageCameraLayout

    func makeUIView(context: Context) -> PreviewContainer {
        let view = PreviewContainer()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewContainer, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
        view.applyOverlay(overlay)
        view.cameraLayout = layout
    }

    final class PreviewContainer: UIView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        private let overlayView = IOSKeypointsOverlayView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.addSublayer(previewLayer)
            addSubview(overlayView)
            clipsToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            previewLayer.frame = bounds
            syncConnection()
            overlayView.frame = bounds
        }

        func applyOverlay(_ data: PreviewOverlayData) {
            if overlayView.imageSize != data.imageSize { overlayView.imageSize = data.imageSize }
            guard overlayView.facePoints != data.facePoints
                    || overlayView.faceRects != data.faceRects
                    || overlayView.bodyJoints != data.bodyJoints else { return }
            overlayView.facePoints = data.facePoints
            overlayView.faceRects = data.faceRects
            overlayView.bodyJoints = data.bodyJoints
        }

        var cameraLayout = StageCameraLayout(interfaceRawValue:1) {
            didSet { syncConnection() }
        }

        private func syncConnection() {
            if let connection = previewLayer.connection {
                cameraLayout.apply(to:connection,preview:true)
            }
        }
    }
}
