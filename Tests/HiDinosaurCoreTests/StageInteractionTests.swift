import XCTest
import AVFoundation
import SceneKit
@testable import HiDinosaurCore

final class StageInteractionTests: XCTestCase {
    private func person(hands: [HandSample], width: CGFloat = 0.4, nose: CGFloat = 0.5,
                        yaw: Float = 0, faceX: CGFloat = 0.5) -> PersonTracker.Person {
        var f = FaceSample()
        f.boundingBox = CGRect(x:faceX-0.13,y:0.4,width:0.26,height:0.4)
        f.isPresent = true
        f.yaw = yaw
        let body = BodySample(joints:[
            BodyJointSample(joint:.nose,position:CGPoint(x:nose,y:0.6),confidence:1),
            BodyJointSample(joint:.shoulderLeft,position:CGPoint(x:0.5-width/2,y:0.33),confidence:1),
            BodyJointSample(joint:.shoulderRight,position:CGPoint(x:0.5+width/2,y:0.33),confidence:1)])
        return .init(id:1,face:f,hands:hands,body:body,firstSeen:0,lastSeen:0,missingFor:0)
    }

    private func hand(_ x: CGFloat,_ y: CGFloat = 0.8,_ openness: Float = 1) -> HandSample {
        HandSample(side:x < 0.5 ? .left : .right,position:CGPoint(x:x,y:y),openness:openness,roll:0,confidence:1)
    }

    func testRaisedHandsAndJitterAreInsufficientToTurn() {
        var sensor = StageGesture()
        for i in 0..<180 {
            let u = CGFloat(sin(Double(i)*3.7))
            let p = person(hands:[hand(0.19),hand(0.81)],width:0.4+u*0.013,nose:0.5+u*0.014,yaw:0.55)
            XCTAssertNil(sensor.consume(p,time:Double(i)/30))
            XCTAssertEqual(sensor.turnRate,0)
        }
        XCTAssertTrue(sensor.turningReady)
    }

    func testTurnNeedsTwoHandsAndSustainedTorsoMotion() {
        for direction: CGFloat in [-1,1] {
            var sensor = StageGesture()
            let up = [hand(0.21),hand(0.79)]
            for i in 0..<75 {
                let twist = i >= 24
                let p = person(hands:up,width:twist ? 0.295 : 0.4,nose:twist ? 0.5+0.075*direction : 0.5)
                _ = sensor.consume(p,time:Double(i)/30)
                if i < 30 { XCTAssertEqual(sensor.turnRate,0) }
            }
            XCTAssertGreaterThan(sensor.turnRate * Float(direction),0.8)
            _ = sensor.consume(person(hands:[hand(0.23)],width:0.26,nose:0.67),time:2.51)
            XCTAssertEqual(sensor.turnRate,0)
            XCTAssertFalse(sensor.turningReady)
        }
    }

    func testGestureHoldsAreLatchedAndStaleSamplesCannotTakePhotos() {
        var sensor = StageGesture()
        var v = hand(0.7); v.victory = true
        let p = person(hands:[v])
        for _ in 0..<150 { XCTAssertNil(sensor.consume(p,time:0)) }
        var shots = 0
        for i in 1...400 {
            if sensor.consume(p,time:Double(i)/30) == .photo { shots += 1 }
        }
        XCTAssertEqual(shots,1)
        _ = sensor.consume(nil,time:13.4)
        for i in 0..<20 { XCTAssertNil(sensor.consume(p,time:14+Double(i)/30)) }
        for i in 0..<90 { XCTAssertNil(sensor.consume(person(hands:[hand(0.65)]),time:15+Double(i)/30)) }
    }

    func testHandShapeAndOcclusion() throws {
        var v = SyntheticLandmarks.hand(.init(side:.right,position:CGPoint(x:0.68,y:0.59)))
        XCTAssertFalse(try XCTUnwrap(HandMetrics.analyze(v)).victory)
        v.ringTip = CGPoint(x:0.7,y:0.61); v.littleTip = CGPoint(x:0.73,y:0.62)
        v.indexTip = CGPoint(x:0.60,y:0.78)
        XCTAssertTrue(try XCTUnwrap(HandMetrics.analyze(v)).victory)
        v.middleTip = nil
        XCTAssertFalse(try XCTUnwrap(HandMetrics.analyze(v)).victory)
    }

    func testGestureSetAndCooldown() {
        let cases: [(StageTrick, [HandSample])] = [
            (.grow,[hand(0.2,0.4),hand(0.8,0.4)]),(.shrink,[hand(0.23,0.34,0.1),hand(0.73,0.34,0.1)]),
            (.guests,[hand(0.21,0.28),hand(0.76,0.66,0.19)]),
            (.bubbles,[hand(0.21,0.62,0.2),hand(0.76,0.25)]),
            (.guests,[hand(0.76,0.66,0.23)]),(.bubbles,[hand(0.24,0.65,0.22)]),
            (.spin,[hand(0.24),hand(0.78,0.62,0.1)]),
            (.dance,[hand(0.24,0.65,0),hand(0.78)]),
            (.jump,[hand(0.24,0.65,0.1),hand(0.78,0.62,0.13)])]
        for (action,hands) in cases {
            var sensor = StageGesture()
            let events = (0..<180).compactMap { sensor.consume(person(hands:hands),time:Double($0)/30) }
            XCTAssertEqual(events,[action])
        }
        var sensor = StageGesture()
        var p = person(hands:[])
        p.face.smile = 0.64
        XCTAssertEqual((0..<64).compactMap { sensor.consume(p,time:Double($0)/30) },[.dance])
        p.face.smile = 0
        var events: [StageTrick] = []
        for i in 0..<35 {
            p.face.pitch = i%15<7 ? -0.105 : 0.01
            if let hit = sensor.consume(p,time:3+Double(i)/30) { events.append(hit) }
        }
        XCTAssertEqual(events,[.jump])
    }

    func testSubtleTurnWithWristsEvenWhenPalmsDisappear() {
        for sign: CGFloat in [-1,1] {
            var sensor = StageGesture()
            for i in 0..<55 {
                let turn = i > 9
                var p = person(hands:[],width:turn ? 0.363 : 0.4,nose:turn ? 0.5+0.034*sign : 0.5)
                if i >= 9 {
                    p.body?.joints += [
                        .init(joint:.wristLeft,position:CGPoint(x:0.21,y:0.61),confidence:1),
                        .init(joint:.wristRight,position:CGPoint(x:0.77,y:0.58),confidence:1)]
                }
                XCTAssertNil(sensor.consume(p,time:Double(i)/30))
            }
            XCTAssertGreaterThan(sensor.turnRate*Float(sign),0.32)
        }
    }

    func testCrossedWristPassVersusClap() {
        for mode in 0...2 {
            var sensor = StageGesture()
            var actions: [StageTrick] = []
            for i in 0...40 {
                let x: CGFloat = i < 5 ? 0.23 : (i < 9 || mode == 0 ? 0.47 : 0.71)
                let right = CGPoint(x:1-x,y:mode == 2 ? 0.70 : 0.55)
                let left = CGPoint(x:x,y:0.55)
                var p = person(hands:mode == 2 ? [hand(x,0.55),hand(right.x,right.y)] : [])
                if mode < 2 {
                    p.body?.joints += [.init(joint:.wristLeft,position:left,confidence:1),
                                       .init(joint:.wristRight,position:right,confidence:1)]
                }
                if let action = sensor.consume(p,time:Double(i)/30) { actions.append(action) }
            }
            XCTAssertEqual(actions,mode == 0 ? [.fireworks] : [.petals])
        }
    }

    func testDoubleVictoryAndExpressionNoise() {
        var sensor = StageGesture()
        var hands = [hand(0.2),hand(0.8)]
        hands[0].victory = true
        hands[1].victory = true
        let events = (0..<75).compactMap { sensor.consume(person(hands:hands),time:Double($0)/30) }
        XCTAssertEqual(events,[.hearts])
        for i in 0...150 {
            var p = person(hands:[])
            p.face.pitch = 0.028*sin(Float(i))
            p.face.smile = 0.48
            XCTAssertNil(sensor.consume(p,time:3+Double(i)/30))
        }
    }

    func testJumpDanceReturnToGroundAndReleaseRig() throws {
        let stage = StageScene()
        let rig = try DinosaurRig(species:DinosaurCatalog.all[0])
        stage.setDinosaur(rig)
        stage.perform(.jump)
        stage.perform(.dance)
        var peak: Float = 0, lateral: Float = 0
        for _ in 0..<480 {
            stage.updateShow(dt:1/60,turn:0)
            stage.apply(pose:.neutral)
            peak = max(peak,rig.node.simdPosition.y)
            lateral = max(lateral,abs(rig.node.simdPosition.x))
        }
        XCTAssertGreaterThan(peak,0.54)
        XCTAssertGreaterThan(lateral,0.18)
        XCTAssertEqual(rig.node.simdPosition,.zero)
        XCTAssertEqual(rig.node.simdScale,SIMD3<Float>(repeating:1))
        XCTAssertFalse(stage.isDancing)
        stage.perform(.jump)
        for _ in 0..<6 { stage.updateShow(dt:0.1,turn:0); stage.apply(pose:.neutral) }
        stage.setDinosaur(nil)
        XCTAssertEqual(rig.node.simdPosition,.zero)
    }

    func testStageCueChannelsAndRoarPriority() throws {
        let audio = RoarAudioEngine()
        defer { audio.stopAllForTesting() }
        let names = StageTrick.allCases.compactMap(\.soundName)
        let clips = try names.map { try Data(contentsOf:XCTUnwrap(ResourceLocator.soundURL(named:$0))) }
        XCTAssertEqual(Set(clips).count,14)
        XCTAssertTrue(audio.playEffect(.rain))
        XCTAssertTrue(audio.playEffect(.jump))
        XCTAssertTrue(audio.playEffect(.photo))
        XCTAssertEqual(audio.activeCount,0)
        XCTAssertEqual(audio.playingEffects,[.rain,.jump,.photo])
        XCTAssertTrue(audio.play(fileName:"roar-compsognathus",volume:0.03))
        XCTAssertTrue(audio.isDucked)
        XCTAssertTrue(audio.playEffect(.fireworks))
        XCTAssertFalse(audio.playingEffects.contains(.rain))
        XCTAssertTrue(audio.playingEffects.contains(.fireworks))
        XCTAssertTrue(audio.playEffect(.clear))
        XCTAssertTrue(audio.playingEffects.isEmpty)
        XCTAssertEqual(audio.activeCount,1)
    }

    func testArmsSweepOnAllThirtyRigs() throws {
        for species in DinosaurCatalog.all {
            let rig = try DinosaurRig(species:species)
            var pose = DinosaurPose()
            let base = try XCTUnwrap(rig.centroid(of:.armL))
            pose.armRaiseLeft = 1
            pose.armSwingLeft = -0.95
            rig.apply(pose)
            let inside = try XCTUnwrap(rig.centroid(of:.armL))
            pose.armSwingLeft = 0.95
            rig.apply(pose)
            let outside = try XCTUnwrap(rig.centroid(of:.armL))
            XCTAssertGreaterThan(inside.y-base.y,0.26,species.id)
            XCTAssertGreaterThan(outside.x-inside.x,0.19,species.id)
            XCTAssertGreaterThanOrEqual(rig.jawOpenDegrees,45,species.id)
        }
    }

    func testSmoothArmRiseAndMidrangeJaw() {
        var f = SyntheticFace()
        f.jawOpen = 0.42
        let frame = MultiPersonSynthesis.frame(people:[SyntheticPerson(face:f,hands:[.init(side:.right,position:CGPoint(x:0.76,y:0.85))])],at:0)
        let pose = PoseMapper().map(frame:frame,time:0,species:DinosaurCatalog.all[0])
        XCTAssertGreaterThan(pose.jawOpen,0.56)
        var smoother = AdaptivePoseSmoother()
        var sample = smoother.update(.neutral,timestamp:0)
        for i in 1...30 {
            let next = smoother.update(pose,timestamp:Double(i)/60)
            XCTAssertLessThan(abs(next.armRaiseLeft-sample.armRaiseLeft),0.32)
            XCTAssertGreaterThanOrEqual(next.armRaiseLeft,sample.armRaiseLeft)
            sample = next
        }
        XCTAssertGreaterThan(sample.armRaiseLeft,0.97)
    }

    func testThirtyUniqueVoicesNineScoresAndDucking() throws {
        let audio = RoarAudioEngine()
        defer { audio.stopAllForTesting() }
        for files in [RoarSoundbank.all, BackgroundFactory.themes.map { "bgm-"+$0.id }] {
            let bytes = try files.map { try Data(contentsOf:XCTUnwrap(ResourceLocator.soundURL(named:$0))) }
            XCTAssertEqual(Set(bytes).count,files.count)
        }
        XCTAssertEqual(Set(RoarSoundbank.all).count,30)
        audio.setSoundtrack("bgm-meadow")
        XCTAssertEqual(audio.currentTrack,"bgm-meadow")
        XCTAssertTrue(audio.play(fileName:"roar-compsognathus",volume:0.13))
        XCTAssertTrue(audio.isDucked)
        audio.setSoundtrack("bgm-volcano")
        XCTAssertTrue(audio.isDucked)
        RunLoop.current.run(until:Date().addingTimeInterval(2.25))
        XCTAssertFalse(audio.isDucked)
        XCTAssertEqual(audio.activeCount,0)
        XCTAssertEqual(audio.currentTrack,"bgm-volcano")
    }

    func testHatsKeepTheirBindOnAllThirtyAnimatedHeads() throws {
        for species in DinosaurCatalog.all {
            let rig = try DinosaurRig(species:species)
            XCTAssertNil(rig.holidayHat)
            rig.dressForChristmas(true)
            let hat = try XCTUnwrap(rig.holidayHat,species.id)
            let head = try XCTUnwrap(rig.bones[.head])
            rig.dressForChristmas(true)
            XCTAssertTrue(hat.parent === head)
            XCTAssertEqual(head.childNodes.filter { $0.name == "SantaHat" }.count,1)
            let initial = hat.simdWorldPosition, bind = hat.simdTransform
            for sign: Float in [-1,1] {
                var pose = DinosaurPose()
                pose.headYaw = 0.60*sign
                pose.headPitch = -0.32*sign
                pose.headRoll = 0.25*sign
                pose.jawOpen = 1
                pose.bodyLean = sign
                rig.apply(pose)
                XCTAssertGreaterThan(simd_distance(initial,hat.simdWorldPosition),0.03,species.id)
                let expected = head.simdWorldTransform * bind
                for i in 0..<4 {
                    XCTAssertLessThan(simd_distance(hat.simdWorldTransform[i],expected[i]),0.0001,species.id)
                }
            }
            rig.dressForChristmas(false)
            XCTAssertNil(hat.parent)
            XCTAssertNil(rig.holidayHat)
        }
    }

    func testLiveCuesRespectSidesProgressAndExpressions() {
        let pairs: [(MotionCue,[HandSample])] = [
            (.leftFist,[hand(0.2,0.63,0.1)]),(.rightFist,[hand(0.8,0.68,0.2)]),
            (.spin,[hand(0.2),hand(0.8,0.71,0.1)]),(.dance,[hand(0.2,0.7,0.1),hand(0.8)]),
            (.jump,[hand(0.2,0.7,0),hand(0.8,0.7,0)])]
        for (cue,hands) in pairs {
            var sensor = StageGesture()
            for i in 0...8 { XCTAssertNil(sensor.consume(person(hands:hands),time:Double(i)/30)) }
            XCTAssertEqual(sensor.observation,cue)
            XCTAssertTrue(0.1..<1 ~= sensor.progress)
            for i in 9...25 { _ = sensor.consume(person(hands:hands),time:Double(i)/30) }
            XCTAssertEqual(sensor.progress,1)
            _ = sensor.consume(nil,time:1)
            XCTAssertNil(sensor.observation)
        }
        var sensor = StageGesture()
        var p = person(hands:[])
        p.face.smile = 0.82
        for i in 0...30 { _ = sensor.consume(p,time:Double(i)/30) }
        XCTAssertEqual(sensor.observation,.smile)
        XCTAssertEqual(Set(StageTrick.allCases.compactMap(\.cue)).count,StageTrick.allCases.count-1)
    }

    func testGiftTargetsMatchViewportAndRespawnOnlyAfterDelay() throws {
        for aspect:CGFloat in [0.46,1,1.78] {
            let stage = StageScene()
            stage.setViewportAspect(aspect)
            stage.perform(.christmas)
            for _ in 0..<108 { stage.updateShow(dt:0.1,turn:0) }
            let targets = stage.giftCenters
            XCTAssertEqual(targets.count,2)
            let first = try XCTUnwrap(targets.first)
            if aspect < 0.75 {
                XCTAssertEqual(first.x,0.18,accuracy:0.001)
                XCTAssertEqual(first.y,0.31,accuracy:0.011)
            } else if aspect >= 1.3 {
                XCTAssertEqual(first.x,0.265,accuracy:0.001)
                XCTAssertEqual(first.y,0.14,accuracy:0.011)
            }
            XCTAssertFalse(stage.openGift(at:CGPoint(x:0.5,y:0.5),byHand:true))
            XCTAssertTrue(stage.openGift(at:first,byHand:false))
            XCTAssertFalse(stage.openGift(at:first,byHand:true))
            for _ in 0..<22 { stage.updateShow(dt:0.1,turn:0) }
            XCTAssertEqual(stage.giftCenters.count,1)
            for _ in 0..<7 { stage.updateShow(dt:0.1,turn:0) }
            XCTAssertEqual(stage.giftCenters.count,2)
            stage.perform(.rain)
            XCTAssertTrue(stage.giftCenters.isEmpty)
        }
    }
}
