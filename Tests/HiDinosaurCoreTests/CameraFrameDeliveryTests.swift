import XCTest
import AVFoundation
@testable import HiDinosaurCore

/// Regression tests for the "face never detected although the camera preview works" bug.
///
/// `CameraTrackingSource` declared its frame callback with `AVCaptureVideoDataOutput` as the
/// first parameter. The protocol requirement is `AVCaptureOutput`, so Swift treated the method
/// as only "nearly matching" the optional requirement, did not expose it to Objective-C, and
/// AVFoundation found no implementation for
/// `captureOutput:didOutputSampleBuffer:fromConnection:` — zero frames were ever delivered,
/// while the session, the output connection and the preview all looked healthy.
final class CameraFrameDeliveryTests: XCTestCase {

    /// The selector AVFoundation dispatches to when a video frame arrives.
    private static let frameSelector = NSSelectorFromString(
        "captureOutput:didOutputSampleBuffer:fromConnection:")

    private static let dropSelector = NSSelectorFromString(
        "captureOutput:didDropSampleBuffer:fromConnection:")

    /// The exact failure: without a matching selector, no frame can ever be delivered.
    func testFrameCallbackIsExposedToObjectiveC() {
        let source = CameraTrackingSource()
        XCTAssertTrue(source.responds(to: Self.frameSelector),
                      "帧回调未暴露给 Objective-C，AVFoundation 永远收不到帧")
    }

    func testDropCallbackIsExposedToObjectiveC() {
        let source = CameraTrackingSource()
        XCTAssertTrue(source.responds(to: Self.dropSelector),
                      "丢帧回调未暴露给 Objective-C")
    }

    /// The trap that caused the bug: a subclass-typed first parameter makes Swift treat the
    /// method as only "nearly matching" the optional requirement, so it is not exported to
    /// Objective-C at all. Verified through the runtime rather than the type encoding, which
    /// carries no class names: a base-class parameter must make the selector visible.
    func testCallbackWithBaseOutputTypeIsExported() {
        final class BaseTyped: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
            func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                               from connection: AVCaptureConnection) {}
        }
        final class SubclassTyped: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
            func captureOutput(_ output: AVCaptureVideoDataOutput, didOutput sampleBuffer: CMSampleBuffer,
                               from connection: AVCaptureConnection) {}
        }
        XCTAssertTrue(BaseTyped().responds(to: Self.frameSelector),
                      "基类参数版本必须被导出")
        XCTAssertFalse(SubclassTyped().responds(to: Self.frameSelector),
                       "子类参数版本不会被导出 —— 这正是原 bug 的成因")
    }
}
