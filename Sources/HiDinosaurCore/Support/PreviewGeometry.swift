import Foundation
import CoreGraphics

/// Maps tracked (view-space) points onto the camera-preview picture-in-picture.
///
/// The tracking pipeline works in view space: normalised frame coordinates, origin at the
/// bottom-left, **mirrored** like a selfie preview. The preview layer (`AVCaptureVideo-
/// PreviewLayer`, `videoGravity = .resizeAspectFill`) shows the same mirrored frame scaled
/// to fill the preview rectangle and cropped at the longer side.
///
/// The mapping is therefore pure arithmetic, which makes it testable headlessly: the E2E
/// runner asserts exact screen positions for corners and centres.
public enum PreviewGeometry {

    /// The camera frame size the tracking pipeline is configured for (720p, 16:9). Both
    /// fallback presets keep the 16:9 aspect, so only the scale changes.
    public static let frameSize = CGSize(width: 1280, height: 720)

    /// Converts one view-space point (0…1, origin bottom-left, mirrored) into preview-view
    /// coordinates (origin top-left, in points).
    ///
    /// - Parameters:
    ///   - point: tracked point in view space.
    ///   - viewSize: size of the preview view in points.
    ///   - frameSize: pixel size of the camera frame.
    public static func screenPoint(_ point: CGPoint,
                                   in viewSize: CGSize,
                                   frameSize: CGSize = PreviewGeometry.frameSize) -> CGPoint {
        guard viewSize.width > 0, viewSize.height > 0,
              frameSize.width > 0, frameSize.height > 0 else { return .zero }
        let scale = max(viewSize.width / frameSize.width, viewSize.height / frameSize.height)
        let dx = (viewSize.width - frameSize.width * scale) / 2
        let dy = (viewSize.height - frameSize.height * scale) / 2
        let x = dx + point.x * frameSize.width * scale
        let yFromBottom = dy + point.y * frameSize.height * scale
        return CGPoint(x: x, y: viewSize.height - yFromBottom)
    }

    /// Maps a view-space rect to the preview view (origin top-left).
    public static func screenRect(_ rect: CGRect,
                                  in viewSize: CGSize,
                                  frameSize: CGSize = PreviewGeometry.frameSize) -> CGRect {
        let tl = screenPoint(CGPoint(x: rect.minX, y: rect.maxY), in: viewSize, frameSize: frameSize)
        let br = screenPoint(CGPoint(x: rect.maxX, y: rect.minY), in: viewSize, frameSize: frameSize)
        return CGRect(x: min(tl.x, br.x), y: min(tl.y, br.y),
                      width: abs(br.x - tl.x), height: abs(br.y - tl.y))
    }
}
