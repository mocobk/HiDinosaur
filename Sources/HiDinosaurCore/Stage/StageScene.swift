import Foundation
#if os(macOS)
import AppKit
#endif
import SceneKit
import simd

/// Clamped zoom state for the dinosaur.
public struct ZoomController: Equatable {
    public let minScale: Float
    public let maxScale: Float
    public private(set) var scale: Float = 1

    public init(minScale: Float = 0.5, maxScale: Float = 3.0, scale: Float = 1) {
        self.minScale = minScale
        self.maxScale = maxScale
        self.scale = min(max(scale, minScale), maxScale)
    }

    @discardableResult
    public mutating func set(_ value: Float) -> Float {
        scale = min(max(value, minScale), maxScale)
        return scale
    }

    /// Multiplicative zoom, e.g. from a pinch gesture.
    @discardableResult
    public mutating func zoom(by factor: Float) -> Float {
        guard factor.isFinite, factor > 0 else { return scale }
        return set(scale * factor)
    }

    @discardableResult
    public mutating func step(_ direction: Int) -> Float {
        set(scale * (direction > 0 ? 1.15 : 1 / 1.15))
    }

    public mutating func reset() { scale = 1 }
}

/// The 3D stage: backdrop, lights, camera, ground shadow and up to three dinosaurs.
public final class StageScene {

    public let scene = SCNScene()
    public let cameraNode = SCNNode()
    /// Rig of the primary slot (slot 0). Kept for the single-person code paths.
    public private(set) var rig: DinosaurRig?
    public private(set) var theme: BackgroundTheme?
    public private(set) var backgroundSeed: UInt64 = 1
    public private(set) var backgroundImage: NSImage?
    public private(set) var zoom = ZoomController()
    /// Free 360° orbit: yaw rotates the dinosaur group, elevation orbits the camera.
    /// Both are user-driven (mouse drag) and persist until reset.
    public private(set) var orbitYaw: Float = 0
    public private(set) var orbitElevation: Float = 0
    public static let minOrbitElevation: Float = -0.35   // radians below the horizon-ish
    public static let maxOrbitElevation: Float = 1.05    // near top-down

    static let baseCameraDistance: CGFloat = 6.6

    /// Stage layout per slot: position of the rig root, scale and yaw (radians) turning the
    /// dinosaur slightly towards the centre so the group reads as one scene. Slots are
    /// stable: a dinosaur keeps its slot for as long as its person stays tracked.
    static let slotLayout: [(position: SIMD3<Float>, scale: Float, yaw: Float)] = [
        (SIMD3(0.0, 0.0, 0.30), 1.00, 0.0),
        (SIMD3(-1.42, 0.0, -0.28), 0.82, 0.24),
        (SIMD3(1.42, 0.0, -0.28), 0.82, -0.24),
    ]

    private let effects = StageEffects()
    private var garland: HolidayLights?
    private var liveSize: Float = 1
    private var targetSize: Float = 1
    private var showTime: Double = 0
    private var turnVelocity: Float = 0
    private var spinTime: Double?
    private var jumpTime: Double?
    private var danceTime: Double?
    private var beatsPerSecond: Double = 1.6
    public var isDancing: Bool { danceTime != nil }
    public private(set) var jumpHeight: Float = 0
    private var fadeStart = 0.0
    private var backdropFade: SCNNode?
    private static let guestQueue = DispatchQueue(label:"HiDinosaur.guests", qos:.userInitiated)
    private var guestToken = UUID()
    private var guests: [(rig:DinosaurRig,holder:SCNNode,arrival:Double)] = []
    private let dinoHolder = SCNNode()
    private let shadowNode = SCNNode()
    private var slotNodes: [SCNNode] = []
    private var slotRigs: [DinosaurRig?] = [nil, nil, nil]
    public var viewportAspect: CGFloat { aspect }
    private var aspect: CGFloat = 16.0 / 10.0

    public init() {
        scene.background.contents = NSColor(calibratedWhite: 0.92, alpha: 1)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = 0.1
        camera.zFar = 100
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 1.35, StageScene.baseCameraDistance)
        cameraNode.look(at: SCNVector3(0, 1.0, 0))
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNNode()
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        // Kept modest so the model palettes keep their saturation; brighter rigs washed the
        // light-palette species out to near-white.
        ambientLight.intensity = 470
        ambientLight.temperature = 6800
        ambient.light = ambientLight
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 640
        key.light = keyLight
        key.position = SCNVector3(-5, 8, 7)
        key.look(at: SCNVector3(0, 1, 0))
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.intensity = 220
        fillLight.temperature = 9000
        fill.light = fillLight
        fill.position = SCNVector3(6, 3, 4)
        fill.look(at: SCNVector3(0, 1, 0))
        scene.rootNode.addChildNode(fill)

        // Rim light from behind: separates the silhouette from the background so the model
        // does not read as flat against it.
        let rim = SCNNode()
        let rimLight = SCNLight()
        rimLight.type = .directional
        rimLight.intensity = 760
        rimLight.temperature = 7500
        rim.light = rimLight
        rim.position = SCNVector3(-2, 5, -8)
        rim.look(at: SCNVector3(0, 1, 0))
        scene.rootNode.addChildNode(rim)

        // Ground shadow blob.
        let shadow = SCNPlane(width: 2.35, height: 2.35)
        shadowNode.eulerAngles.x = -.pi / 2
        let material = SCNMaterial()
        material.lightingModel = .constant
        let space = CGColorSpaceCreateDeviceRGB()
        if let context = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
           let gradient = CGGradient(colorSpace: space, colorComponents: [0.07,0.03,0.09,0.60, 0.15,0.07,0.11,0.32, 0,0,0,0],
                                     locations: [0,0.5,1], count: 3) {
            let c = CGPoint(x: 64, y: 64)
            context.drawRadialGradient(gradient, startCenter: c, startRadius: 0,
                                       endCenter: c, endRadius: 64, options: [])
            material.diffuse.contents = context.makeImage()
        }
        material.isDoubleSided = true
        material.blendMode = .alpha
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = false
        shadow.materials = [material]
        shadowNode.geometry = shadow
        shadowNode.position = SCNVector3(0, 0.002, 0)
        shadowNode.scale = SCNVector3(1, 1, 0.62)
        shadowNode.renderingOrder = -1


        dinoHolder.name = "DinoHolder"
        scene.rootNode.addChildNode(dinoHolder)
    }

    // MARK: - Dinosaurs

    /// Replaces the whole dinosaur group. `slots` maps slot index → rig; an entry with a nil
    /// rig removes that slot's dinosaur. Rigs must be distinct instances per slot (a shared
    /// rig would be skinned twice).
    public func setDinosaurSlots(_ slots: [(index: Int, rig: DinosaurRig?)]) {
        slotRigs.compactMap { $0 }.forEach { $0.node.simdTransform = matrix_identity_float4x4 }
        slotNodes.forEach { $0.removeFromParentNode() }
        slotNodes = Array(repeating: SCNNode(), count: StageScene.slotLayout.count)
        slotRigs = Array(repeating: nil, count: StageScene.slotLayout.count)
        for (index, rig) in slots {
            guard index >= 0, index < StageScene.slotLayout.count else { continue }
            guard let rig else { continue }
            let layout = StageScene.slotLayout[index]
            let holder = SCNNode()
            holder.name = "DinoSlot\(index)"
            holder.position = SCNVector3(CGFloat(layout.position.x), CGFloat(layout.position.y),
                                         CGFloat(layout.position.z))
            holder.scale = SCNVector3(CGFloat(layout.scale), CGFloat(layout.scale), CGFloat(layout.scale))
            holder.eulerAngles = SCNVector3(0, CGFloat(layout.yaw), 0)
            holder.addChildNode(shadowNode.clone())
            rig.dressForChristmas(theme?.id == "christmas")
            holder.addChildNode(rig.node)
            dinoHolder.addChildNode(holder)
            slotNodes[index] = holder
            slotRigs[index] = rig
        }
        rig = slots.first { $0.index == 0 && $0.rig != nil }?.rig
            ?? slots.first(where: { $0.rig != nil })?.rig
        updateSizes()
        updateLens()
        applyZoom()
    }

    /// Single-dinosaur compatibility: shows one rig in the centre slot.
    public func setDinosaur(_ rig: DinosaurRig?) {
        setDinosaurSlots([(0, rig)])
    }

    /// Applies a pose to one slot's rig. Out-of-range slots are ignored.
    public func apply(pose: DinosaurPose, toSlot slot: Int) {
        guard slot >= 0, slot < slotRigs.count, let rig = slotRigs[slot] else { return }
        animate(rig, pose)
    }

    /// Applies a pose to the primary dinosaur (slot 0).
    public func apply(pose: DinosaurPose) {
        if let rig { animate(rig, pose) }
    }

    /// All slots that currently hold a rig.
    public var occupiedSlots: [Int] {
        slotRigs.enumerated().compactMap { index, rig in rig != nil ? index : nil }
    }

    /// The rig shown in one slot, for tests and diagnostics.
    public func rigInSlot(_ index: Int) -> DinosaurRig? {
        guard index >= 0, index < slotRigs.count else { return nil }
        return slotRigs[index]
    }

    /// Species shown in each occupied slot, for HUD reporting.
    public var slotSpeciesIDs: [String] {
        slotRigs.map { $0?.species.id ?? "" }
    }

    // MARK: - Zoom

    @discardableResult
    public func setZoom(_ scale: Float) -> Float {
        let clamped = zoom.set(scale)
        applyZoom()
        return clamped
    }

    @discardableResult
    public func zoom(by factor: Float) -> Float {
        let clamped = zoom.zoom(by: factor)
        applyZoom()
        return clamped
    }

    @discardableResult
    public func stepZoom(_ direction: Int) -> Float {
        let clamped = zoom.step(direction)
        applyZoom()
        return clamped
    }

    public func resetZoom() {
        zoom.reset()
        applyZoom()
    }

    /// Zoom is a camera dolly: the backdrop is a screen-space image, so the dinosaur grows
    /// while the background stays exactly the same. The camera also rises a little so the
    /// head stays in frame when zooming in. The user's orbit elevation tips the camera
    /// around the look-at point.
    private func applyZoom() {
        let z = CGFloat(zoom.scale)
        let holidayLift: CGFloat = garland == nil ? 0 : 0.175
        let distance = (StageScene.baseCameraDistance + holidayLift*2.1) / z + CGFloat(max(0,liveSize - 1)) * 1.52
        let cameraY = 1.35 + (z - 1) * 0.40 + distance * CGFloat(sin(orbitElevation))
        let cameraZ = distance * CGFloat(cos(orbitElevation))
        let lookY = 1.0 + holidayLift + (z - 1) * 0.50 + CGFloat(liveSize - 1) * 0.86 + CGFloat(jumpHeight*liveSize)*0.54
        cameraNode.position = SCNVector3(0, cameraY, cameraZ)
        cameraNode.look(at: SCNVector3(0, lookY, 0))
        dinoHolder.scale = SCNVector3(1, 1, 1)
        shadowNode.scale = SCNVector3(1, 1, 0.62)
    }

    // MARK: - Orbit (drag to rotate)

    /// Drag-rotate: `deltaYaw` spins the whole dinosaur group 360° about Y (no clamp);
    /// `deltaElevation` orbits the camera vertically (clamped so the stage stays framed).
    public func rotate(byYaw deltaYaw: Float, elevation deltaElevation: Float) {
        orbitYaw += deltaYaw
        orbitElevation = min(max(orbitElevation + deltaElevation,
                                 StageScene.minOrbitElevation),
                             StageScene.maxOrbitElevation)
        applyOrbit()
    }

    public func resetOrbit() {
        turnVelocity = 0
        spinTime = nil
        orbitYaw = 0
        orbitElevation = 0
        applyOrbit()
    }

    private func applyOrbit() {
        dinoHolder.eulerAngles = SCNVector3(0, CGFloat(orbitYaw), 0)
        applyZoom()
    }

    // MARK: - Background

    /// Blend between scenes without obscuring the characters.
    public func setBackground(theme: BackgroundTheme?, seed: UInt64) {
        if theme != nil, let image = backgroundImage { transition(from:image) }
        garland?.root.removeFromParentNode()
        garland = theme?.id == "christmas" ? HolidayLights(camera:cameraNode) : nil
        if garland == nil && effects.kind == .christmas { effects.clear() }
        self.theme = theme
        for rig in slotRigs.compactMap({$0}) + guests.map({$0.rig}) {
            rig.dressForChristmas(garland != nil)
        }
        applyZoom()
        self.backgroundSeed = seed
        renderBackground()
        setupAmbientLayer(theme: theme)
    }

    // MARK: - Ambient animation layer
    //
    // The backdrop itself is a painted image, so the "life" comes from a separate layer of
    // SceneKit content placed between the backdrop and the dinosaurs: drifting clouds,
    // theme-matched falling particles (petals / snow / embers / fireflies / sand) and
    // twinkling stars at night. Everything loops forever with SCNActions and needs no
    // per-frame CPU work.

    private var ambientNode: SCNNode?

    private func setupAmbientLayer(theme: BackgroundTheme?) {
        ambientNode?.removeFromParentNode()
        guard let theme else { return }
        let root = SCNNode()
        root.name = "Ambient"

        // --- drifting clouds (not at night)
        if ["ocean", "meadow", "desert"].contains(theme.id) {
            for (index, speed) in [0.55, 0.8, 1.1].enumerated() {
                let cloud = makeCloud(seed: UInt64(index * 97 + 13),
                                      tint: NSColor(white: 1.0, alpha: 0.34))
                let y: CGFloat = 2.6 + CGFloat(index) * 0.7
                let z: CGFloat = -4.0 - CGFloat(index) * 0.8
                cloud.position = SCNVector3(CGFloat(-5 + index * 4), y, z)
                root.addChildNode(cloud)
                // Drift sideways, wrapping around: move right 10 m over ~20-40 s, then jump back.
                let travel = SCNAction.moveBy(x: 11, y: 0, z: 0, duration: 26 / speed)
                travel.timingMode = .linear
                let wrap = SCNAction.run { node in node.position.x = -6 }
                cloud.runAction(SCNAction.repeatForever(SCNAction.sequence([travel, wrap])))
            }
        }

        // --- theme particle layer (node-based: deterministic, cheap, no emitter quirks)
        addFallingLayer(to: root, theme: theme)

        // --- twinkling stars at night
        if theme.stars {
            var rng = SeededRandom(seed: backgroundSeed &+ 7)
            for i in 0..<24 {
                let star = SCNNode()
                let size = CGFloat(rng.range(0.02, 0.045))
                star.geometry = SCNSphere(radius: size)
                star.geometry?.firstMaterial?.lightingModel = .constant
                star.geometry?.firstMaterial?.diffuse.contents = NSColor(
                    calibratedRed: 1.0, green: 0.98, blue: 0.85, alpha: 1.0)
                star.position = SCNVector3(CGFloat(rng.range(-7.0, 7.0)),
                                           CGFloat(rng.range(2.2, 5.5)),
                                           CGFloat(-4.5 - Double(i % 3)))
                root.addChildNode(star)
                let phase = Double(rng.range(0.4, 2.2))
                let dim = SCNAction.fadeOpacity(to: 0.15, duration: phase)
                let bright = SCNAction.fadeOpacity(to: 1.0, duration: phase)
                star.runAction(SCNAction.repeatForever(.sequence([.wait(duration: Double(i) * 0.13), dim, bright])))
            }
        }

        scene.rootNode.addChildNode(root)
        ambientNode = root
    }

    /// Soft cloud wisps. A translucent plane avoids overlapping sphere edges.
    private func makeCloud(seed: UInt64, tint: NSColor) -> SCNNode {
        let plane = SCNPlane(width: 3.3, height: 0.76)
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = tint
        mat.writesToDepthBuffer = false
        mat.blendMode = .alpha
        mat.transparent.contents = shadowNode.geometry?.firstMaterial?.diffuse.contents
        mat.transparencyMode = .aOne
        plane.materials = [mat]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.z = SCNFloat(sin(Double(seed)) * 0.06)
        return node
    }

    /// Theme-matched drifting specks (petals / snow / embers / fireflies / sand), built from
    /// a handful of looping SCNActions. Everything is node-based so the motion is exact and
    /// there is no emitter-orientation guesswork.
    private func addFallingLayer(to root: SCNNode, theme: BackgroundTheme) {
        var rng = SeededRandom(seed: backgroundSeed &+ 31)

        // (colour, size, count, fall behaviour)
        let spec: (color: NSColor, size: CGFloat, count: Int, rise: Bool)
        switch theme.id {
        case "christmas":
            spec = (NSColor(calibratedWhite:1,alpha:0.85),0.026,86,false)
        case "ice":
            spec = (NSColor(calibratedWhite: 1.0, alpha: 0.9), 0.045, 22, false)
        case "jungle", "meadow":
            spec = (NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.82, alpha: 0.85), 0.055, 14, false)
        case "volcano":
            spec = (NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.15, alpha: 0.9), 0.04, 18, true)
        case "desert", "savanna":
            spec = (NSColor(calibratedRed: 0.92, green: 0.80, blue: 0.55, alpha: 0.75), 0.032, 24, false)
        case "night":
            spec = (NSColor(calibratedRed: 0.85, green: 1.0, blue: 0.45, alpha: 0.9), 0.035, 12, false)
        default:
            spec = (NSColor(calibratedWhite: 1.0, alpha: 0.5), 0.04, 16, false)
        }

        let holder = SCNNode()
        holder.position = SCNVector3(0, 0, -3.6)
        for _ in 0..<spec.count {
            let speck = SCNNode(geometry: SCNSphere(radius: spec.size))
            speck.geometry?.firstMaterial?.lightingModel = .constant
            speck.geometry?.firstMaterial?.diffuse.contents = spec.color
            speck.geometry?.firstMaterial?.emission.contents = theme.id == "night" || theme.id == "volcano"
                ? spec.color : NSColor(calibratedWhite: 0, alpha: 0)
            speck.position = SCNVector3(CGFloat(rng.range(-7.0, 7.0)),
                                        CGFloat(rng.range(-2.5, 4.5)),
                                        CGFloat(rng.range(-1.5, 1.5)))
            holder.addChildNode(speck)

            // Fall (or rise for embers) from one end to the other, then wrap around. The
            // specks also sway sideways so the motion reads as drifting, not raining straight.
            let span: CGFloat = 8.0
            let duration = Double(rng.range(5.0, 9.0))
            let drift = CGFloat(rng.range(-1.2, 1.2))
            let down = SCNAction.moveBy(x: drift, y: -span, z: 0, duration: duration)
            down.timingMode = .linear
            let up = SCNAction.moveBy(x: drift, y: span, z: 0, duration: duration)
            up.timingMode = .linear
            let wrap = SCNAction.run { node in
                // SCNFloat is CGFloat on macOS and Float on iOS.
                node.position.x = SCNFloat(rng.range(-7.0, 7.0))
                node.position.y = spec.rise ? -2.5 : 4.5
            }
            let move = spec.rise ? SCNAction.sequence([up, wrap]) : SCNAction.sequence([down, wrap])
            speck.runAction(SCNAction.repeatForever(move))
            speck.runAction(SCNAction.repeatForever(
                SCNAction.sequence([.wait(duration: 0.6),
                                    .fadeOpacity(to: 0.35, duration: 0.9),
                                    .fadeOpacity(to: 1.0, duration: 0.9)])))
        }
        root.addChildNode(holder)
    }

    /// Re-renders the backdrop when the window aspect ratio changes. The theme and the seed
    /// stay the same, so the picture stays the same picture.
    public func setViewportAspect(_ newAspect: CGFloat) {
        guard newAspect > 0.2, abs(newAspect - aspect) / aspect > 0.03 else { return }
        aspect = newAspect
        updateLens()
        renderBackground()
    }

    private func updateLens() {
        // SceneKit's fieldOfView is *vertical*. On a narrow portrait phone viewport the
        // horizontal field narrows. Leave extra room for side participants.
        let baselineAspect: CGFloat = !guests.isEmpty ? 1.72 : (occupiedSlots.count > 1 ? 1.45 : 1.02)
        let tanHalfHorizontal = tan((30.0 * .pi / 180.0) / 2) * baselineAspect
        let degrees = 2 * atan(tanHalfHorizontal / max(aspect, 0.2)) * 180 / .pi
        cameraNode.camera?.fieldOfView = min(max(CGFloat(degrees), 30), 100)
    }

    private static func landscape(_ theme: BackgroundTheme, aspect: CGFloat) -> HDImage? {
        if theme.id == "christmas", let url = ResourceLocator.modelURL(named:"christmas.png"),
           let image = HDImage(contentsOf:url), let cg = PlatformImage.cgImage(image) {
            let w = min(CGFloat(cg.width),CGFloat(cg.height)*aspect)
            let h = w/aspect
            let rect = CGRect(x:(CGFloat(cg.width)-w)/2,y:(CGFloat(cg.height)-h)*0.57,width:w,height:h)
            if let part = cg.cropping(to:rect) { return HDImage(cgImage:part,size:rect.size) }
        }
        let ids = ["jungle", "volcano", "desert", "night", "ocean", "ice", "savanna", "meadow"]
        guard let i = ids.firstIndex(of: theme.id),
              let url = ResourceLocator.modelURL(named: "stages" + String(i / 4) + ".png"),
              let atlas = HDImage(contentsOf: url), let cg = PlatformImage.cgImage(atlas) else { return nil }
        let w = CGFloat(cg.width / 2), h = CGFloat(cg.height / 2)
        let width = min(w - 8, (h - 8) * aspect)
        let height = min(h - 8, width / aspect)
        let rect = CGRect(x: w * CGFloat(i % 2) + (w - width) / 2,
                          y: h * CGFloat(i / 2 % 2) + (h - height) * 0.58,
                          width: width, height: height)
        guard let cut = cg.cropping(to: rect) else { return nil }
        return HDImage(cgImage: cut, size: rect.size)
    }

    private func renderBackground() {
        guard let theme else {
            scene.background.contents = NSColor(calibratedWhite: 0.92, alpha: 1)
            backgroundImage = nil
            return
        }
        let size = CGSize(width: 1600, height: max(200, 1600 / aspect))
        let image = Self.landscape(theme, aspect: aspect)
            ?? BackgroundFactory.render(theme, seed: backgroundSeed, size: size)
        backgroundImage = image
        scene.background.contents = image
    }
}

extension StageScene {
    public var giftCenters:[CGPoint] { effects.giftCenters }
    func openGift(at point:CGPoint, byHand:Bool) -> Bool {
        effects.unwrap(at:point,time:showTime,byHand:byHand)
    }
    public var activeEffect: StageTrick? { effects.kind }
    public var hattedGuestCount: Int { guests.filter { $0.rig.holidayHat != nil }.count }
    public var guestIDs: [String] { guests.map { $0.rig.species.id } }
    public var characterScale: Float { liveSize }

    func clearShow() {
        effects.clear()
        guestToken = UUID()
        guests.forEach { $0.holder.removeFromParentNode() }
        guests = []
        targetSize = 1
        liveSize = 1
        jumpTime = nil
        danceTime = nil
        jumpHeight = 0
        slotRigs.compactMap { $0 }.forEach { $0.node.simdTransform = matrix_identity_float4x4 }
        applyZoom()
        spinTime = nil
        turnVelocity = 0
        updateSizes()
        backdropFade?.removeFromParentNode()
        backdropFade = nil
        updateLens()
    }

    func perform(_ action: StageTrick, cast: [DinosaurSpecies] = []) {
        switch action {
        case .grow: targetSize = 1.33
        case .shrink: targetSize = 0.52
        case .spin: if spinTime == nil { spinTime = showTime }
        case .jump: if jumpTime == nil { jumpTime = showTime }
        case .dance:
            if danceTime == nil {
                let tempos = ["jungle":108,"volcano":100,"desert":96,"night":68,
                              "ocean":92,"ice":78,"savanna":83,"meadow":112,"christmas":116]
                beatsPerSecond = Double(tempos[theme?.id ?? ""] ?? 96)/60
                danceTime = showTime
            }
        case .guests:
            let token = UUID()
            guestToken = token
            guests.forEach { $0.holder.removeFromParentNode() }
            guests = []
            // Separate rigs keep visitors from taking over a participant's cached skeleton.
            Self.guestQueue.async { [weak self] in
                let prepared = cast.prefix(4).compactMap { try? DinosaurRig(species:$0) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.guestToken == token else { return }
                    for (i,rig) in prepared.enumerated() {
                        let node = SCNNode()
                        node.name = "Visitor-\(i)"
                        node.addChildNode(self.shadowNode.clone())
                        rig.dressForChristmas(self.theme?.id == "christmas")
                        node.addChildNode(rig.node)
                        node.isHidden = true
                        self.dinoHolder.addChildNode(node)
                        self.guests.append((rig,node,self.showTime+Double(i)*0.26))
                    }
                    self.updateLens()
                }
            }
        case .clear: clearShow(); resetOrbit(); resetZoom()
        case .photo: break
        default: effects.launch(action, on:cameraNode, at:showTime)
        }
    }

    func updateShow(dt: Double, turn: Float) {
        let step = min(0.1,max(0,dt))
        showTime += step
        if let start = jumpTime {
            let elapsed = Float(showTime-start)
            func arc(_ t: Float) -> Float { max(0,4*t*(1-t)) }
            jumpHeight = 0.57*arc((elapsed-0.21)/0.69)+0.14*arc((elapsed-1)/0.32)
            if elapsed >= 1.54 { jumpTime = nil }
            applyZoom()
        }
        if let start = danceTime, (showTime-start)*beatsPerSecond >= 8 { danceTime = nil }
        garland?.update(time:showTime,camera:cameraNode,aspect:aspect)
        effects.update(time:showTime,camera:cameraNode,aspect:aspect)
        turnVelocity += (turn-turnVelocity)*Float(1-exp(-step/0.105))
        if abs(turnVelocity) > 0.003 {
            rotate(byYaw:turnVelocity*Float(step),elevation:0)
        }
        if let spinTime {
            func progress(_ t: Double) -> Float {
                let f = Float(max(0,min(1,(t-spinTime)/2.15)))
                return f*f*(3-2*f)
            }
            rotate(byYaw:(progress(showTime)-progress(showTime-step))*2*Float.pi,elevation:0)
            if showTime-spinTime >= 2.15 { self.spinTime = nil }
        }
        if abs(liveSize-targetSize) > 0.0001 {
            liveSize += (targetSize-liveSize)*Float(1-exp(-step/0.19))
            updateSizes()
            applyZoom()
        }
        if let old = backdropFade {
            let fraction = min(1,(showTime-fadeStart)/0.75)
            old.opacity = CGFloat(1-fraction*fraction*(3-2*fraction))
            if fraction >= 1 { old.removeFromParentNode(); backdropFade = nil }
        }
        guard !guests.isEmpty else { return }
        for (index,item) in guests.enumerated() {
            let t = Float(showTime - item.arrival)
            let side: Float = index%2 == 0 ? -1 : 1
            let phase = Float(index)*2.6
            let entry = min(1,max(0,min(t,24-t)*1.35))
            item.holder.isHidden = entry == 0
            if entry == 0 { continue }
            let offset: Float = index < 2 ? 0.74 : 1.76
            let scale = (index < 2 ? Float(0.34) : 0.42)*entry
            item.holder.simdScale = SIMD3(repeating:scale)
            item.holder.simdPosition = [side*(offset+1.4*pow(1-entry,2)+0.083*sin(phase+t*1.4)),
                                        0.072*abs(sin(5*t)), index<2 ? 1.23 : 0.93]
            item.holder.simdEulerAngles.y = -side*0.4+0.13*sin(t*2+phase)
            var pose = DinosaurPose()
            pose.walkCycle = t*1.75
            pose.walkStrength = 0.87
            pose.headYaw = sin(1.83*t+phase)*0.32
            pose.jawOpen = max(0,sin(t*2.05+phase))*0.68
            pose.armRaiseRight = max(0,sin(t*2.13))
            pose.armSwingRight = sin(t*7)
            pose.tailSwing = sin(t*3+phase)
            pose.blinkLeft = sin(t*1.93+phase)>0.99 ? 1 : 0
            pose.blinkRight = pose.blinkLeft
            animate(item.rig, pose, mirror:side)
        }
        if showTime-(guests.last?.arrival ?? showTime) >= 24 {
            guests.forEach { $0.holder.removeFromParentNode() }
            guests = []
            updateLens()
        }
    }

    // Animate the rig only. Its sibling shadow stays on the ground throughout a jump.
    private func animate(_ rig: DinosaurRig, _ input: DinosaurPose, mirror: Float = 1) {
        var pose = input
        var x: Float = 0, y = jumpHeight, squash: Float = 1, twist: Float = 0
        if let start = danceTime {
            let beat = Float((showTime-start)*beatsPerSecond)
            let blend = min(1,max(0,min(beat,8-beat)*2))
            let phase = beat*Float.pi
            let sway = sin(phase)*mirror
            let step = sin(phase*2)
            let punch = 0.5+0.5*cos(phase*2)
            func mix(_ a: Float, _ b: Float) -> Float { a+(b-a)*blend }
            x = 0.2*sway*blend
            y += 0.105*step*step*blend
            twist = 0.31*cos(phase)*blend*mirror
            pose.bodyLean = mix(input.bodyLean,0.94*sway)
            pose.headRoll = mix(input.headRoll,-0.25*sway)
            pose.headPitch = mix(input.headPitch,0.18*step)
            pose.tailSwing = mix(input.tailSwing,-cos(phase))
            pose.armRaiseLeft = mix(input.armRaiseLeft,0.56+0.44*sway)
            pose.armRaiseRight = mix(input.armRaiseRight,0.56-0.44*sway)
            pose.armSwingLeft = mix(input.armSwingLeft,0.9*step)
            pose.armSwingRight = mix(input.armSwingRight,-0.9*step)
            pose.walkStrength = mix(input.walkStrength,0.98)
            pose.walkCycle = beat*0.5
            pose.bodyBounce = mix(input.bodyBounce,0.5-punch)
        }
        if let start = jumpTime {
            let t = Float(showTime-start)
            func dip(_ center: Float, _ radius: Float) -> Float {
                let f = max(0,1-abs(t-center)/radius)
                return f*f*(3-2*f)
            }
            let crouch = 0.15*dip(0.115,0.11)+0.16*dip(0.95,0.09)+0.055*dip(1.375,0.105)
            squash = 1-crouch+0.064*dip(0.285,0.15)
            let up = min(1,jumpHeight*2.7)
            pose.headPitch += up*0.21-crouch
            pose.armRaiseLeft = max(pose.armRaiseLeft,up)
            pose.armRaiseRight = max(pose.armRaiseRight,up)
            pose.walkStrength *= 1-up
        }
        let width = 1/sqrt(squash)
        rig.node.simdPosition = [x,y,0]
        rig.node.simdScale = [width,squash,width]
        rig.node.simdEulerAngles.y = twist
        rig.apply(pose)
    }

    private func updateSizes() {
        for i in occupiedSlots {
            let size = Self.slotLayout[i].scale * liveSize
            slotNodes[i].simdScale = SIMD3(repeating:size)
        }
    }

    private func transition(from image: HDImage) {
        backdropFade?.removeFromParentNode()
        let h = 40*tan((cameraNode.camera?.fieldOfView ?? 30)*CGFloat.pi/360)
        let plane = SCNPlane(width:h*aspect,height:h)
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = image
        mat.writesToDepthBuffer = false
        plane.materials = [mat]
        let node = SCNNode(geometry:plane)
        node.position.z = -20
        node.renderingOrder = -5
        cameraNode.addChildNode(node)
        fadeStart = showTime
        backdropFade = node
    }
}
