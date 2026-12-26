import Foundation
#if os(macOS)
import AppKit
#endif
import CoreGraphics

/// Deterministic RNG so that a background can be reproduced exactly (used by tests and by the
/// "background stays stable" requirement).
public struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    public mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2685821657736338717
    }

    public mutating func nextUnit() -> CGFloat {
        CGFloat(next() >> 11) / CGFloat(1 << 53)
    }

    public mutating func range(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        lo + (hi - lo) * nextUnit()
    }
}

/// One background style.
public struct BackgroundTheme: Equatable {
    public let id: String
    public let nameZh: String
    public let skyTop: NSColor
    public let skyBottom: NSColor
    public let sun: NSColor?
    public let sunPosition: CGPoint
    public let sunRadius: CGFloat
    public let hills: [NSColor]
    public let ground: NSColor
    public let groundShade: NSColor
    public let decoration: Decoration
    public let stars: Bool

    public enum Decoration: String {
        case palms, volcano, cacti, stars, ice, acacia, rocks, flowers, none
    }

    public init(id: String, nameZh: String, skyTop: NSColor, skyBottom: NSColor,
                sun: NSColor?, sunPosition: CGPoint = CGPoint(x: 0.78, y: 0.82),
                sunRadius: CGFloat = 0.06, hills: [NSColor], ground: NSColor,
                groundShade: NSColor, decoration: Decoration, stars: Bool = false) {
        self.id = id
        self.nameZh = nameZh
        self.skyTop = skyTop
        self.skyBottom = skyBottom
        self.sun = sun
        self.sunPosition = sunPosition
        self.sunRadius = sunRadius
        self.hills = hills
        self.ground = ground
        self.groundShade = groundShade
        self.decoration = decoration
        self.stars = stars
    }
}

/// Theme catalogue and procedural fallback for missing landscape textures.
public enum BackgroundFactory {

    public static let themes: [BackgroundTheme] = [
        BackgroundTheme(id: "jungle", nameZh: "丛林",
                        skyTop: color(0.36, 0.72, 0.86), skyBottom: color(0.86, 0.95, 0.80),
                        sun: color(1.0, 0.96, 0.72), hills: [color(0.45, 0.72, 0.52), color(0.30, 0.60, 0.42), color(0.20, 0.48, 0.34)],
                        ground: color(0.34, 0.56, 0.30), groundShade: color(0.24, 0.42, 0.24),
                        decoration: .palms),
        BackgroundTheme(id: "volcano", nameZh: "火山",
                        skyTop: color(0.28, 0.16, 0.24), skyBottom: color(0.93, 0.52, 0.30),
                        sun: color(1.0, 0.62, 0.30), sunPosition: CGPoint(x: 0.24, y: 0.74), sunRadius: 0.08,
                        hills: [color(0.42, 0.24, 0.26), color(0.32, 0.18, 0.22), color(0.22, 0.13, 0.18)],
                        ground: color(0.26, 0.17, 0.18), groundShade: color(0.16, 0.10, 0.12),
                        decoration: .volcano),
        BackgroundTheme(id: "desert", nameZh: "沙漠",
                        skyTop: color(0.32, 0.62, 0.92), skyBottom: color(0.99, 0.86, 0.62),
                        sun: color(1.0, 0.95, 0.78), hills: [color(0.93, 0.76, 0.52), color(0.87, 0.66, 0.42), color(0.78, 0.56, 0.34)],
                        ground: color(0.88, 0.68, 0.42), groundShade: color(0.74, 0.54, 0.32),
                        decoration: .cacti),
        BackgroundTheme(id: "night", nameZh: "星夜",
                        skyTop: color(0.05, 0.07, 0.20), skyBottom: color(0.22, 0.26, 0.50),
                        sun: color(0.96, 0.96, 0.88), sunPosition: CGPoint(x: 0.76, y: 0.80), sunRadius: 0.05,
                        hills: [color(0.18, 0.22, 0.42), color(0.13, 0.16, 0.34), color(0.09, 0.11, 0.26)],
                        ground: color(0.12, 0.16, 0.30), groundShade: color(0.07, 0.09, 0.20),
                        decoration: .stars, stars: true),
        BackgroundTheme(id: "ocean", nameZh: "海岸",
                        skyTop: color(0.30, 0.62, 0.95), skyBottom: color(0.80, 0.93, 0.99),
                        sun: color(1.0, 0.97, 0.80), hills: [color(0.42, 0.74, 0.88), color(0.30, 0.62, 0.80), color(0.24, 0.52, 0.70)],
                        ground: color(0.94, 0.87, 0.66), groundShade: color(0.82, 0.72, 0.52),
                        decoration: .rocks),
        BackgroundTheme(id: "ice", nameZh: "冰原",
                        skyTop: color(0.52, 0.74, 0.94), skyBottom: color(0.92, 0.97, 1.0),
                        sun: color(1.0, 1.0, 0.95), hills: [color(0.80, 0.90, 0.98), color(0.68, 0.82, 0.94), color(0.56, 0.72, 0.88)],
                        ground: color(0.90, 0.95, 1.0), groundShade: color(0.74, 0.84, 0.94),
                        decoration: .ice),
        BackgroundTheme(id: "savanna", nameZh: "落日草原",
                        skyTop: color(0.42, 0.26, 0.48), skyBottom: color(0.99, 0.68, 0.34),
                        sun: color(1.0, 0.80, 0.42), sunPosition: CGPoint(x: 0.30, y: 0.62), sunRadius: 0.09,
                        hills: [color(0.62, 0.40, 0.32), color(0.48, 0.30, 0.26), color(0.36, 0.22, 0.20)],
                        ground: color(0.74, 0.56, 0.30), groundShade: color(0.56, 0.40, 0.22),
                        decoration: .acacia),
        BackgroundTheme(id: "meadow", nameZh: "花田",
                        skyTop: color(0.34, 0.66, 0.96), skyBottom: color(0.86, 0.95, 1.0),
                        sun: color(1.0, 0.98, 0.84), hills: [color(0.56, 0.80, 0.56), color(0.44, 0.72, 0.48), color(0.34, 0.62, 0.40)],
                        ground: color(0.42, 0.68, 0.36), groundShade: color(0.30, 0.54, 0.28),
                        decoration: .flowers),
        BackgroundTheme(id:"christmas", nameZh:"圣诞小镇",
                        skyTop:color(0.036,0.085,0.32),skyBottom:color(0.25,0.67,0.86),
                        sun:color(1,0.89,0.5),hills:[color(0.4,0.62,0.78),color(0.12,0.36,0.48)],
                        ground:color(0.92,0.96,1),groundShade:color(0.58,0.72,0.94),
                        decoration:.ice,stars:true),
    ]

    /// Picks a theme at random. `excluding` avoids repeating the previous background when the
    /// user switches dinosaurs.
    public static func pick(excluding excludedID: String?,
                            using generator: inout some RandomNumberGenerator) -> BackgroundTheme {
        let pool = themes.filter { $0.id != excludedID }
        let candidates = pool.isEmpty ? themes : pool
        let index = Int(generator.next(upperBound: UInt64(candidates.count)))
        return candidates[index]
    }

    public static func theme(id: String) -> BackgroundTheme? {
        themes.first { $0.id == id }
    }

    // MARK: - Rendering

    public static func render(_ theme: BackgroundTheme, seed: UInt64,
                              size: CGSize = CGSize(width: 2048, height: 1280)) -> NSImage {
        let width = max(Int(size.width), 16)
        let height = max(Int(size.height), 16)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(size: size)
        }
        var rng = SeededRandom(seed: seed)
        let w = CGFloat(width), h = CGFloat(height)
        let horizon = h * 0.40

        // Sky
        let skyGradient = CGGradient(colorsSpace: colorSpace,
                                     colors: [theme.skyBottom.cgColor, theme.skyTop.cgColor] as CFArray,
                                     locations: [0, 1])!
        ctx.drawLinearGradient(skyGradient,
                               start: CGPoint(x: 0, y: horizon),
                               end: CGPoint(x: 0, y: h),
                               options: [])

        // Stars
        if theme.stars {
            for _ in 0..<90 {
                let x = rng.range(0, w)
                let y = rng.range(horizon + h * 0.05, h)
                let r = rng.range(0.8, 2.4)
                ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: rng.range(0.4, 0.95)).cgColor)
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
            }
        }

        // Sun / moon
        if let sun = theme.sun {
            let cx = theme.sunPosition.x * w
            let cy = theme.sunPosition.y * h
            let r = theme.sunRadius * min(w, h)
            let glow = CGGradient(colorsSpace: colorSpace,
                                  colors: [sun.withAlphaComponent(0.55).cgColor,
                                           sun.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 1])!
            ctx.drawRadialGradient(glow,
                                   startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                                   endCenter: CGPoint(x: cx, y: cy), endRadius: r * 3.2,
                                   options: [])
            ctx.setFillColor(sun.cgColor)
            ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        }

        // Clouds
        ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: theme.stars ? 0.10 : 0.55).cgColor)
        for _ in 0..<5 {
            let cx = rng.range(0, w)
            let cy = rng.range(horizon + h * 0.25, h * 0.92)
            let cw = rng.range(w * 0.08, w * 0.22)
            let ch = cw * 0.28
            for k in 0..<3 {
                let ox = CGFloat(k) * cw * 0.28 - cw * 0.28
                ctx.fillEllipse(in: CGRect(x: cx + ox, y: cy - ch / 2, width: cw * 0.6, height: ch))
            }
        }

        // Hills, back to front
        for (i, hillColor) in theme.hills.enumerated() {
            let baseY = horizon + h * CGFloat(0.10 - Double(i) * 0.035)
            let amplitude = h * CGFloat(0.09 - Double(i) * 0.02)
            let frequency = CGFloat(1.2 + Double(i) * 0.9)
            let phase = rng.range(0, CGFloat.pi * 2)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: horizon - 2))
            var x: CGFloat = 0
            while x <= w {
                let t = x / w
                let y = baseY + amplitude * sin(t * frequency * .pi * 2 + phase)
                    + amplitude * 0.35 * sin(t * frequency * 5.1 + phase * 1.7)
                path.addLine(to: CGPoint(x: x, y: y))
                x += max(w / 240, 2)
            }
            path.addLine(to: CGPoint(x: w, y: horizon - 2))
            path.closeSubpath()
            ctx.setFillColor(hillColor.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }

        // Ground
        let groundGradient = CGGradient(colorsSpace: colorSpace,
                                        colors: [theme.groundShade.cgColor, theme.ground.cgColor] as CFArray,
                                        locations: [0, 1])!
        ctx.drawLinearGradient(groundGradient,
                               start: CGPoint(x: 0, y: 0),
                               end: CGPoint(x: 0, y: horizon),
                               options: [])

        // Decorations
        drawDecorations(theme, ctx: ctx, rng: &rng, w: w, h: h, horizon: horizon)

        // Soft vignette so the dinosaur reads clearly against the backdrop.
        let vignette = CGGradient(colorsSpace: colorSpace,
                                  colors: [NSColor(calibratedWhite: 0, alpha: 0).cgColor,
                                           NSColor(calibratedWhite: 0, alpha: 0.22).cgColor] as CFArray,
                                  locations: [0.55, 1])!
        ctx.drawRadialGradient(vignette,
                               startCenter: CGPoint(x: w / 2, y: h / 2), startRadius: 0,
                               endCenter: CGPoint(x: w / 2, y: h / 2), endRadius: max(w, h) * 0.75,
                               options: [])

        guard let cgImage = ctx.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cgImage, size: CGSize(width: width, height: height))
    }

    private static func drawDecorations(_ theme: BackgroundTheme, ctx: CGContext,
                                        rng: inout SeededRandom, w: CGFloat, h: CGFloat,
                                        horizon: CGFloat) {
        switch theme.decoration {
        case .palms:
            for _ in 0..<6 {
                let x = rng.range(w * 0.03, w * 0.97)
                let baseY = horizon * rng.range(0.55, 0.95)
                let height = h * rng.range(0.16, 0.28)
                ctx.setStrokeColor(color(0.18, 0.36, 0.22).cgColor)
                ctx.setLineWidth(max(w * 0.004, 2))
                ctx.move(to: CGPoint(x: x, y: baseY))
                ctx.addQuadCurve(to: CGPoint(x: x + height * 0.12, y: baseY + height),
                                 control: CGPoint(x: x - height * 0.08, y: baseY + height * 0.6))
                ctx.strokePath()
                ctx.setFillColor(color(0.16, 0.42, 0.24).cgColor)
                for k in 0..<5 {
                    let angle = CGFloat(k) * 0.55 - 1.1
                    let tip = CGPoint(x: x + height * 0.12 + cos(angle) * height * 0.42,
                                      y: baseY + height + sin(angle) * height * 0.24)
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: x + height * 0.12, y: baseY + height))
                    path.addQuadCurve(to: tip,
                                      control: CGPoint(x: (x + tip.x) / 2, y: baseY + height + height * 0.16))
                    path.addQuadCurve(to: CGPoint(x: x + height * 0.12, y: baseY + height),
                                      control: CGPoint(x: (x + tip.x) / 2, y: baseY + height + height * 0.02))
                    ctx.addPath(path)
                    ctx.fillPath()
                }
            }
        case .volcano:
            let cx = w * rng.range(0.55, 0.75)
            let baseY = horizon * 0.95
            let peakY = horizon + h * 0.26
            let halfWidth = w * 0.22
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx - halfWidth, y: baseY))
            path.addLine(to: CGPoint(x: cx - halfWidth * 0.18, y: peakY))
            path.addLine(to: CGPoint(x: cx + halfWidth * 0.18, y: peakY))
            path.addLine(to: CGPoint(x: cx + halfWidth, y: baseY))
            path.closeSubpath()
            ctx.setFillColor(color(0.20, 0.12, 0.14).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
            ctx.setFillColor(color(1.0, 0.45, 0.18).cgColor)
            let lava = CGMutablePath()
            lava.move(to: CGPoint(x: cx - halfWidth * 0.18, y: peakY))
            lava.addLine(to: CGPoint(x: cx + halfWidth * 0.18, y: peakY))
            lava.addLine(to: CGPoint(x: cx + halfWidth * 0.10, y: peakY - h * 0.06))
            lava.addLine(to: CGPoint(x: cx, y: peakY - h * 0.10))
            lava.addLine(to: CGPoint(x: cx - halfWidth * 0.10, y: peakY - h * 0.06))
            lava.closeSubpath()
            ctx.addPath(lava)
            ctx.fillPath()
        case .cacti:
            for _ in 0..<5 {
                let x = rng.range(w * 0.04, w * 0.96)
                let baseY = horizon * rng.range(0.5, 0.95)
                let height = h * rng.range(0.10, 0.20)
                let width = height * 0.22
                ctx.setFillColor(color(0.24, 0.52, 0.30).cgColor)
                ctx.fill(CGRect(x: x - width / 2, y: baseY, width: width, height: height))
                ctx.fill(CGRect(x: x - width * 1.6, y: baseY + height * 0.35, width: width * 0.7, height: height * 0.35))
                ctx.fill(CGRect(x: x + width * 0.9, y: baseY + height * 0.5, width: width * 0.7, height: height * 0.3))
            }
        case .stars, .none, .rocks:
            for _ in 0..<7 {
                let x = rng.range(w * 0.03, w * 0.97)
                let y = horizon * rng.range(0.35, 0.9)
                let rw = w * rng.range(0.02, 0.06)
                let rh = rw * rng.range(0.35, 0.6)
                ctx.setFillColor(theme.groundShade.withAlphaComponent(0.75).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - rw / 2, y: y - rh / 2, width: rw, height: rh))
            }
        case .ice:
            for _ in 0..<8 {
                let x = rng.range(w * 0.03, w * 0.97)
                let baseY = horizon * rng.range(0.6, 0.98)
                let height = h * rng.range(0.10, 0.24)
                let halfWidth = height * 0.28
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x - halfWidth, y: baseY))
                path.addLine(to: CGPoint(x: x, y: baseY + height))
                path.addLine(to: CGPoint(x: x + halfWidth, y: baseY))
                path.closeSubpath()
                ctx.setFillColor(color(0.86, 0.94, 1.0).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }
        case .acacia:
            for _ in 0..<4 {
                let x = rng.range(w * 0.06, w * 0.94)
                let baseY = horizon * rng.range(0.6, 0.95)
                let height = h * rng.range(0.14, 0.22)
                ctx.setStrokeColor(color(0.24, 0.15, 0.12).cgColor)
                ctx.setLineWidth(max(w * 0.004, 2))
                ctx.move(to: CGPoint(x: x, y: baseY))
                ctx.addLine(to: CGPoint(x: x + height * 0.06, y: baseY + height * 0.75))
                ctx.strokePath()
                ctx.setFillColor(color(0.20, 0.30, 0.18).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - height * 0.55, y: baseY + height * 0.68,
                                           width: height * 1.2, height: height * 0.28))
            }
        case .flowers:
            let palette = [color(1.0, 0.85, 0.35), color(0.96, 0.45, 0.62),
                           color(0.98, 0.98, 0.98), color(0.62, 0.52, 0.96)]
            for _ in 0..<70 {
                let x = rng.range(0, w)
                let y = horizon * rng.range(0.15, 0.95)
                let r = w * rng.range(0.003, 0.007)
                ctx.setFillColor(palette[Int(rng.next(upperBound: UInt64(palette.count)))].cgColor)
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: r * 2, height: r * 2))
            }
        }
    }

    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}
