import Foundation
import AppKit
import AVFoundation
import CoreGraphics
import CoreVideo
import SceneKit
import simd
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

// Demo recorder.
//
// Drives the real production pipeline (Vision → ExpressionExtractor → PoseMapper →
// PoseSmoother → DinosaurRig → StageScene) and renders the app's 3D stage off-screen, then
// composites an operation demo into an MP4:
//
//   selection → interaction → zoom → back → switch → interaction
//
// Input sources, always labelled in the video:
//   * 公开视频 — frames decoded from a public video file, analysed by the real Vision
//               requests. This stands in for the camera; it is NOT live tracking.
//   * 模拟输入 — the app's built-in demo mode (synthetic landmarks), used to show the full
//               expression range that the public video does not exercise.
//
// usage:
//   hidinosaur-demo --video <file> --out <mp4> [--species gen-trex] [--species2 gen-triceratops]
//                   [--tour gen-trex,gen-triceratops,...] [--seconds n] [--fps n]
//                   [--seconds 30] [--fps 30] [--stats <json>] [--scan]

setvbuf(stdout, nil, _IONBF, 0)

// MARK: - Arguments

var videoPath = ""
var outputPath = "./hidinosaur-demo.mp4"
var statsPath: String?
var firstSpeciesID = "gen-trex"
var secondSpeciesID = "gen-triceratops"
var totalSeconds: Double = 30
var fps: Double = 30
var scanMode = false
var videoStart: Double = 0
var tourIDs: [String] = []

let args = Array(CommandLine.arguments.dropFirst())
var argIndex = 0
while argIndex < args.count {
    switch args[argIndex] {
    case "--video": if argIndex + 1 < args.count { videoPath = args[argIndex + 1]; argIndex += 1 }
    case "--out": if argIndex + 1 < args.count { outputPath = args[argIndex + 1]; argIndex += 1 }
    case "--stats": if argIndex + 1 < args.count { statsPath = args[argIndex + 1]; argIndex += 1 }
    case "--species": if argIndex + 1 < args.count { firstSpeciesID = args[argIndex + 1]; argIndex += 1 }
    case "--species2": if argIndex + 1 < args.count { secondSpeciesID = args[argIndex + 1]; argIndex += 1 }
    case "--tour":
        // Comma-separated species ids, shown one after another.
        if argIndex + 1 < args.count {
            tourIDs = args[argIndex + 1].split(separator: ",").map(String.init)
            argIndex += 1
        }
    case "--seconds": if argIndex + 1 < args.count { totalSeconds = Double(args[argIndex + 1]) ?? totalSeconds; argIndex += 1 }
    case "--fps": if argIndex + 1 < args.count { fps = Double(args[argIndex + 1]) ?? fps; argIndex += 1 }
    case "--scan": scanMode = true
    case "--start": if argIndex + 1 < args.count { videoStart = Double(args[argIndex + 1]) ?? 0; argIndex += 1 }
    default: break
    }
    argIndex += 1
}

guard !videoPath.isEmpty, FileManager.default.fileExists(atPath: videoPath) else {
    FileHandle.standardError.write(Data("usage: hidinosaur-demo --video <file> --out <mp4> [--species id] [--species2 id] [--seconds n] [--fps n] [--stats json] [--scan]\n".utf8))
    exit(2)
}

let videoURL = URL(fileURLWithPath: videoPath)
let outputURL = URL(fileURLWithPath: outputPath)
let canvasSize = CGSize(width: 1280, height: 720)
let totalFrames = Int(totalSeconds * fps)

let tourSpecies: [DinosaurSpecies] = tourIDs.compactMap { DinosaurCatalog.species(id: $0) }
guard !tourIDs.isEmpty ? tourSpecies.count == tourIDs.count
        : (DinosaurCatalog.species(id: firstSpeciesID) != nil
           && DinosaurCatalog.species(id: secondSpeciesID) != nil) else {
    FileHandle.standardError.write(Data("未知物种，可选：\(DinosaurCatalog.all.map(\.id).joined(separator: ", "))\n".utf8))
    exit(1)
}
let speciesA = tourSpecies.first ?? DinosaurCatalog.species(id: firstSpeciesID)!
let speciesB = tourSpecies.count > 1 ? tourSpecies[1] : (DinosaurCatalog.species(id: secondSpeciesID) ?? speciesA)

// MARK: - Timeline

enum InputKind { case video, mock }

struct Segment {
    let start: Double
    let end: Double
    let isInteraction: Bool
    let input: InputKind
    let species: DinosaurSpecies?
}

let tSelectA = 3.6
let tZoomStart = 9.5
let tZoomEnd = 13.0
let tBack = 13.6
let tSelectB = 15.6
let tMock = 21.5

let segments: [Segment] = {
    guard tourSpecies.count > 2 else {
        return [
            Segment(start: 0, end: tSelectA, isInteraction: false, input: .video, species: speciesA),
            Segment(start: tSelectA, end: tBack, isInteraction: true, input: .video, species: speciesA),
            Segment(start: tBack, end: tSelectB, isInteraction: false, input: .video, species: speciesB),
            Segment(start: tSelectB, end: tMock, isInteraction: true, input: .video, species: speciesB),
            Segment(start: tMock, end: totalSeconds, isInteraction: true, input: .mock, species: speciesB),
        ]
    }
    // Tour: a short selection beat, then each species gets an interaction slot. The first
    // slots run on the public video, the later ones on simulated input so the full range of
    // expressions (blink, head turn) is shown.
    var out: [Segment] = [Segment(start: 0, end: tSelectA, isInteraction: false,
                                  input: .video, species: tourSpecies[0])]
    let slot = (totalSeconds - tSelectA) / Double(tourSpecies.count)
    for (i, sp) in tourSpecies.enumerated() {
        let start = tSelectA + Double(i) * slot
        let end = i == tourSpecies.count - 1 ? totalSeconds : start + slot
        out.append(Segment(start: start, end: end, isInteraction: true,
                           input: i < max(tourSpecies.count / 2, 1) ? .video : .mock,
                           species: sp))
    }
    return out
}()

func segment(at t: Double) -> Segment {
    segments.first { t >= $0.start && t < $0.end } ?? segments.last!
}

// MARK: - Scene setup

let controller = AppController(rng: SeededRandom(seed: 20261207),
                              cameraSource: ScriptedCameraSource())
controller.setSimulatedInput(true)   // keeps the real camera path out of the demo
controller.mockSource.stop()
var controllerRef: AppController? = controller

guard let renderer = OffscreenRenderer(size: canvasSize) else {
    FileHandle.standardError.write(Data("无法创建离屏渲染器\n".utf8))
    exit(1)
}

let tracker = VisionTracker()

// Selection grid: one small preview per species, rendered once.
struct Card { let species: DinosaurSpecies; let image: CGImage }
var cards: [Card] = []
for s in DinosaurCatalog.all {
    let scene = SCNScene()
    scene.background.contents = NSColor(calibratedWhite: 0.97, alpha: 1)
    if let rig = try? DinosaurRig(species: s) {
        rig.apply(.neutral)
        scene.rootNode.addChildNode(rig.node)
    }
    let ambient = SCNNode()
    let al = SCNLight()
    al.type = .ambient
    al.intensity = 560
    ambient.light = al
    scene.rootNode.addChildNode(ambient)
    let key = SCNNode()
    let kl = SCNLight()
    kl.type = .directional
    kl.intensity = 850
    key.light = kl
    key.position = SCNVector3(3, 6, 6)
    key.look(at: SCNVector3(0, 1, 0))
    scene.rootNode.addChildNode(key)
    let cam = SCNNode()
    let camera = SCNCamera()
    camera.fieldOfView = 30
    cam.camera = camera
    cam.position = SCNVector3(1.2, 1.3, 4.4)
    cam.look(at: SCNVector3(0, 0.98, 0))
    scene.rootNode.addChildNode(cam)
    if let small = OffscreenRenderer(size: CGSize(width: 380, height: 260)),
       let image = small.snapshot(scene: scene, pointOfView: cam),
       let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        cards.append(Card(species: s, image: cg))
    }
}
print("预览卡片：\(cards.count) 张")

// MARK: - Mock input (the app's demo mode)

func mockInput(at t: Double) -> (frame: TrackingFrame, face: SyntheticFace) {
    var face = SyntheticFace()
    face.yaw = Float(sin(t * 1.25)) * 0.6
    face.pitch = Float(sin(t * 0.9 + 1.0)) * 0.28
    face.roll = Float(sin(t * 1.6 + 2.0)) * 0.22
    face.jawOpen = Float(max(0, sin(t * 2.1))) * 0.95
    face.smile = Float(max(0, sin(t * 0.8 + 0.5))) * 0.85
    let blinkPhase = (t * 0.65).truncatingRemainder(dividingBy: 1.0)
    let blink: Float = blinkPhase < 0.11 ? 1 : 0
    face.blinkLeft = blink
    face.blinkRight = blink
    face.browLeft = Float(max(0, sin(t * 1.1)))
    face.browRight = face.browLeft

    let hands = [
        SyntheticHand(side: .right,
                      position: CGPoint(x: 0.72 + 0.10 * sin(t * 2.0),
                                        y: 0.42 + 0.42 * max(0, sin(t * 1.4)))),
        SyntheticHand(side: .left,
                      position: CGPoint(x: 0.28 - 0.10 * sin(t * 2.0),
                                        y: 0.42 + 0.42 * max(0, sin(t * 1.4 + 1.6)))),
    ]

    var sample = ExpressionExtractor.analyze(SyntheticLandmarks.face(face))
    sample.yaw = face.yaw
    sample.pitch = face.pitch
    sample.roll = face.roll
    let handSamples = hands.compactMap { HandMetrics.analyze(SyntheticLandmarks.hand($0)) }
    return (TrackingFrame(timestamp: t, face: sample, hands: handSamples), face)
}

// MARK: - Drawing helpers

func roundedRect(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat, fill: CGColor, stroke: CGColor? = nil) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.setFillColor(fill)
    ctx.addPath(path)
    ctx.fillPath()
    if let stroke {
        ctx.setStrokeColor(stroke)
        ctx.setLineWidth(1.5)
        ctx.addPath(path)
        ctx.strokePath()
    }
}

func drawText(_ ctx: CGContext, _ text: String, in rect: CGRect, size: CGFloat,
              weight: NSFont.Weight = .regular, color: NSColor = .labelColor,
              alignment: NSTextAlignment = .left) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byTruncatingTail
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: paragraph,
    ]
    let g = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = g
    NSAttributedString(string: text, attributes: attrs).draw(in: rect)
    NSGraphicsContext.restoreGraphicsState()
}

func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight = .medium) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width
}

func panel(_ ctx: CGContext, _ rect: CGRect, radius: CGFloat = 12) {
    roundedRect(ctx, rect, radius: radius,
                fill: NSColor(calibratedWhite: 1, alpha: 0.80).cgColor,
                stroke: NSColor(calibratedWhite: 0, alpha: 0.10).cgColor)
}

func chip(_ ctx: CGContext, _ text: String, rightEdge: CGFloat, y: CGFloat, active: Bool) {
    let width = textWidth(text, size: 13) + 28
    let rect = CGRect(x: rightEdge - width, y: y, width: width, height: 26)
    roundedRect(ctx, rect, radius: 13,
                fill: NSColor(calibratedWhite: 1, alpha: 0.82).cgColor,
                stroke: NSColor(calibratedWhite: 0, alpha: 0.10).cgColor)
    drawText(ctx, text, in: CGRect(x: rect.minX + 14, y: rect.minY + 5, width: width - 20, height: 18),
             size: 13, weight: .medium,
             color: active ? NSColor(calibratedWhite: 0.08, alpha: 1) : NSColor(calibratedWhite: 0.38, alpha: 1))
}

// MARK: - Frame composition

func composeSelection(_ ctx: CGContext, highlight: String?) {
    ctx.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 1).cgColor)
    ctx.fill(CGRect(origin: .zero, size: canvasSize))

    drawText(ctx, "HiDinosaur", in: CGRect(x: 0, y: canvasSize.height - 96, width: canvasSize.width, height: 46),
             size: 34, weight: .bold, alignment: .center)
    drawText(ctx, "选一只恐龙，然后对着摄像头做表情、转头、挥手",
             in: CGRect(x: 0, y: canvasSize.height - 126, width: canvasSize.width, height: 22),
             size: 14, color: NSColor(calibratedWhite: 0.35, alpha: 1), alignment: .center)

    let cols = 5
    let cardW: CGFloat = 216, cardH: CGFloat = 236, gap: CGFloat = 16
    let gridW = CGFloat(cols) * cardW + CGFloat(cols - 1) * gap
    let startX = (canvasSize.width - gridW) / 2
    let topY = canvasSize.height - 168

    for (index, card) in cards.enumerated() {
        let col = index % cols, row = index / cols
        let x = startX + CGFloat(col) * (cardW + gap)
        let y = topY - CGFloat(row) * (cardH + gap) - cardH
        let rect = CGRect(x: x, y: y, width: cardW, height: cardH)
        let selected = card.species.id == highlight

        roundedRect(ctx, rect, radius: 16, fill: NSColor(calibratedWhite: 1, alpha: 1).cgColor)
        if selected {
            ctx.setLineWidth(3)
            ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 15, cornerHeight: 15, transform: nil))
            ctx.setStrokeColor(NSColor(srgbRed: 0.0, green: 0.45, blue: 0.95, alpha: 1).cgColor)
            ctx.strokePath()
        }

        let imageRect = CGRect(x: rect.minX + 8, y: rect.maxY - 8 - 150, width: cardW - 16, height: 150)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: imageRect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.clip()
        ctx.draw(card.image, in: imageRect)
        ctx.restoreGState()

        drawText(ctx, card.species.nameZh, in: CGRect(x: rect.minX, y: rect.minY + 44, width: cardW, height: 24),
                 size: 16, weight: .semibold, alignment: .center)
        drawText(ctx, card.species.nameEn, in: CGRect(x: rect.minX, y: rect.minY + 24, width: cardW, height: 18),
                 size: 12, color: NSColor(calibratedWhite: 0.4, alpha: 1), alignment: .center)
        drawText(ctx, card.species.tagline, in: CGRect(x: rect.minX, y: rect.minY + 8, width: cardW, height: 16),
                 size: 11, color: NSColor(calibratedWhite: 0.45, alpha: 1), alignment: .center)
    }

    ctx.setFillColor(NSColor(calibratedWhite: 0.93, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: canvasSize.width, height: 40))
    drawText(ctx, "选择后会请求摄像头权限；也可以在互动界面切换到「演示模式」使用模拟输入。",
             in: CGRect(x: 0, y: 12, width: canvasSize.width, height: 20),
             size: 13, color: NSColor(calibratedWhite: 0.35, alpha: 1), alignment: .center)
}

func composeInteraction(_ ctx: CGContext, stage: CGImage, input: InputKind,
                        inputFrame: CGImage?, frame: TrackingFrame,
                        mockFace: SyntheticFace?, pose: DinosaurPose) {
    ctx.draw(stage, in: CGRect(origin: .zero, size: canvasSize))
    guard let controller = controllerRef else { return }

    // Top-left: back button + species chip
    panel(ctx, CGRect(x: 16, y: canvasSize.height - 58, width: 116, height: 40), radius: 10)
    drawText(ctx, "‹ 返回选择", in: CGRect(x: 28, y: canvasSize.height - 47, width: 100, height: 22),
             size: 15, weight: .semibold)

    let nameText = "\(controller.species?.nameZh ?? "")  ·  背景：\(controller.backgroundTheme?.nameZh ?? "-")"
    let nameWidth = textWidth(nameText, size: 14) + 28
    panel(ctx, CGRect(x: 142, y: canvasSize.height - 58, width: nameWidth, height: 40), radius: 10)
    drawText(ctx, nameText, in: CGRect(x: 156, y: canvasSize.height - 47, width: nameWidth - 24, height: 22),
             size: 14, weight: .medium)

    // Top-right: status chips
    var rightEdge = canvasSize.width - 16
    let chips: [(String, Bool)] = [
        (input == .video ? "输入：公开视频" : "输入：模拟数据", true),
        ("手部 \(frame.hands.count)", !frame.hands.isEmpty),
        (frame.face?.isPresent ?? false ? "面部已识别" : "面部未识别", frame.face?.isPresent ?? false),
    ]
    for (text, active) in chips {
        chip(ctx, text, rightEdge: rightEdge, y: canvasSize.height - 52, active: active)
        rightEdge -= textWidth(text, size: 13) + 28 + 8
    }

    // Bottom-centre: zoom controls
    let zoom = controller.zoomScale
    let zoomRect = CGRect(x: canvasSize.width / 2 - 190, y: 18, width: 380, height: 42)
    panel(ctx, zoomRect, radius: 12)
    drawText(ctx, "－", in: CGRect(x: zoomRect.minX + 16, y: zoomRect.minY + 10, width: 24, height: 22),
             size: 18, weight: .semibold)
    let track = CGRect(x: zoomRect.minX + 52, y: zoomRect.minY + 19, width: 210, height: 4)
    roundedRect(ctx, track, radius: 2, fill: NSColor(calibratedWhite: 0.8, alpha: 1).cgColor)
    let progress = CGFloat((zoom - 0.5) / 2.5)
    roundedRect(ctx, CGRect(x: track.minX, y: track.minY, width: track.width * progress, height: 4),
                radius: 2, fill: NSColor(srgbRed: 0.0, green: 0.45, blue: 0.95, alpha: 1).cgColor)
    ctx.setFillColor(NSColor(srgbRed: 0.0, green: 0.45, blue: 0.95, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: track.minX + track.width * progress - 7, y: track.minY - 5, width: 14, height: 14))
    drawText(ctx, "＋", in: CGRect(x: zoomRect.minX + 276, y: zoomRect.minY + 10, width: 24, height: 22),
             size: 18, weight: .semibold)
    drawText(ctx, String(format: "%.2f×", zoom),
             in: CGRect(x: zoomRect.minX + 310, y: zoomRect.minY + 12, width: 60, height: 20),
             size: 13, weight: .medium)

    // Bottom-left: hint banner
    let hint: String
    if input == .mock {
        hint = "演示模式：模拟的面部与手部输入（非真实摄像头）"
    } else if !(frame.face?.isPresent ?? false) {
        hint = "未检测到面部：请正对摄像头，并保持光线充足"
    } else if frame.hands.isEmpty {
        hint = "举起双手，和恐龙打个招呼吧"
    } else {
        hint = "表情、头部与手部动作正在实时映射"
    }
    let hintWidth = min(textWidth(hint, size: 14) + 40, 470)
    panel(ctx, CGRect(x: 16, y: 18, width: hintWidth, height: 42), radius: 12)
    drawText(ctx, hint, in: CGRect(x: 34, y: 30, width: hintWidth - 36, height: 22),
             size: 14, weight: .medium)

    // Mapping read-out: what the dinosaur is doing right now, driven by the input.
    let mapRect = CGRect(x: 16, y: 70, width: 300, height: 176)
    panel(ctx, mapRect, radius: 12)
    drawText(ctx, "恐龙当前姿态（由输入实时驱动）",
             in: CGRect(x: mapRect.minX + 14, y: mapRect.maxY - 26, width: mapRect.width - 28, height: 20),
             size: 13, weight: .semibold)
    let mapRows: [(String, Float)] = [
        ("头部左右", (pose.headYaw + 0.95) / 1.9),
        ("抬头低头", (pose.headPitch + 0.65) / 1.3),
        ("张嘴", pose.jawOpen),
        ("闭眼", max(pose.blinkLeft, pose.blinkRight)),
        ("屏幕右侧前肢", pose.armRaiseLeft),
        ("屏幕左侧前肢", pose.armRaiseRight),
    ]
    for (index, row) in mapRows.enumerated() {
        let y = mapRect.maxY - 50 - CGFloat(index) * 22
        drawText(ctx, row.0, in: CGRect(x: mapRect.minX + 14, y: y, width: 100, height: 18),
                 size: 12, color: NSColor(calibratedWhite: 0.3, alpha: 1))
        let bar = CGRect(x: mapRect.minX + 118, y: y + 5, width: mapRect.width - 146, height: 8)
        roundedRect(ctx, bar, radius: 4, fill: NSColor(calibratedWhite: 0.85, alpha: 1).cgColor)
        let value = CGFloat(min(max(row.1, 0), 1))
        roundedRect(ctx, CGRect(x: bar.minX, y: bar.minY, width: bar.width * value, height: 8),
                    radius: 4, fill: NSColor(srgbRed: 0.0, green: 0.45, blue: 0.95, alpha: 1).cgColor)
    }

    // Bottom-right: person picture-in-picture with the Vision detections drawn on top.
    if input == .video, let inputFrame {
        let pipW: CGFloat = 340
        let pipH = pipW * CGFloat(inputFrame.height) / CGFloat(inputFrame.width)
        let rect = CGRect(x: canvasSize.width - pipW - 16, y: 18, width: pipW, height: pipH)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.clip()
        ctx.translateBy(x: rect.maxX, y: rect.minY)
        ctx.scaleBy(x: -1, y: 1)
        ctx.draw(inputFrame, in: CGRect(x: 0, y: 0, width: pipW, height: pipH))
        ctx.restoreGState()

        // Detections are already in mirrored view space, so they map directly onto the
        // mirrored picture.
        if let face = frame.face, face.isPresent {
            let box = face.boundingBox
            let faceRect = CGRect(x: rect.minX + box.minX * pipW,
                                  y: rect.minY + box.minY * pipH,
                                  width: box.width * pipW,
                                  height: box.height * pipH)
            ctx.setStrokeColor(NSColor(srgbRed: 0.15, green: 0.85, blue: 0.45, alpha: 1).cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(faceRect)
            drawText(ctx, "人脸", in: CGRect(x: faceRect.minX, y: faceRect.maxY + 2, width: 60, height: 16),
                     size: 11, weight: .semibold,
                     color: NSColor(srgbRed: 0.15, green: 0.85, blue: 0.45, alpha: 1))
        }
        for hand in frame.hands {
            let p = CGPoint(x: rect.minX + hand.position.x * pipW,
                            y: rect.minY + hand.position.y * pipH)
            ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.75, blue: 0.1, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
            ctx.setStrokeColor(NSColor(calibratedWhite: 0, alpha: 0.6).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
        }

        ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.85).cgColor)
        ctx.setLineWidth(2)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.strokePath()
        let label = CGRect(x: rect.minX + 8, y: rect.maxY - 26, width: rect.width - 16, height: 20)
        roundedRect(ctx, label, radius: 6, fill: NSColor(calibratedWhite: 0, alpha: 0.66).cgColor)
        drawText(ctx, "人物画中画：公开视频（绿框=人脸，黄点=手部）",
                 in: CGRect(x: label.minX + 8, y: label.minY + 3, width: label.width - 12, height: 16),
                 size: 11, weight: .medium, color: .white)
    } else if let face = mockFace {
        let panelRect = CGRect(x: canvasSize.width - 316, y: 18, width: 300, height: 190)
        panel(ctx, panelRect, radius: 12)
        drawText(ctx, "演示模式：模拟输入", in: CGRect(x: panelRect.minX + 14, y: panelRect.maxY - 26,
                                                width: panelRect.width - 28, height: 20),
                 size: 13, weight: .semibold)
        let rows: [(String, Float)] = [
            ("头部左右", (face.yaw + 0.6) / 1.2),
            ("抬头低头", (face.pitch + 0.3) / 0.6),
            ("张嘴", face.jawOpen),
            ("闭眼", max(face.blinkLeft, face.blinkRight)),
            ("右手高度", Float(frame.hands.first(where: { $0.side == .right })?.position.y ?? 0)),
            ("左手高度", Float(frame.hands.first(where: { $0.side == .left })?.position.y ?? 0)),
        ]
        for (index, row) in rows.enumerated() {
            let y = panelRect.maxY - 50 - CGFloat(index) * 23
            drawText(ctx, row.0, in: CGRect(x: panelRect.minX + 14, y: y, width: 76, height: 18),
                     size: 12, color: NSColor(calibratedWhite: 0.3, alpha: 1))
            let bar = CGRect(x: panelRect.minX + 96, y: y + 5, width: panelRect.width - 124, height: 8)
            roundedRect(ctx, bar, radius: 4, fill: NSColor(calibratedWhite: 0.85, alpha: 1).cgColor)
            let value = CGFloat(min(max(row.1, 0), 1))
            roundedRect(ctx, CGRect(x: bar.minX, y: bar.minY, width: bar.width * value, height: 8),
                        radius: 4, fill: NSColor(srgbRed: 0.0, green: 0.45, blue: 0.95, alpha: 1).cgColor)
        }
    }
}

func drawDemoBanner(_ ctx: CGContext, input: InputKind) {
    let text = input == .video
        ? "演示视频：摄像头输入由公开视频代替（非实时追踪）· 3D 画面由 HiDinosaur 生产管线离屏渲染"
        : "演示视频：当前为应用内置的模拟输入（非真实摄像头）· 3D 画面由 HiDinosaur 生产管线离屏渲染"
    let width = textWidth(text, size: 12) + 28
    let rect = CGRect(x: (canvasSize.width - width) / 2, y: canvasSize.height - 28, width: width, height: 22)
    roundedRect(ctx, rect, radius: 11, fill: NSColor(calibratedWhite: 0, alpha: 0.58).cgColor)
    drawText(ctx, text, in: CGRect(x: rect.minX + 14, y: rect.minY + 4, width: width - 20, height: 16),
             size: 12, weight: .medium, color: .white)
}

// MARK: - Video writer

print("准备写入 \(outputURL.path)")
try? FileManager.default.removeItem(at: outputURL)
let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264,
    AVVideoWidthKey: Int(canvasSize.width),
    AVVideoHeightKey: Int(canvasSize.height),
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 8_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
    ],
])
writerInput.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: writerInput, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
    kCVPixelBufferWidthKey as String: Int(canvasSize.width),
    kCVPixelBufferHeightKey as String: Int(canvasSize.height),
])
writer.add(writerInput)
writer.startWriting()
writer.startSession(atSourceTime: .zero)
print("写入器已启动")

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

func makePixelBuffer() -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, Int(canvasSize.width), Int(canvasSize.height),
                        kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferCGImageCompatibilityKey: true,
                         kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary,
                        &buffer)
    return buffer
}

@MainActor func append(_ draw: (CGContext) -> Void, at index: Int) async {
    guard let buffer = makePixelBuffer() else { return }
    CVPixelBufferLockBaseAddress(buffer, [])
    if let base = CVPixelBufferGetBaseAddress(buffer),
       let ctx = CGContext(data: base, width: Int(canvasSize.width), height: Int(canvasSize.height),
                           bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                           space: colorSpace,
                           bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                               | CGBitmapInfo.byteOrder32Little.rawValue) {
        draw(ctx)
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    while !writerInput.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 2_000_000) }
    adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
}

// MARK: - Input video

var asset = AVURLAsset(url: videoURL)
var generator = AVAssetImageGenerator(asset: asset)
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero
generator.appliesPreferredTrackTransform = true

// AVFoundation cannot decode every container (VP9/WebM in particular), and probing such a
// file can hang, so known-unsupported extensions go straight to ffmpeg.
func needsTranscode(_ url: URL) -> Bool {
    ["webm", "ogv", "mkv", "avi", "flv", "wmv"].contains(url.pathExtension.lowercased())
}

func firstFrameFails(_ gen: AVAssetImageGenerator) async -> Bool {
    do {
        _ = try await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600))
        return false
    } catch {
        print("AVFoundation 无法解码该文件（\(error.localizedDescription)），尝试用 ffmpeg 转码…")
        return true
    }
}

if needsTranscode(videoURL) {
    print("检测到 AVFoundation 不支持的容器（.\(videoURL.pathExtension)），先转码…")
}
let mustTranscode = needsTranscode(videoURL) ? true : await firstFrameFails(generator)
if mustTranscode {
    let converted = FileManager.default.temporaryDirectory
        .appendingPathComponent("hidinosaur-demo-source.mp4")
    try? FileManager.default.removeItem(at: converted)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["ffmpeg", "-v", "error", "-y", "-i", videoPath,
                         "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", "-an", converted.path]
    do {
        try process.run()
        process.waitUntilExit()
    } catch {
        FileHandle.standardError.write(Data("需要 ffmpeg 才能解码该视频：\(error.localizedDescription)\n".utf8))
        exit(1)
    }
    guard process.terminationStatus == 0,
          FileManager.default.fileExists(atPath: converted.path) else {
        FileHandle.standardError.write(Data("ffmpeg 转码失败\n".utf8))
        exit(1)
    }
    print("已转码到 \(converted.path)")
    asset = AVURLAsset(url: converted)
    generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    generator.appliesPreferredTrackTransform = true
}

// MARK: - Scan mode

if scanMode {
    let duration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
    print("时长 \(String(format: "%.1f", duration))s，每秒采样：")
    var samples: [(Double, Float, Float, Float, Int)] = []
    var t = 0.0
    while t < duration {
        if let result = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)) {
            let f = tracker.process(cgImage: result.image, timestamp: t)
            samples.append((t, f.face?.yaw ?? 0, f.face?.jawOpen ?? 0,
                            max(f.face?.blinkLeft ?? 0, f.face?.blinkRight ?? 0), f.hands.count))
            print(String(format: "  t=%5.1f face=%@ yaw=%+.2f jaw=%.2f blink=%.2f hands=%d",
                         t, f.face?.isPresent ?? false ? "✓" : "✗",
                         f.face?.yaw ?? 0, f.face?.jawOpen ?? 0,
                         max(f.face?.blinkLeft ?? 0, f.face?.blinkRight ?? 0), f.hands.count))
        }
        t += 1.0
    }
    var best = (start: 0.0, score: -1.0)
    let window = 12.0
    var start = 0.0
    while start + window <= duration {
        let slice = samples.filter { $0.0 >= start && $0.0 < start + window }
        guard !slice.isEmpty else { start += 1; continue }
        let yaws: [Float] = slice.map { $0.1 }
        let jaws: [Float] = slice.map { $0.2 }
        let blinks: [Float] = slice.map { $0.3 }
        let yawSpan: Float = (yaws.max() ?? 0) - (yaws.min() ?? 0)
        let jawSpan: Float = (jaws.max() ?? 0) - (jaws.min() ?? 0)
        let blinkPeak: Float = blinks.max() ?? 0
        let handRatio: Double = Double(slice.filter { $0.4 > 0 }.count) / Double(slice.count)
        let score: Double = Double(yawSpan) * 2 + Double(jawSpan) + Double(blinkPeak) + handRatio
        if score > best.score { best = (start, score) }
        start += 1
    }
    print("最佳窗口起点：\(String(format: "%.1f", best.start))s（得分 \(String(format: "%.2f", best.score))）")
    exit(0)
}

// MARK: - Main loop

let sourceDuration = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
let loopWindow = max(1, min(20, sourceDuration - videoStart - 0.2))
print(String(format: "输入视频时长 %.1fs，循环窗口 %.1fs（起点 %.1fs）", sourceDuration, loopWindow, videoStart))

var stats: [String: Any] = [
    "video": videoPath,
    "fps": fps,
    "frames": 0,
    "note": "公开视频经真实 Vision 请求分析，用于代替摄像头；模拟输入为应用内置演示模式。二者都不是实时摄像头追踪。",
]
var videoFrames = 0, videoFace = 0, videoHands = 0
var mockFrames = 0
var jawRange = (min: Float.greatestFiniteMagnitude, max: -Float.greatestFiniteMagnitude)
var yawRange = (min: Float.greatestFiniteMagnitude, max: -Float.greatestFiniteMagnitude)
var armMax: Float = 0
/// Which species the stage currently shows, so a tour switches when the segment changes.
var shownSpeciesID: String?

print("开始录制：\(totalFrames) 帧 @ \(Int(fps))fps → \(outputURL.path)")

for index in 0..<totalFrames {
    let t = Double(index) / fps
    let seg = segment(at: t)

    var inputCG: CGImage?
    var frame = TrackingFrame.empty(at: t)
    var mockFace: SyntheticFace?

    if seg.input == .video {
        let videoTime = videoStart + t.truncatingRemainder(dividingBy: loopWindow)
        if let result = try? await generator.image(at: CMTime(seconds: videoTime, preferredTimescale: 600)) {
            inputCG = result.image
            frame = tracker.process(cgImage: result.image, timestamp: t)
            videoFrames += 1
            if let face = frame.face, face.isPresent {
                videoFace += 1
                jawRange.min = min(jawRange.min, face.jawOpen)
                jawRange.max = max(jawRange.max, face.jawOpen)
                yawRange.min = min(yawRange.min, face.yaw)
                yawRange.max = max(yawRange.max, face.yaw)
            }
            if !frame.hands.isEmpty { videoHands += 1 }
        }
    } else {
        let mock = mockInput(at: t - tMock)
        frame = mock.frame
        mockFace = mock.face
        mockFrames += 1
    }

    if seg.isInteraction {
        if let species = seg.species, species.id != shownSpeciesID {
            // Switching species goes through the selection screen, exactly as a user would:
            // the app only allows `select` from `.selecting`.
            if controller.mode != .selecting { controller.backToSelection() }
            _ = controller.select(species)
            shownSpeciesID = species.id
            print("  → 选择 \(species.id)，背景=\(controller.backgroundTheme?.id ?? "nil")，上次=\(controller.lastThemeID ?? "nil")")
        }
        if t >= tZoomStart && t <= tZoomEnd {
            let phase = (t - tZoomStart) / (tZoomEnd - tZoomStart)
            let scale: Float = phase < 0.5 ? 1 + Float(phase * 2) * 0.9 : 1.9 - Float((phase - 0.5) * 2) * 0.9
            controller.setZoom(scale)
        } else if t > tZoomEnd, controller.zoomScale != 1 {
            controller.setZoom(1)
        }
        controller.apply(frame: frame, dt: 1.0 / fps, time: t)
        armMax = max(armMax, max(controller.currentPose.armRaiseLeft, controller.currentPose.armRaiseRight))

        if let stageImage = renderer.snapshot(scene: controller.stage.scene,
                                             pointOfView: controller.stage.cameraNode),
           let stageCG = stageImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            await append({ ctx in
                composeInteraction(ctx, stage: stageCG, input: seg.input, inputFrame: inputCG,
                                   frame: frame, mockFace: mockFace, pose: controller.currentPose)
                drawDemoBanner(ctx, input: seg.input)
            }, at: index)
        }
    } else {
        if controller.mode == .interacting { controller.backToSelection() }
        await append({ ctx in
            composeSelection(ctx, highlight: seg.species?.id)
            drawDemoBanner(ctx, input: seg.input)
        }, at: index)
    }

    stats["frames"] = index + 1
    if index % 30 == 0 {
        print(String(format: "  %5.1fs / %.1fs  %@  face=%@ hands=%d jaw=%.2f",
                     t, totalSeconds,
                     seg.input == .video ? "公开视频" : "模拟输入",
                     frame.face?.isPresent ?? false ? "✓" : "✗",
                     frame.hands.count, frame.face?.jawOpen ?? 0))
    }
}

writerInput.markAsFinished()
await writer.finishWriting()

stats["videoInput"] = [
    "frames": videoFrames,
    "faceFrames": videoFace,
    "handFrames": videoHands,
    "jawOpenRange": [jawRange.min, jawRange.max],
    "yawRange": [yawRange.min, yawRange.max],
]
stats["mockInput"] = ["frames": mockFrames]
stats["armRaiseMax"] = armMax
stats["species"] = [speciesA.id, speciesB.id]

if let statsPath, let data = try? JSONSerialization.data(withJSONObject: stats,
                                                         options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: URL(fileURLWithPath: statsPath))
}
print("完成：\(outputURL.path)")
print("统计：\(stats)")
exit(writer.status == .completed ? 0 : 1)
