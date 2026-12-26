import SwiftUI

// MARK: - "Quiet Glass" design system
//
// The interaction screen is a 3D stage, not a form. Chrome follows the iOS light-glass
// language: frosted white material, near-black SF Symbols, one control size, one hairline,
// one blue accent. Every control is a 38/44 pt circle or a capsule that contains circles —
// no mixed borderedProminent pills, no text-only buttons, no stacked translucent panels.
// Forcing the glass light (rather than using the system's adaptive material alone) keeps
// dark symbols legible over both light (ice) and dark (night) backdrops while shrinking
// the HUD footprint to a few edge-anchored rows.

enum IOSChrome {
    /// Whitening layer over `ultraThinMaterial`: forces a light frosted surface even when
    /// the system material would go dark over the night backdrop, so dark symbols stay
    /// readable on every theme.
    static let glass = Color.white.opacity(0.72)
    /// Soft outer highlight + dark hairline for a glass edge that reads on any backdrop.
    static let highlight = Color.white.opacity(0.85)
    static let hairline = Color.black.opacity(0.14)
    static let icon = Color.dinoInk
    static let dim = Color(white: 0.14).opacity(0.56)
    static let active = Color.jungle
    static let divider = Color.black.opacity(0.12)

    static func control(_ compact: Bool) -> CGFloat { compact ? 38 : 44 }
    static func symbol(_ compact: Bool) -> CGFloat { compact ? 16 : 18 }

    /// Square-cornered continuous radius used by capsules and the permission card.
    static let cardRadius: CGFloat = 22
}

struct GlassBackground<S: Shape>: View {
    let shape: S
    var body: some View {
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(IOSChrome.glass))
            .overlay(shape.stroke(IOSChrome.highlight, lineWidth: 1))
            .overlay(shape.stroke(IOSChrome.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
    }
}

/// One circular icon control. Used for buttons and as a `Menu` label so both share
/// exactly the same visual language and touch target.
struct GlassCircleLabel: View {
    let icon: String
    var active: Bool = false
    var compact: Bool = true
    var dimmed: Bool = false

    var body: some View {
        let size = IOSChrome.control(compact)
        Image(systemName: icon)
            .font(.system(size: IOSChrome.symbol(compact), weight: .semibold))
            .foregroundStyle(dimmed ? IOSChrome.dim : (active ? IOSChrome.active : IOSChrome.icon))
            .frame(width: size, height: size)
            .background(GlassBackground(shape: Circle()))
            .contentShape(Circle())
    }
}

/// Subtle press feedback shared by every glass control.
struct GlassPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7),
                       value: configuration.isPressed)
    }
}

struct GlassCircleButton: View {
    let icon: String
    let label: String
    var active: Bool = false
    var compact: Bool = true
    var disabled: Bool = false
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassCircleLabel(icon: icon, active: active, compact: compact, dimmed: disabled)
        }
        .buttonStyle(GlassPressStyle())
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityValue(value ?? "")
    }
}

/// Capsule that groups circular icon controls with hairline dividers.
struct GlassToolCapsule<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 3)
            .padding(.vertical, 3)
            .background(GlassBackground(shape: Capsule()))
    }
}

struct GlassDivider: View {
    var body: some View {
        Capsule()
            .fill(IOSChrome.divider)
            .frame(width: 0.75, height: 18)
            .padding(.horizontal, 1)
    }
}

/// Small dark-glass text pill used for status, hints and toasts.
struct GlassTextPill<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 7) { content }
            .font(.caption.weight(.medium))
            .foregroundStyle(IOSChrome.icon)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(GlassBackground(shape: Capsule()))
    }
}

/// Compact monospaced numeric readout inside a glass capsule.
struct GlassValueLabel: View {
    let text: String
    var compact: Bool = true

    var body: some View {
        Text(text)
            .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(IOSChrome.dim)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: compact ? 34 : 42)
    }
}
