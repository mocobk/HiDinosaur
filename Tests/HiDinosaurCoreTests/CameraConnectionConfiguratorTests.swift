import XCTest
import AVFoundation
@testable import HiDinosaurCore

/// Regression tests for the crash that killed the app when a dinosaur was selected and the
/// camera preview appeared: `CameraPreviewView.layout()` wrote `isVideoMirrored` on a preview
/// connection whose `automaticallyAdjustsVideoMirroring` was still `true`, AVFoundation raised
/// an Objective-C exception inside AppKit's display cycle, and the process died with SIGTRAP.
final class CameraConnectionConfiguratorTests: XCTestCase {

    /// Builds a session with a video input and a preview layer attached to it, so the preview
    /// connection exists. Returns nil when the machine has no camera (CI), skipping the test.
    private func makePreviewConnection() -> AVCaptureConnection? {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        let session = AVCaptureSession()
        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        session.commitConfiguration()

        let layer = AVCaptureVideoPreviewLayer()
        layer.session = session
        return layer.connection
    }

    /// The exact precondition that used to crash: a fresh preview connection auto-adjusts.
    func testSetMirroringOnAutoAdjustingConnectionDoesNotThrow() throws {
        guard let connection = try XCTSkipIfNil(makePreviewConnection()) else { return }
        XCTAssertTrue(connection.isVideoMirroringSupported)

        // Must not raise NSInvalidArgumentException, and must not kill the process.
        let failure = CameraConnectionConfigurator.setMirroring(true, on: connection)

        XCTAssertNil(failure)
        XCTAssertFalse(connection.automaticallyAdjustsVideoMirroring)
        XCTAssertTrue(connection.isVideoMirrored)
    }

    /// `layout()` runs many times; repeated application must stay idempotent and safe.
    func testRepeatedMirroringIsIdempotent() throws {
        guard let connection = try XCTSkipIfNil(makePreviewConnection()) else { return }
        for _ in 0..<5 {
            XCTAssertNil(CameraConnectionConfigurator.setMirroring(true, on: connection))
        }
        XCTAssertTrue(connection.isVideoMirrored)

        XCTAssertNil(CameraConnectionConfigurator.setMirroring(false, on: connection))
        XCTAssertFalse(connection.isVideoMirrored)
    }

    /// A connection with no video port (session not configured yet) must be a no-op, not a crash.
    func testConnectionWithoutVideoPortIsNoOp() {
        let session = AVCaptureSession()
        let layer = AVCaptureVideoPreviewLayer()
        layer.session = session
        guard let connection = layer.connection else { return }  // nil is the normal case
        XCTAssertNil(CameraConnectionConfigurator.setMirroring(true, on: connection))
    }
}

private func XCTSkipIfNil<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T? {
    if value == nil { throw XCTSkip("当前机器没有可用摄像头，跳过") }
    return value
}
