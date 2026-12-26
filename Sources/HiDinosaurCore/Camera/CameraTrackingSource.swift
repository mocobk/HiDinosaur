import Foundation
import AVFoundation
import CoreMedia
import QuartzCore

/// Anything that can act as the live camera input. `CameraTrackingSource` is the real
/// implementation; tests inject a fake to exercise the permission / unavailable paths.
public protocol CameraControlling: AnyObject {
    var onFrame: ((TrackingFrame) -> Void)? { get set }
    var onStateChange: ((CameraTrackingSource.State) -> Void)? { get set }
    var isRunning: Bool { get }
    func start()
    func stop()
    func selectDevice(id: String)
}

/// Camera + Vision pipeline.
///
/// Handles the three failure modes the product has to survive:
/// * camera permission not granted (denied / restricted / not yet asked)
/// * camera unavailable (no device, device busy, device unplugged while running)
/// * face or hands leaving the frame (Vision simply returns nothing — no crash, no error state)
public final class CameraTrackingSource: NSObject, TrackingSource, CameraControlling {

    public enum State: Equatable {
        case idle
        case starting
        case running
        case permissionDenied
        case permissionRestricted
        /// No usable camera device.
        case unavailable(String)
        /// The session failed while running.
        case failed(String)
    }

    public var onFrame: ((TrackingFrame) -> Void)?
    public var onStateChange: ((State) -> Void)?
    public private(set) var isRunning = false
    public private(set) var state: State = .idle {
        didSet {
            guard state != oldValue else { return }
            let s = state
            DispatchQueue.main.async { [weak self] in self?.onStateChange?(s) }
        }
    }

    /// Preferred device unique id; nil picks the built-in front camera.
    public var preferredDeviceID: String?
    #if os(iOS)
    private var layout = StageCameraLayout(interfaceRawValue:1) // sessionQueue
    private let revisionLock = NSLock()
    private var requestedRevision = 0
    private var videoRevision = 0 // videoQueue
    private var visionOrientation: CGImagePropertyOrientation = .up
    var frameRevision: Int { revisionLock.withLock { requestedRevision } }

    public func updateLayout(_ next:StageCameraLayout) {
        let revision = revisionLock.withLock { requestedRevision += 1; return requestedRevision }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.layout = next
            self.applyVideoLayout(revision:revision)
        }
    }

    private func applyVideoLayout(revision:Int) {
        guard let connection = output.connection(with:.video) else { return }
        let next = layout
        next.apply(to:connection,preview:false)
        // Drain queued detections before accepting gestures from the new view.
        videoQueue.async { [weak self] in
            self?.tracker.resetCalibration()
            self?.tracker.mirrors = next.visionMirrored
            self?.visionOrientation = next.visionOrientation
            self?.videoRevision = revision
        }
    }
    #endif
    public let session = AVCaptureSession()
    public private(set) var activeDevice: AVCaptureDevice?

    private let tracker: VisionTracker
    private let sessionQueue = DispatchQueue(label: "hidinosaur.camera.session")
    private let videoQueue = DispatchQueue(label: "hidinosaur.camera.video", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private var isConfigured = false
    private var isProcessing = false
    private let processingLock = NSLock()

    public init(tracker: VisionTracker = VisionTracker()) {
        self.tracker = tracker
        super.init()
        #if os(iOS)
        session.automaticallyConfiguresApplicationAudioSession = false
        #endif
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionRuntimeError(_:)),
            name: .AVCaptureSessionRuntimeError, object: session)
        NotificationCenter.default.addObserver(
            self, selector: #selector(deviceDisconnected(_:)),
            name: .AVCaptureDeviceWasDisconnected, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(sessionInterrupted(_:)),
            name: .AVCaptureSessionWasInterrupted, object: session)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Devices

    public static func availableDevices() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        #if os(macOS)
        if #available(macOS 14.0, *) {
            types.append(.external)
            types.append(.continuityCamera)
        }
        #else
        // Continuity Camera is a macOS-only device type. iPadOS 17+ can enumerate an
        // externally attached camera (e.g. over USB-C); iPhone cannot.
        if #available(iOS 17.0, *) {
            types.append(.external)
        }
        #endif
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: types,
                                                         mediaType: .video,
                                                         position: .unspecified)
        return discovery.devices
    }

    public static func authorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    public static func openPrivacySettings() {
        PlatformSupport.openPrivacySettings()
    }

    /// Re-checks authorization while the app is running. On iOS the user can revoke camera
    /// access in Settings and return to the app; no notification is delivered for that, so
    /// this must be called on every foreground entry.
    @discardableResult
    public func reevaluateAuthorization() -> Bool {
        switch CameraTrackingSource.authorizationStatus() {
        case .denied:
            if state != .permissionDenied { state = .permissionDenied }
            return false
        case .restricted:
            if state != .permissionRestricted { state = .permissionRestricted }
            return false
        default:
            return true
        }
    }

    // MARK: - Lifecycle

    // A pending system permission response may outlive the stage that asked for it.
    private let requestLock = NSLock()
    private var requested = false
    private var wantsCamera: Bool {
        get { requestLock.withLock { requested } }
        set { requestLock.withLock { requested = newValue } }
    }

    public func start() {
        guard !isRunning else { return }
        wantsCamera = true
        switch CameraTrackingSource.authorizationStatus() {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            state = .starting
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self, self.wantsCamera else { return }
                if granted {
                    self.configureAndStart()
                } else {
                    self.state = .permissionDenied
                }
            }
        case .denied:
            state = .permissionDenied
        case .restricted:
            state = .permissionRestricted
        @unknown default:
            state = .unavailable("无法确定摄像头权限状态")
        }
    }

    public func stop() {
        wantsCamera = false
        isRunning = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.isRunning = false
            if !self.wantsCamera { self.state = .idle }
        }
    }

    /// Switches to another camera while running.
    public func selectDevice(id: String) {
        #if os(iOS)
        revisionLock.withLock { requestedRevision += 1 }
        #endif
        preferredDeviceID = id
        guard isRunning else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.isConfigured = false
            self.configureAndStart()
        }
    }

    // MARK: - Configuration

    private func configureAndStart() {
        sessionQueue.async { [weak self] in
            guard let self, self.wantsCamera else { return }
            if self.state != .starting { self.state = .starting }

            let devices = CameraTrackingSource.availableDevices()
            guard !devices.isEmpty else {
                self.state = .unavailable("未检测到可用的摄像头，请连接摄像头后重试")
                return
            }
            let device: AVCaptureDevice? = {
                if let id = self.preferredDeviceID, let d = devices.first(where: { $0.uniqueID == id }) {
                    return d
                }
                if let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
                    return front
                }
                return devices.first
            }()
            guard let device else {
                self.state = .unavailable("未检测到可用的摄像头，请连接摄像头后重试")
                return
            }

            if !self.isConfigured || self.activeDevice?.uniqueID != device.uniqueID {
                self.session.beginConfiguration()
                self.session.inputs.forEach { self.session.removeInput($0) }
                self.session.outputs.forEach { self.session.removeOutput($0) }

                if self.session.canSetSessionPreset(.hd1280x720) {
                    self.session.sessionPreset = .hd1280x720
                } else if self.session.canSetSessionPreset(.high) {
                    self.session.sessionPreset = .high
                }

                // Ask for 60 fps where the device supports it. The default is often 30 fps,
                // which halves the tracking rate and makes fast head turns look steppy even
                // with perfect smoothing. Lower resolutions trade sharpness for latency; 720p
                // is the sweet spot for Vision's face + hand requests.
                if let range = device.activeFormat.videoSupportedFrameRateRanges
                    .max(by: { $0.maxFrameRate < $1.maxFrameRate }),
                   range.minFrameRate <= 60, range.maxFrameRate >= 60 {
                    do {
                        try device.lockForConfiguration()
                        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
                        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 60)
                        device.unlockForConfiguration()
                    } catch {
                        // Not fatal: 30 fps still works, just less smoothly.
                    }
                }

                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    guard self.session.canAddInput(input) else {
                        self.session.commitConfiguration()
                        self.state = .unavailable("摄像头 \(device.localizedName) 无法被当前应用使用")
                        return
                    }
                    self.session.addInput(input)
                } catch {
                    self.session.commitConfiguration()
                    self.state = .unavailable("无法打开摄像头 \(device.localizedName)：\(error.localizedDescription)")
                    return
                }

                self.output.alwaysDiscardsLateVideoFrames = true
                self.output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ]
                self.output.setSampleBufferDelegate(self, queue: self.videoQueue)
                guard self.session.canAddOutput(self.output) else {
                    self.session.commitConfiguration()
                    self.state = .unavailable("无法创建摄像头视频输出")
                    return
                }
                self.session.addOutput(self.output)
                if let connection = self.output.connection(with: .video) {
                    // Tracking works on the unmirrored frame; the preview view mirrors itself.
                    // Routed through the configurator because AVFoundation raises an
                    // Objective-C exception here when the connection still auto-adjusts.
                    if let failure = CameraConnectionConfigurator.setMirroring(false, on: connection) {
                        NSLog("[HiDinosaur] 输出镜像：%@", failure)
                    }
                }
                self.session.commitConfiguration()
                self.activeDevice = device
                self.isConfigured = true
                TrackingDiagnostics.note(
                    "configured: device=\(device.localizedName) inputs=\(self.session.inputs.count) "
                    + "outputs=\(self.session.outputs.count) "
                    + "videoConn=\(self.output.connection(with: .video) != nil) "
                    + "connEnabled=\(self.output.connection(with: .video)?.isEnabled ?? false) "
                    + "delegate=\(self.output.sampleBufferDelegate != nil)")
            }

            guard self.wantsCamera else { return }
            #if os(iOS)
            self.applyVideoLayout(revision:self.frameRevision)
            #endif
            self.session.startRunning()
            self.isRunning = self.session.isRunning
            TrackingDiagnostics.note(
                "startRunning: sessionRunning=\(self.session.isRunning) "
                + "preset=\(self.session.sessionPreset.rawValue)")
            if self.session.isRunning {
                self.state = .running
            } else {
                self.state = .failed("摄像头启动失败，可能正被其他应用占用")
            }
        }
    }

    // MARK: - Notifications

    @objc private func sessionRuntimeError(_ note: Notification) {
        let message = (note.userInfo?[AVCaptureSessionErrorKey] as? AVError)?.localizedDescription
            ?? "摄像头运行时错误"
        isRunning = false
        state = .failed("摄像头不可用：\(message)")
    }

    @objc private func deviceDisconnected(_ note: Notification) {
        guard let device = note.object as? AVCaptureDevice,
              device.uniqueID == activeDevice?.uniqueID else { return }
        isRunning = false
        state = .unavailable("摄像头 \(device.localizedName) 已断开连接")
    }

    @objc private func sessionInterrupted(_ note: Notification) {
        guard isRunning else { return }
        state = .failed("摄像头被其他应用占用或系统中断")
    }
}

// MARK: - Frame delivery

extension CameraTrackingSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Frame delivery callback.
    ///
    /// The first parameter must be declared as `AVCaptureOutput`, exactly as the protocol
    /// requires. Declaring it as the `AVCaptureVideoDataOutput` subclass makes the signature
    /// "nearly match" the optional requirement, so Swift does not expose it to Objective-C:
    /// AVFoundation then finds no implementation for
    /// `captureOutput:didOutputSampleBuffer:fromConnection:` and never delivers a single frame,
    /// while the session, the output connection and the preview all look perfectly healthy.
    public func captureOutput(_ output: AVCaptureOutput,
                              didOutput sampleBuffer: CMSampleBuffer,
                              from connection: AVCaptureConnection) {
        TrackingDiagnostics.count("captureOutput.called")
        guard isRunning else {
            TrackingDiagnostics.count("captureOutput.dropped.notRunning")
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            TrackingDiagnostics.count("captureOutput.dropped.noPixelBuffer")
            return
        }

        // Drop the frame if the previous one is still being analysed: this keeps the
        // dinosaur in sync with the user instead of building up a queue of stale frames.
        processingLock.lock()
        if isProcessing {
            processingLock.unlock()
            TrackingDiagnostics.count("captureOutput.dropped.busy")
            return
        }
        isProcessing = true
        processingLock.unlock()

        defer {
            processingLock.lock()
            isProcessing = false
            processingLock.unlock()
        }

        let captureTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let now = CACurrentMediaTime()
        #if os(iOS)
        guard videoRevision == frameRevision else { return }
        let orientation = visionOrientation
        #else
        let orientation = CGImagePropertyOrientation.up
        #endif
        var frame = tracker.process(pixelBuffer: pixelBuffer,
                                    orientation: orientation,
                                    timestamp: now,
                                    captureTime: captureTime.isFinite ? captureTime : nil)
        frame.imageSize = CGSize(width:CVPixelBufferGetWidth(pixelBuffer),height:CVPixelBufferGetHeight(pixelBuffer))
        #if os(iOS)
        frame.cameraRevision = videoRevision
        #endif
        TrackingDiagnostics.count("captureOutput.delivered",
                                 "face=\(frame.face != nil) hands=\(frame.hands.count)")
        onFrame?(frame)
    }

    /// Frames AVFoundation discarded because the delivery queue was busy. Logged so a silent
    /// "no face detected" caused by drops is distinguishable from a detector failure.
    public func captureOutput(_ output: AVCaptureOutput,
                              didDrop sampleBuffer: CMSampleBuffer,
                              from connection: AVCaptureConnection) {
        TrackingDiagnostics.count("captureOutput.didDrop")
    }
}
