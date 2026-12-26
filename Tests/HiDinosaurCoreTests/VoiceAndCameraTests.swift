import XCTest
import AVFoundation
@testable import HiDinosaurCore

final class VoiceAndCameraTests: XCTestCase {
    func testEveryActionAndCueHasAChineseCommand() throws {
        for action in StageTrick.allCases {
            XCTAssertEqual(VoiceCommand.parse(action.rawValue),.trick(action))
        }
        for cue in MotionCue.allCases {
            XCTAssertNotNil(VoiceCommand.parse(cue.rawValue),cue.rawValue)
        }
        let examples: [(String,VoiceCommand)] = [
            ("小恐龙，请帮我拍张照吧！",.trick(.photo)),("来个跳舞",.trick(.dance)),
            ("跳个舞",.trick(.dance)),("快点拍照",.trick(.photo)),("请快速合掌",.trick(.fireworks)),("举起右拳",.trick(.guests)),("举起左拳",.trick(.bubbles)),
            ("左手张开，右手握拳",.trick(.spin)),("点头2次",.trick(.jump)),
            ("换场景",.nextScene),("拆礼物",.motion(.catchGift)),("向右转",.motion(.turnRight)),
            ("微笑",.motion(.smile)),("关闭麦克风",.silence)
        ]
        for (phrase,command) in examples { XCTAssertEqual(VoiceCommand.parse(phrase),command,phrase) }
        for phrase in ["","拍","不要拍照","没有下雨","不用跳舞","我们刚才在拍照","什么时候下雪？","不是要跳舞","你会跳舞吗"] {
            XCTAssertNil(VoiceCommand.parse(phrase),phrase)
        }
    }

    func testHypothesesAndFinalResultOnlyFireOnce() {
        var stream = VoiceTranscript()
        XCTAssertNil(stream.accept("拍",at:0))
        XCTAssertEqual(stream.accept("拍照",at:0.2),.trick(.photo))
        XCTAssertNil(stream.accept("拍照",at:0.5))
        XCTAssertNil(stream.accept("拍照。",at:1.8))
        XCTAssertEqual(stream.accept("拍照。 跳舞",at:2.2),.trick(.dance))
        stream.newRequest()
        XCTAssertNil(stream.accept("跳舞",at:2.3))
        stream.newRequest()
        XCTAssertEqual(stream.accept("跳舞",at:4),.trick(.dance))
    }

    func testPartialRevisionAndStopCancelDelayedCommands() {
        let source = MandarinListener(scripted:true)
        var heard = [VoiceCommand]()
        source.onEvent = { if case .command(let command) = $0 { heard.append(command) } }
        source.start()
        source.simulate("拍照",final:false)
        source.simulate("不要拍照",final:true)
        source.simulate("跳舞",final:false)
        source.stop()
        source.simulate("唱歌",final:true)
        RunLoop.current.run(until:Date().addingTimeInterval(0.41))
        XCTAssertTrue(heard.isEmpty)
        source.start()
        source.simulate("下雪",final:false)
        source.simulate("下雪",final:true)
        XCTAssertEqual(heard,[.trick(.snow)])
    }

    func testAllPlaybookCommandsDispatchThroughStage() throws {
        let controller = AppController(cameraSource:ScriptedCameraSource())
        controller.effectsEnabled = false
        XCTAssertFalse(controller.performVoice(.trick(.dance)))
        XCTAssertTrue(controller.select(DinosaurCatalog.all[0]))
        defer { controller.backToSelection() }
        var photos = 0
        controller.onGesturePhoto = { photos += 1 }
        for trick in StageTrick.allCases {
            XCTAssertTrue(controller.performVoice(try XCTUnwrap(VoiceCommand.parse(trick.rawValue))))
            XCTAssertEqual(controller.lastTrick,trick)
        }
        XCTAssertEqual(photos,1)
        controller.gesturesPaused = true
        XCTAssertFalse(controller.performVoice(.trick(.photo)))
        XCTAssertEqual(photos,1)
    }

    func testVoiceWithoutPersonAndEasedReturn() {
        let c = AppController(cameraSource:ScriptedCameraSource())
        c.effectsEnabled = false
        XCTAssertTrue(c.select(DinosaurCatalog.all[0]))
        defer { c.backToSelection() }
        var tick = 0
        func step(_ n:Int) {
            for _ in 0..<n {
                let t = Double(tick)/60
                c.apply(frame:.empty(at:t),dt:1/60,time:t)
                tick += 1
            }
        }
        XCTAssertTrue(c.performVoice(.motion(.rightPalm)))
        step(35)
        XCTAssertGreaterThan(c.currentPose.armRaiseLeft,0.95)
        step(91)
        XCTAssertLessThan(c.currentPose.armRaiseLeft,0.2)
        XCTAssertTrue(c.performVoice(.motion(.turnRight)))
        step(30)
        let turning = c.stage.orbitYaw
        XCTAssertTrue((0.2...1.0).contains(turning))
        step(46)
        XCTAssertEqual(c.stage.orbitYaw,Float.pi/3,accuracy:0.01)
        XCTAssertTrue(c.performVoice(.resetView))
        XCTAssertEqual(c.stage.orbitYaw,0)
        XCTAssertTrue(c.performVoice(.motion(.catchGift)))
        step(120)
        XCTAssertEqual(c.giftsOpened,1)
    }

    func testOrientationAndAspectFillForRotatedFrames() {
        let expected: [AVCaptureVideoOrientation] = [.portrait,.portraitUpsideDown,.landscapeRight,.landscapeLeft]
        for (offset,value) in expected.enumerated() {
            let layout = StageCameraLayout(interfaceRawValue:offset+1)
            XCTAssertEqual(layout.orientation,value)
            XCTAssertTrue(layout.previewMirrored && layout.visionMirrored)
            XCTAssertFalse(layout.outputMirrored)
            XCTAssertEqual(layout.visionOrientation,.up)
        }
        for unknown in [-1,0,5] {
            XCTAssertEqual(StageCameraLayout(interfaceRawValue:unknown).orientation,.portrait)
        }
        let viewport = CGSize(width:160,height:120)
        let pt = CGPoint(x:0.25,y:0.6)
        let upright = PreviewGeometry.screenPoint(pt,in:viewport,frameSize:CGSize(width:720,height:1280))
        let landscape = PreviewGeometry.screenPoint(pt,in:viewport,frameSize:CGSize(width:1280,height:720))
        XCTAssertEqual(upright.x,40,accuracy:0.01)
        XCTAssertEqual(upright.y,31.556,accuracy:0.01)
        XCTAssertEqual(landscape.x,26.667,accuracy:0.01)
        XCTAssertEqual(landscape.y,48,accuracy:0.01)
    }

    func testFistsFromUnmirroredBufferFollowPlayerSides() {
        for value in 1...4 {
            let layout = StageCameraLayout(interfaceRawValue:value)
            let tracker = VisionTracker(mirrors:layout.visionMirrored)
            for right in [true,false] {
                let point = tracker.viewPoint(CGPoint(x:right ? 0.22 : 0.78,y:0.74))
                let palm = HandSample(side:.left,position:point,openness:0.14,roll:0,confidence:1)
                var frame = MultiPersonSynthesis.frame(people:[SyntheticPerson()],at:0)
                frame.hands = [palm]
                let people = PersonTracker()
                var gestures = StageGesture()
                var hits = [StageTrick]()
                for i in 0..<30 {
                    let t = Double(i)/30
                    let primary = people.update(frame:frame,timestamp:t).first
                    if let action = gestures.consume(primary,time:t) { hits.append(action) }
                }
                XCTAssertEqual(hits,[right ? .guests : .bubbles])
                XCTAssertEqual(gestures.observation,right ? .rightFist : .leftFist)
            }
        }
    }
}
