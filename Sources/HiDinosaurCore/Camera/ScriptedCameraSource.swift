import Foundation

/// A camera stand-in with a scripted state, used by automated tests and by the app's
/// `--autotest` mode to exercise the permission / unavailable / interrupted paths without
/// touching the real camera or the system permission database.
public final class ScriptedCameraSource: CameraControlling {
    public var onFrame: ((TrackingFrame) -> Void)?
    public var onStateChange: ((CameraTrackingSource.State) -> Void)?
    public private(set) var isRunning = false
    /// State reported when `start()` is called.
    public var stateOnStart: CameraTrackingSource.State = .idle
    /// Frames pushed after `start()` (used to simulate a face leaving the frame).
    public var framesOnStart: [TrackingFrame] = []

    public init(stateOnStart: CameraTrackingSource.State = .idle) {
        self.stateOnStart = stateOnStart
    }

    public func start() {
        isRunning = true
        onStateChange?(stateOnStart)
        for frame in framesOnStart { onFrame?(frame) }
    }

    public func stop() {
        isRunning = false
        onStateChange?(.idle)
    }

    public func selectDevice(id: String) {}

    /// Pushes a frame as if it came from the camera.
    public func emit(_ frame: TrackingFrame) {
        onFrame?(frame)
    }
}
