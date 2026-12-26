import Foundation
import AVFoundation
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

/// Exercises the packaged resources, live display clock, scripted camera delivery and
/// shutter. This path only runs with an explicitly injected camera during --autotest.
@MainActor
public enum StageChecks {
    public static func run(model: AppViewModel,
                           capture: (String) -> Void,
                           check: (String,String,Bool,String) -> Void) async {
        let c = model.controller
        guard let camera = c.cameraSource as? ScriptedCameraSource,
              CommandLine.arguments.contains("--autotest") else { return }
        let tracks = BackgroundFactory.themes.map { "bgm-"+$0.id }
        let playable = (tracks+RoarSoundbank.all).filter { name in
            guard let url = ResourceLocator.soundURL(named:name),
                  let audio = try? AVAudioPlayer(contentsOf:url) else { return false }
            return audio.duration > 0.65
        }
        check("P1","30 个独立叫声与 9 首场景音乐均可解码",Set(playable).count == 39,"\(playable.count) 个文件")
        model.menuMusicEnabled = true
        model.useSimulatedInput = true
        model.groupDemo = true
        c.setSeasonSeconds(1)
        c.setSeasons(true)
        model.refresh()
        let first = model.season
        try? await Task.sleep(nanoseconds:1_370_000_000)
        check("P2","春夏自动切换，场景音乐跟随",first == "春" && model.season == "夏"
            && RoarAudioEngine.shared.currentTrack == "bgm-ocean",model.backgroundName ?? "")
        c.setSeasons(false)
        c.setSeasonSeconds(30)
        model.menuMusicEnabled = false
        check("P3","音乐开关关闭舞台伴奏",RoarAudioEngine.shared.currentTrack == nil,"")
        model.menuMusicEnabled = true
        model.showPlaybook = true
        try? await Task.sleep(nanoseconds:420_000_000)
        capture("playbook")
        model.showPlaybook = false
        c.perform(.guests)
        try? await Task.sleep(nanoseconds:1_960_000_000)
        c.perform(.fireworks)
        try? await Task.sleep(nanoseconds:1_530_000_000)
        let ids = c.slots.map(\.speciesID)+c.stage.guestIDs
        check("P4","三位玩家与四位独立访客一起看烟花",Set(ids).count == 7 && c.stage.activeEffect == .fireworks,
              ids.joined(separator:","))
        capture("festival")
        c.perform(.clear)
        model.groupDemo = false
        check("P5","清场后保留参与者",c.stage.guestIDs.isEmpty && c.stage.activeEffect == nil && c.slots.count == 3,"")
        camera.stateOnStart = .running
        model.useSimulatedInput = false
        let photo = model.lastSavedPhotoPath
        var v = SyntheticLandmarks.hand(SyntheticHand(side:.right,position:CGPoint(x:0.78,y:0.63)))
        v.indexTip = CGPoint(x:0.722,y:0.808)
        v.middleTip = CGPoint(x:0.83,y:0.81)
        v.ringTip = CGPoint(x:0.815,y:0.66)
        v.littleTip = CGPoint(x:0.84,y:0.645)
        guard let hand = HandMetrics.analyze(v) else { return }
        let before = model.shutterStarts
        c.perform(.snow)
        for _ in 0..<42 {
            var frame = MultiPersonSynthesis.frame(people:[SyntheticPerson()],at:ProcessInfo.processInfo.systemUptime)
            frame.hands = [hand]
            camera.emit(frame)
            try? await Task.sleep(nanoseconds:34_000_000)
        }
        check("P6","模拟比 V 保持一秒只启动一次倒计时",hand.victory && model.photoCountdown != nil && c.lastTrick == .photo,"")
        try? await Task.sleep(nanoseconds:3_480_000_000)
        let path = model.lastSavedPhotoPath
        check("P7","手势合照写入测试目录",path != nil && path != photo && FileManager.default.fileExists(atPath:path ?? ""),"")
        capture("snow")
        let names = StageTrick.allCases.compactMap(\.soundName)
        let decoded = names.filter { name in
            guard let url = ResourceLocator.soundURL(named:name),
                  let player = try? AVAudioPlayer(contentsOf:url) else { return false }
            return player.duration >= 0.4
        }
        check("P8","互动音效可解码，快门播放且保留雪声",Set(decoded).count == 14 &&
              model.shutterStarts == before+1 && RoarAudioEngine.shared.playingEffects.contains(.snow),
              "\(decoded.count) 个音效")
        c.perform(.hearts)
        try? await Task.sleep(nanoseconds:470_000_000)
        let next = model.saveStagePhoto()
        try? await Task.sleep(nanoseconds:760_000_000)
        check("P9","连续两张照片分别保存并叠放",next != nil && next != path && model.prints.count == 2
              && model.shutterStarts == before+2 && RoarAudioEngine.shared.playingEffects.contains(.hearts)
              && !RoarAudioEngine.shared.playingEffects.contains(.snow),"")
        capture("photo-stack")
        model.openAlbum(at:model.prints.first?.id)
        let pickedOlder = model.album.indices.contains(model.photoIndex) &&
            model.album[model.photoIndex].resolvingSymlinksInPath() == model.prints.first?.id.resolvingSymlinksInPath()
        model.closeAlbum()
        model.openAlbum(at:model.prints.last?.id)
        let newestIndex = model.photoIndex
        model.changePhoto(by:-1)
        let older = model.album.indices.contains(model.photoIndex) && model.album[model.photoIndex].resolvingSymlinksInPath().path == path.map { URL(fileURLWithPath:$0).resolvingSymlinksInPath().path }
        model.changePhoto(by:1)
        check("P10","预览时暂停手势，前后切换回到最新一张",pickedOlder && older && newestIndex == model.photoIndex && c.gesturesPaused,"选中旧照片 \(pickedOlder)，返回上一张 \(older)")
        try? await Task.sleep(nanoseconds:440_000_000)
        capture("album")
        try? await Task.sleep(nanoseconds:4_650_000_000)
        let opened = model.albumOpen && model.album.count > 1
        model.closeAlbum()
        c.perform(.clear)
        check("P11","照片独立过期，预览保留，关闭后恢复手势，清场停音",opened && model.prints.isEmpty &&
              !c.gesturesPaused && RoarAudioEngine.shared.playingEffects.isEmpty,"")
        c.perform(.christmas)
        try? await Task.sleep(nanoseconds:1_830_000_000)
        capture("christmas")
        let winter = c.backgroundTheme?.id == "christmas" && c.stage.activeEffect == .christmas
            && RoarAudioEngine.shared.currentTrack == "bgm-christmas"
            && RoarAudioEngine.shared.playingEffects.contains(.christmas)
        c.cycleBackground()
        check("P12","圣诞小镇背景音乐、礼物和铃声，离开后停止",winter &&
              c.stage.activeEffect == nil && !RoarAudioEngine.shared.playingEffects.contains(.christmas),"")
        let hatsOff = c.stage.occupiedSlots.allSatisfy { c.stage.rigInSlot($0)?.holidayHat == nil }
        model.useSimulatedInput = true
        model.groupDemo = true
        c.perform(.christmas)
        c.perform(.guests)
        try? await Task.sleep(nanoseconds:2_300_000_000)
        capture("hats-group")
        let hats = c.stage.occupiedSlots.filter { c.stage.rigInSlot($0)?.holidayHat != nil }.count
        check("P13","切离圣诞脱帽，返回后全部玩家和访客戴帽",hatsOff && hats == 3 && c.stage.hattedGuestCount == 4,
              "\(hats) 位玩家，\(c.stage.hattedGuestCount) 位访客")
        c.perform(.clear)
        model.groupDemo = false
        model.useSimulatedInput = false
        model.revealControls()
        let revealed = model.controlsVisible
        try? await Task.sleep(nanoseconds:3_290_000_000)
        for _ in 0..<30 {
            var frame = MultiPersonSynthesis.frame(people:[SyntheticPerson()],at:ProcessInfo.processInfo.systemUptime)
            frame.hands = [HandSample(side:.left,position:CGPoint(x:0.24,y:0.72),openness:0.16,roll:0,confidence:1)]
            camera.emit(frame)
            try? await Task.sleep(nanoseconds:34_000_000)
        }
        capture("recognized")
        let matched = model.liveCue == .leftFist && model.hintCue == .leftFist && c.lastTrick == .bubbles
        try? await Task.sleep(nanoseconds:900_000_000)
        check("P14","操作栏空闲 3 秒收起，左拳识别与提示同步，松手后消退",
            revealed && !model.controlsVisible && matched && model.liveCue == nil,
            "唤醒 \(revealed)，收起 \(!model.controlsVisible)，匹配 \(matched)，消退 \(model.liveCue == nil)")
        for _ in 0..<27 {
            var frame = MultiPersonSynthesis.frame(people:[SyntheticPerson()],at:ProcessInfo.processInfo.systemUptime)
            frame.hands = [HandSample(side:.right,position:CGPoint(x:0.76,y:0.72),openness:0.15,roll:0,confidence:1)]
            camera.emit(frame)
            try? await Task.sleep(nanoseconds:34_000_000)
        }
        check("P15","右拳触发伙伴，左右反馈相互独立",matched && model.liveCue == .rightFist
            && model.hintCue == .rightFist && c.lastTrick == .guests,"")
        capture("right-fist")
        c.perform(.clear)
        let voiceDefault = model.voiceEnabled && model.listening
        model.simulateSpeech("跳",final:false)
        model.simulateSpeech("跳舞",final:false)
        try? await Task.sleep(nanoseconds:480_000_000)
        let partial = c.lastTrick == .dance && c.stage.isDancing && model.stageHint == "听到了 · 跳舞"
        model.simulateSpeech("跳舞")
        capture("voice-dance")
        check("P16","语音默认开启，中间识别结果稳定后跳舞",voiceDefault && partial,"")
        let shots = model.shutterStarts
        model.simulateSpeech("不要拍照")
        let negative = model.photoCountdown == nil
        model.simulateSpeech("帮我拍张照",final:false)
        try? await Task.sleep(nanoseconds:480_000_000)
        model.simulateSpeech("帮我拍张照。")
        let countdown = model.photoCountdown != nil
        try? await Task.sleep(nanoseconds:3_450_000_000)
        check("P17","忽略否定句，重复听写只启动一次倒计时并生成照片",
              negative && countdown && model.shutterStarts == shots+1 && !model.prints.isEmpty,"")
        model.showPlaybook = true
        let paused = !model.listening
        model.simulateSpeech("烟花")
        model.showPlaybook = false
        let resumed = model.listening && c.lastTrick == .photo
        model.simulateSpeech("关闭语音")
        model.simulateSpeech("下雪")
        let muted = !model.listening && !model.voiceEnabled && c.lastTrick == .photo
        model.toggleVoice()
        model.simulateSpeech("放烟花")
        let heard = model.listening && c.lastTrick == .fireworks
        model.back()
        check("P18","玩法暂停，关闭语音后不执行，重开生效，退场停麦",
            paused && resumed && muted && heard && !model.listening,"")
    }
}
