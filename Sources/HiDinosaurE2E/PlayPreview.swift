import Foundation
import AppKit
import HiDinosaurCore

/// An optional short proof of motion. Feed the production controller synthetic people,
/// record the actual rendered stage, and export the scheduler's audio cues for the mixer.
func renderPlayPreview(to directory: URL) throws {
    let width = 1280, height = 720, fps = 30
    guard let renderer = OffscreenRenderer(size:CGSize(width:width,height:height)) else { throw CocoaError(.featureUnsupported) }
    let writer = Process()
    let pipe = Pipe()
    writer.executableURL = URL(fileURLWithPath:"/usr/bin/env")
    writer.arguments = ["ffmpeg","-v","error","-y","-f","rawvideo","-pixel_format","rgba","-video_size","1280x720",
                        "-framerate",String(fps),"-i","-","-an","-pix_fmt","yuv420p","-c:v","libx264","-threads","4",
                        "-crf","16","-preset","veryfast",directory.appendingPathComponent("stage-mute.mp4").path]
    writer.standardInput = pipe
    try writer.run()
    let spy = RoarSpy()
    var time = 0.0
    spy.clock = { time }
    let c = AppController(rng:SeededRandom(seed:721),cameraSource:ScriptedCameraSource(),roarPlayer:spy)
    let stage = c.stage
    stage.setViewportAspect(CGFloat(width)/CGFloat(height))
    var cues: [[String:Any]] = []
    for (scene,name) in ["trex","triceratops","velociraptor","pterodactylus"].enumerated() {
        guard let species = DinosaurCatalog.species(id:"gen-"+name), c.select(species) else { throw CocoaError(.fileReadCorruptFile) }
        c.gesturesPaused = true
        c.setSeasons(true)
        for _ in 0..<scene { c.cycleBackground() }
        if scene == 3 { c.perform(.christmas) }
        cues.append(["time":Double(scene)*5,"name":"bgm-"+c.backgroundTheme!.id])
        for frameIndex in 0..<fps*5 {
            try autoreleasepool {
                let t = Double(frameIndex)/Double(fps)
                time = 5*Double(scene)+t
                var face = SyntheticFace()
                face.yaw = Float(sin(t*2.45)*0.26)
                face.roll = Float(cos(t*2.1)*0.08)
                face.pitch = Float(0.09*sin(t*3.1))
                face.jawOpen = Float(pow(max(0,cos((t-1.7)*1.25)),3))
                face.smile = 0.42
                face.blinkLeft = (3.1...3.2).contains(t) ? 1 : 0
                face.blinkRight = face.blinkLeft
                let raised = min(1,max(0,min(t-0.28,4.39-t)*2.35))
                let dx = 0.212+0.132*sin(7.6*t)
                var hands: [SyntheticHand] = []
                if raised > 0 {
                    let height = 0.23+0.49*raised
                    if scene != 1 { hands.append(SyntheticHand(side:.left,position:CGPoint(x:0.5-dx,y:height))) }
                    if scene != 0 { hands.append(SyntheticHand(side:.right,position:CGPoint(x:0.5+dx,y:height))) }
                }
                var people = [SyntheticPerson(face:face,hands:hands)]
                if scene == 0 {
                    if frameIndex == 1 { c.perform(.rain) }
                    if frameIndex == 68 { c.perform(.jump) }
                    if frameIndex == 107 { c.perform(.bubbles) }
                }
                if scene == 1 {
                    if frameIndex == 1 { c.perform(.dance) }
                    if frameIndex == 22 { c.perform(.petals) }
                }
                if scene == 2 {
                    for side in [-1.0,1.0] {
                        var friend = SyntheticFace()
                        friend.size = CGSize(width:0.19,height:0.29)
                        friend.center.x = 0.5+0.355*side
                        friend.yaw = Float(-0.21*side+sin(t*2.9)*0.22)
                        friend.jawOpen = Float(max(0,1-abs(t-3.2)*2))*(side > 0 ? 0.91 : 0.12)
                        people.append(SyntheticPerson(face:friend))
                    }
                    if frameIndex == 6 { c.perform(.fireworks) }
                    if frameIndex == 72 { c.perform(.jump) }
                    if frameIndex == 113 { c.perform(.hearts) }
                }
                if scene == 3 {
                    if [36,79,111].contains(frameIndex), let center = stage.giftCenters.first {
                        c.gesturesPaused = false
                        c.openGift(at:center)
                        c.gesturesPaused = true
                    }
                    if frameIndex == 112 { RunLoop.current.run(until:Date().addingTimeInterval(0.5)) }
                }
                let input = MultiPersonSynthesis.frame(people:people,at:time)
                c.apply(frame:input,dt:1.0/Double(fps),time:time)
                guard let image = renderer.snapshot(scene:stage.scene,pointOfView:stage.cameraNode,atTime:time),
                      let cg = image.cgImage(forProposedRect:nil,context:nil,hints:nil),
                      let ctx = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                                          space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
                      let pixels = ctx.data else { throw CocoaError(.fileWriteUnknown) }
                ctx.draw(cg,in:CGRect(x:0,y:0,width:width,height:height))
                try pipe.fileHandleForWriting.write(contentsOf:Data(bytesNoCopy:pixels,count:width*height*4,deallocator:.none))
            }
        }
        c.backToSelection()
    }
    try pipe.fileHandleForWriting.close()
    writer.waitUntilExit()
    guard writer.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    cues += spy.plays.map { ["time":$0.at,"name":$0.fileName,"level":$0.volume] }
    cues += spy.effects.map { ["time":$0.at,"name":$0.action.soundName ?? "clear"] }
    try JSONSerialization.data(withJSONObject:cues,options:.prettyPrinted).write(to:directory.appendingPathComponent("cues.json"))
}
