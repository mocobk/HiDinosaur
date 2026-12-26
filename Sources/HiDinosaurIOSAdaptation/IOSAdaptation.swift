import Foundation
import CoreGraphics

/// Pure, UIKit-free policies used by the iOS app for layout, orientation and lifecycle.
///
/// Keeping these as pure functions means the same decisions can be asserted by the headless
/// `hidinosaur-ios-e2e` runner on a Mac (where no iOS simulator runtime is required), while
/// the iOS app calls exactly the same functions at runtime.
public enum IOSLayoutPolicy {
    /// `horizontalSizeClass`: 1 = compact (UIUserInterfaceSizeClassCompact), 2 = regular.
    public static func isCompact(width: CGFloat, horizontalSizeClass: Int) -> Bool {
        horizontalSizeClass == 1 || width < 700
    }

    public static func previewSize(compact: Bool) -> CGSize {
        compact ? CGSize(width: 110, height: 82) : CGSize(width: 160, height: 120)
    }

    // MARK: "Quiet Glass" chrome metrics

    /// One circular control diameter. Matches `IOSChrome.control(_:)` in the iOS app.
    public static func control(_ compact: Bool) -> CGFloat { compact ? 38 : 44 }

    public static func toolCapsuleWidth(compact: Bool) -> CGFloat {
        5 * control(compact) + 4 * 3 + 6      // 5 icons, 4 hairline dividers, capsule padding
    }

    public static func zoomCapsuleWidth(compact: Bool) -> CGFloat {
        3 * control(compact) + 44 + 3 + 6     // − / + / reset, value label, divider, padding
    }

    /// Estimated fraction of the screen covered by painted chrome in the steady state,
    /// worst case with the camera preview visible. Used as an acceptance criterion for
    /// "controls must not occlude the stage". Permission card (modal state) excluded.
    public static func chromeFootprint(width: CGFloat, height: CGFloat, compact: Bool) -> CGFloat {
        guard width > 0, height > 0 else { return 0 }
        let c: CGFloat = control(compact)
        let back: CGFloat = c * c
        let tools: CGFloat = toolCapsuleWidth(compact: compact) * c
        let title: CGFloat = compact ? 0 : 200 * 38        // title pill on iPad
        let status: CGFloat = compact ? 0 : 260 * 30        // status pill on iPad only
        let size: CGSize = previewSize(compact: compact)
        let preview: CGFloat = size.width * size.height
        let zoom: CGFloat = zoomCapsuleWidth(compact: compact) * c
        let hintWidth: CGFloat = min(width - (compact ? 24 : 40), 460)
        let hint: CGFloat = hintWidth * 38
        let total: CGFloat = back + tools + title + status + preview + zoom + hint
        return total / (width * height)
    }

    /// Footprint of the previous design (stacked top rows, vertical zoom rail, tall hint
    /// bar), for regression comparison only. About 31% on an iPhone portrait screen.
    public static func legacyChromeFootprint(width: CGFloat, height: CGFloat,
                                             compact: Bool) -> CGFloat {
        guard width > 0, height > 0 else { return 0 }
        let topRows = width * 38 + 210 * 26 + (width - 24) * 44
        let rail: CGFloat = 50 * (compact ? 350 : 390)
        let hint = min(width - 24, 460) * 100
        let oldPreview: CGFloat = compact ? 120 * 90 : 200 * 150
        return (topRows + rail + hint + oldPreview) / (width * height)
    }

    /// Backdrop aspect ratio: portrait phones are much taller than the 16:10 Mac window.
    public static func stageAspect(width: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 16.0 / 10.0 }
        return width / height
    }
}

/// Camera-orientation and permission recovery policy, expressed without UIKit so it can be
/// verified headlessly. `interfaceRawValue` follows `UIInterfaceOrientation.rawValue`.
public enum IOSCameraPolicy {
    /// Recovery actions offered for a camera state.
    public static func recoveryActions(permissionDenied: Bool, restricted: Bool,
                                       unavailable: Bool) -> [String] {
        if permissionDenied || restricted { return ["openSettings", "retry", "demoMode"] }
        if unavailable { return ["retry"] }
        return []
    }

    /// A foreground transition must re-check authorization and restart the input source;
    /// iOS can revoke camera permission while the app is in the background.
    public static func shouldReevaluateAuthorizationOnForeground(mode: String) -> Bool {
        mode == "interacting"
    }
}

public enum IOSLifecyclePolicy {
    public static func shouldStopCapture(phase: String) -> Bool { phase == "background" }
    public static func shouldResumeCapture(phase: String) -> Bool { phase == "active" }
}
