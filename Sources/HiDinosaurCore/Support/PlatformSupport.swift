import Foundation
import CoreGraphics
import ImageIO
import AVFoundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Cross-platform surface for the handful of AppKit types the Mac implementation used.
///
/// `HiDinosaurCore` was originally macOS-only and used `NSColor` / `NSImage` throughout the
/// rendering code (background painting, SceneKit material contents, off-screen snapshots).
/// Rather than rewriting ~40 call sites — and thereby risking a Mac regression — iOS aliases
/// those names to their UIKit counterparts and adds the small set of AppKit-style initialisers
/// the code expects. Everything below is additive: the macOS branch still uses real AppKit.
#if os(iOS)
public typealias NSColor = UIColor
public typealias NSImage = UIImage

public extension UIColor {
    /// AppKit's `srgbRed:green:blue:alpha:` maps to UIKit's calibrated-sRGB initializer.
    convenience init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// AppKit's device-white spelling; UIKit's `white:alpha:` is the equivalent.
    convenience init(calibratedWhite white: CGFloat, alpha: CGFloat) {
        self.init(white: white, alpha: alpha)
    }

    convenience init(calibratedRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

public extension UIImage {
    /// AppKit allows creating an empty image of a given size (used as a benign failure
    /// fallback by `BackgroundFactory`). UIKit has no equivalent initializer.
    convenience init(size: CGSize) {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: max(size.width, 1),
                                                            height: max(size.height, 1)))
        let image = renderer.image { _ in }
        if let cg = image.cgImage {
            self.init(cgImage: cg)
        } else {
            self.init()
        }
    }

    /// AppKit's `NSImage(cgImage:size:)`; UIKit derives the point size from scale.
    convenience init(cgImage: CGImage, size: CGSize) {
        let scale = cgImage.width > 0 ? CGFloat(cgImage.width) / max(size.width, 1) : 1
        self.init(cgImage: cgImage, scale: max(scale, 1), orientation: .up)
    }

    convenience init?(contentsOf url: URL) {
        self.init(contentsOfFile: url.path)
    }

    /// Source-compatibility shim: AppKit code reads `tiffRepresentation` to get bytes out
    /// of an image. On iOS the equivalent lossless payload is PNG.
    var tiffRepresentation: Data? { pngData() }
}
#endif

/// Platform-neutral image encoding / decoding used by shared UI and test harnesses.
public enum PlatformImage {
    public static func cgImage(_ image: HDImage) -> CGImage? {
        #if os(iOS)
        return image.cgImage
        #else
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    public static func pngData(_ image: HDImage) -> Data? {
        guard let cg = cgImage(image) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cg, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

#if os(iOS)
public typealias HDImage = UIImage
public typealias HDColor = UIColor
#else
public typealias HDImage = NSImage
public typealias HDColor = NSColor
#endif

/// System-facing operations that differ between macOS and iOS.
public enum PlatformSupport {
    /// Opens the app's privacy settings. iOS only supports the app settings page; the
    /// macOS-specific deep link into System Settings › Privacy › Camera has no iOS equivalent.
    public static func openPrivacySettings() {
        #if os(iOS)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        #else
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
        NSWorkspace.shared.open(url)
        #endif
    }

    /// UIInterfaceOrientation and AVCaptureVideoOrientation agree on the
    /// two landscape values. UIDeviceOrientation has the opposite order.
    public static func videoOrientation(from interfaceOrientation: Int) -> AVCaptureVideoOrientation {
        // The SDK's open enum also accepts .unknown (0) and other invalid values.
        guard (1...4).contains(interfaceOrientation) else { return .portrait }
        return AVCaptureVideoOrientation(rawValue:interfaceOrientation) ?? .portrait
    }

    /// Audio session setup. On iOS, AVAudioPlayer needs an active playback session before it
    /// will reliably produce sound (and the ring/silent switch is otherwise respected in a
    /// way the Mac version never had to consider).
    public static func configureAudioSession() {
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback,
                                                            mode: .default,
                                                            options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            NSLog("[HiDinosaur] 音频会话配置失败：%@", error.localizedDescription)
        }
        #endif
    }
}

/// Both lenses face the player. AVCapture rotates the two connections alike.
/// Only the preview pixels are mirrored. Vision converts each point once.
public struct StageCameraLayout: Equatable {
    public let orientation: AVCaptureVideoOrientation
    public let previewMirrored = true
    public let outputMirrored = false
    public let visionMirrored = true
    public let visionOrientation: CGImagePropertyOrientation = .up

    public init(interfaceRawValue: Int) {
        orientation = PlatformSupport.videoOrientation(from:interfaceRawValue)
    }

    #if os(iOS)
    public func apply(to connection: AVCaptureConnection, preview: Bool) {
        if connection.isVideoOrientationSupported && connection.videoOrientation != orientation {
            connection.videoOrientation = orientation
        }
        if let reason = CameraConnectionConfigurator.setMirroring(preview ? previewMirrored : outputMirrored, on:connection) {
            NSLog("[HiDinosaur] 相机镜像配置失败 %@",reason)
        }
    }
    #endif
}
