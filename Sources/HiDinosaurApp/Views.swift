import SwiftUI
import SceneKit
import AppKit
import AVFoundation
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif
#if canImport(HiDinosaurAppShared)
import HiDinosaurAppShared
#endif

/// SceneKit view that forwards trackpad pinch, scroll and mouse-drag gestures.
final class InteractiveSCNView: SCNView {
    var onMagnify: ((CGFloat) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    var onActivity: (() -> Void)?
    var onTap: ((CGPoint) -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?

    /// Rounds the Metal layer itself. Applying a SwiftUI `.clipShape` to a Metal-backed view
    /// hides its content on screen (while off-screen snapshots still work), so the corner
    /// radius is set on the layer instead.
    func applyCornerRadius(_ radius: CGFloat) {
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = radius > 0
    }

    private var monitor: Any?
    private var press: CGPoint?
    private var stageArea: NSTrackingArea?

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === stageArea { onActivity?() }
        else { super.mouseEntered(with:event) }
    }


    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let stageArea { removeTrackingArea(stageArea); self.stageArea = nil }
        guard let window, onActivity != nil else { return }
        window.acceptsMouseMovedEvents = true
        var options:NSTrackingArea.Options = [.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect]
        if bounds.contains(convert(window.mouseLocationOutsideOfEventStream,from:nil)) {
            options.insert(.assumeInside)
        }
        let area = NSTrackingArea(rect:.zero,options:options,owner:self,userInfo:nil)
        addTrackingArea(area)
        stageArea = area
        // Observe the entire stage window, including the SwiftUI controls. A stationary
        // pointer left over the selection screen must not wake the new viewport.
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseDown,.leftMouseDragged,
                                                              .scrollWheel,.magnify,.rightMouseDown,.mouseExited]) {
            [weak self,weak window] event in
            if let self, let window, event.window === window {
                if event.type != .mouseExited || !self.bounds.contains(self.convert(event.locationInWindow,from:nil)) {
                    self.onActivity?()
                }
            }
            return event
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    override func mouseDown(with event:NSEvent) { press = event.locationInWindow }

    override func mouseUp(with event:NSEvent) {
        defer { press = nil }
        guard let press, bounds.width > 0, bounds.height > 0,
              hypot(press.x-event.locationInWindow.x,press.y-event.locationInWindow.y) < 5 else { return }
        let p = convert(event.locationInWindow,from:nil)
        let y = p.y/bounds.height
        onTap?(CGPoint(x:p.x/bounds.width,y:isFlipped ? 1-y : y))
    }

    override func magnify(with event: NSEvent) {
        onMagnify?(event.magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event.scrollingDeltaY)
    }

    /// Mouse / trackpad click-drag: rotate the stage (orbit). `deltaX` is positive to the
    /// right, `deltaY` positive upwards.
    override func mouseDragged(with event: NSEvent) {
        onDrag?(event.deltaX, event.deltaY)
    }
}

/// SceneKit view bound to the app's stage scene.
struct StageView: NSViewRepresentable {
    let scene: SCNScene
    let pointOfView: SCNNode?
    var cornerRadius: CGFloat = 0
    var onMagnify: ((CGFloat) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    var onActivity: (() -> Void)?
    var onTap: ((CGPoint) -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?

    func makeNSView(context: Context) -> InteractiveSCNView {
        let view = InteractiveSCNView()
        view.scene = scene
        view.pointOfView = pointOfView
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .black
        view.isPlaying = true
        view.rendersContinuously = true
        view.preferredFramesPerSecond = 60
        view.onMagnify = onMagnify
        view.onScroll = onScroll
        view.onActivity = onActivity
        view.onTap = onTap
        view.onDrag = onDrag
        view.applyCornerRadius(cornerRadius)
        return view
    }

    func updateNSView(_ nsView: InteractiveSCNView, context: Context) {
        if nsView.scene !== scene { nsView.scene = scene }
        if nsView.pointOfView !== pointOfView { nsView.pointOfView = pointOfView }
        nsView.onMagnify = onMagnify
        nsView.onScroll = onScroll
        nsView.onActivity = onActivity
        nsView.onTap = onTap
        nsView.onDrag = onDrag
        nsView.applyCornerRadius(cornerRadius)
    }
}

/// Green keypoint overlay for the camera preview.
///
/// Draws the face landmarks and body joints of every tracked person directly on top of the
/// mirrored preview, using the same view-space coordinates the tracking pipeline produces.
/// `PreviewGeometry` performs the aspect-fill mapping, so points stay glued to the picture.
/// The view is redrawn from the latest tracking frame; when a person (or their landmarks)
/// disappears from the frame, their points vanish on the next redraw — nothing is cached.
final class KeypointsOverlayView: NSView {

    /// One face's landmark points, in view space.
    var facePoints: [[CGPoint]] = [] { didSet { needsDisplay = true } }
    /// Face bounding boxes, in view space.
    var faceRects: [CGRect] = [] { didSet { needsDisplay = true } }
    /// Body joint points, in view space.
    var bodyJoints: [[CGPoint]] = [] { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }   // draw in top-left coordinates like PreviewGeometry

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        let green = NSColor.systemGreen
        let brightGreen = NSColor(calibratedRed: 0.15, green: 1.0, blue: 0.25, alpha: 1.0)

        // Face landmarks: small dots, one cluster per person.
        ctx.setFillColor(green.cgColor)
        for face in facePoints {
            for point in face {
                let p = PreviewGeometry.screenPoint(point, in: size)
                let rect = CGRect(x: p.x - 1.6, y: p.y - 1.6, width: 3.2, height: 3.2)
                ctx.fillEllipse(in: rect)
            }
        }

        // Face bounding boxes: thin outline.
        ctx.setStrokeColor(green.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.2)
        for rect in faceRects {
            let mapped = PreviewGeometry.screenRect(rect, in: size)
            ctx.stroke(mapped)
        }

        // Body joints: larger bright dots so body position reads at a glance.
        ctx.setFillColor(brightGreen.cgColor)
        for body in bodyJoints {
            for point in body {
                let p = PreviewGeometry.screenPoint(point, in: size)
                let rect = CGRect(x: p.x - 3.0, y: p.y - 3.0, width: 6.0, height: 6.0)
                ctx.fillEllipse(in: rect)
            }
        }
    }
}

/// Small live camera preview so the user can see their own framing.
struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession
    var overlay: PreviewOverlayData = .empty

    func makeNSView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateNSView(_ nsView: PreviewView, context: Context) {
        if nsView.previewLayer.session !== session {
            nsView.previewLayer.session = session
        }
        nsView.applyOverlay(overlay)
    }

    final class PreviewView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        private let overlayView = KeypointsOverlayView()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = previewLayer
            wantsLayer = true
            addSubview(overlayView)
            overlayView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                overlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
                overlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
                overlayView.topAnchor.constraint(equalTo: topAnchor),
                overlayView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func applyOverlay(_ data: PreviewOverlayData) {
            guard overlayView.facePoints != data.facePoints
                    || overlayView.faceRects != data.faceRects
                    || overlayView.bodyJoints != data.bodyJoints else { return }
            overlayView.facePoints = data.facePoints
            overlayView.faceRects = data.faceRects
            overlayView.bodyJoints = data.bodyJoints
        }

        override func layout() {
            super.layout()
            previewLayer.frame = bounds
            previewLayer.cornerRadius = 12
            previewLayer.masksToBounds = true
            applyMirroringIfNeeded()
        }

        /// Mirrors the preview like a mirror, matching the tracking view space.
        ///
        /// `AVCaptureConnection.isVideoMirrored` raises an Objective-C exception when
        /// `automaticallyAdjustsVideoMirroring` is still `true` — and `layout()` runs inside
        /// AppKit's display cycle, where an uncaught Objective-C exception kills the process.
        /// The connection only exists once the session has a video input, so this is applied
        /// defensively on every layout pass until it sticks.
        private func applyMirroringIfNeeded() {
            guard let connection = previewLayer.connection else { return }
            guard connection.isVideoMirroringSupported else { return }
            guard connection.automaticallyAdjustsVideoMirroring || !connection.isVideoMirrored else { return }
            if let failure = CameraConnectionConfigurator.setMirroring(true, on: connection) {
                NSLog("[HiDinosaur] 预览镜像：%@", failure)
            }
        }
    }
}

