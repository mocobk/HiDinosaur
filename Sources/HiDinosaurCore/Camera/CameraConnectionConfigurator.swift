import AVFoundation
import Foundation
#if canImport(HiDinosaurAVSafety)
import HiDinosaurAVSafety
#endif

/// Safe configuration of `AVCaptureConnection` properties.
///
/// AVFoundation raises Objective-C exceptions for connection mutations that are not allowed in
/// the connection's current state — most notably `isVideoMirrored`, which throws
/// `NSInvalidArgumentException: Cannot be set when automaticallyAdjustsVideoMirroring is YES`.
/// Swift cannot catch Objective-C exceptions, so such a throw inside an AppKit layout pass
/// terminates the process (`EXC_BREAKPOINT` / `SIGTRAP`) instead of being recoverable.
///
/// Every mutation here therefore (1) checks the documented precondition first and (2) runs
/// inside `AVSafetyPerform`, so a violation degrades to a returned error string rather than a
/// crash.
public enum CameraConnectionConfigurator {

    /// Sets video mirroring on `connection`, or returns why it could not be set.
    ///
    /// - Returns: `nil` on success (or when the value is already correct / not supported),
    ///   otherwise a human-readable reason.
    @discardableResult
    public static func setMirroring(_ mirrored: Bool,
                                    on connection: AVCaptureConnection) -> String? {
        guard connection.isVideoMirroringSupported else {
            // Nothing to do: the connection cannot mirror at all (e.g. no video port attached
            // yet). This is a normal transient state, not an error.
            return nil
        }
        // Contract: `isVideoMirrored` may only be written while automatic adjustment is off.
        // Reading the flag and turning it off is itself safe; only the mirrored write throws.
        var failure: String?
        let exception = AVSafetyPerform {
            if connection.automaticallyAdjustsVideoMirroring {
                connection.automaticallyAdjustsVideoMirroring = false
            }
            if connection.isVideoMirrored != mirrored {
                connection.isVideoMirrored = mirrored
            }
        }
        if let exception {
            failure = "设置视频镜像失败：\(exception)"
        }
        return failure
    }
}
