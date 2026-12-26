import Foundation
#if os(macOS)
import AppKit
#endif
import SceneKit
import Metal

/// Renders a SceneKit scene off-screen (no window required). Used by the E2E runner and the
/// probe tool so that visual output can be verified in automation.
public final class OffscreenRenderer {
    public let renderer: SCNRenderer
    public let size: CGSize

    public init?(size: CGSize = CGSize(width: 960, height: 720)) {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        self.renderer = SCNRenderer(device: device, options: nil)
        self.size = size
    }

    @discardableResult
    public func snapshot(scene: SCNScene, pointOfView: SCNNode?, atTime: TimeInterval = 0) -> NSImage? {
        renderer.scene = scene
        renderer.pointOfView = pointOfView
        return renderer.snapshot(atTime: atTime,
                                 with: size,
                                 antialiasingMode: .multisampling4X)
    }

    public static func write(_ image: HDImage, to url: URL) throws {
        // ImageIO works on both platforms; the old NSBitmapImageRep path was AppKit-only.
        guard let png = PlatformImage.pngData(image) else {
            throw NSError(domain: "OffscreenRenderer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法编码 PNG"])
        }
        try png.write(to: url)
    }
}
