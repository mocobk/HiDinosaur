import Foundation

/// The spoken names of every playbook action also work as commands.
public enum VoiceCommand: Equatable {
    case trick(StageTrick)
    case motion(MotionCue)
    case nextScene, resetView, seasons(Bool), silence

    public var title: String {
        switch self {
        case .trick(let trick): return trick.rawValue
        case .motion(let cue): return cue.rawValue
        case .nextScene: return "切换场景"
        case .resetView: return "重置视角"
        case .seasons(let enabled): return enabled ? "开启四季" : "关闭四季"
        case .silence: return "关闭语音"
        }
    }

    private static let vocabulary: [String:VoiceCommand] = {
        var words = [String:VoiceCommand]()
        func add(_ command:VoiceCommand,_ names:String) {
            for name in names.split(separator:" ") { words[String(name)] = command }
        }
        for trick in StageTrick.allCases { add(.trick(trick),trick.rawValue) }
        add(.trick(.photo),"拍个照 拍张照 拍照片 照相 合照 合影 拍张照片 拍一张 单手比V 单手比耶 帮我拍一张 拍一张照片 拍个照片")
        add(.trick(.dance),"跳个舞 跳支舞 跳一段舞 跳一跳舞 跳一支舞 跳舞吧 左拳右掌 左手握拳右手张开 保持笑容")
        add(.trick(.jump),"跳一下 跳一跳 弹一下 跳高 跳起来 起跳 蹦一下 点头两次 连续点头两次 高举双拳")
        add(.trick(.rain),"下雨 下雨吧 来场雨 左手挥动")
        add(.trick(.snow),"下雪吧 飘雪 右手挥动")
        add(.trick(.fireworks),"放烟花 烟花秀 烟火 放烟火 合掌 拍手 快速合掌")
        add(.trick(.petals),"花瓣 撒花 下花瓣雨 交叉挥手 双手交叉挥动")
        add(.trick(.bubbles),"泡泡 吹泡泡 彩虹气泡 举起左拳 举左拳 左手握拳 左拳")
        add(.trick(.guests),"召唤朋友 召唤恐龙 召唤小伙伴 叫朋友 举起右拳 举右拳 右手握拳 右拳")
        add(.trick(.spin),"转圈 转个圈 转一转 转身 旋转 左掌右拳 左手张开右手握拳")
        add(.trick(.grow),"放大 长大 变大点 胸前张掌")
        add(.trick(.shrink),"缩小 变小点 胸前握拳")
        add(.trick(.hearts),"爱心 比心 双手比V 双手比耶")
        add(.trick(.christmas),"圣诞节 圣诞小镇 圣诞帽 礼物雨 圣诞礼物雨 比V加张掌")
        add(.trick(.clear),"清场 清空 清除特效 恢复原样 重置舞台 停止表演")
        add(.motion(.catchGift),"拆礼物 拆开礼物 开礼物 打开礼物 拆礼盒")
        add(.motion(.mouth),"吼叫 叫一声 吼一声 咆哮 张嘴巴")
        add(.motion(.smile),"微笑 笑一笑 笑一个")
        add(.motion(.blink),"眨眨眼 眨眼睛")
        add(.motion(.nod),"点点头 点一下头")
        add(.motion(.headLeft),"向左看 看左边")
        add(.motion(.headRight),"向右看 看右边")
        add(.motion(.leftPalm),"举左手 抬左手 左手举起来")
        add(.motion(.rightPalm),"举右手 抬右手 右手举起来")
        add(.motion(.bothUp),"举手 举双手 双手举起来")
        add(.motion(.turnLeft),"向左转 往左转 左转 左转视角")
        add(.motion(.turnRight),"向右转 往右转 右转 右转视角")
        add(.motion(.waveRight),"挥手 挥挥手 打招呼 挥一下手")
        add(.nextScene,"换场景 切换场景 下一个场景 换背景 换个背景 切换背景")
        add(.resetView,"重置视角 视角回正 回到正面")
        add(.seasons(true),"开启四季 开启四季轮换 自动换季")
        add(.seasons(false),"关闭四季 关闭四季轮换 停止换季")
        add(.silence,"关闭语音 停止听写 关闭麦克风")
        for cue in MotionCue.allCases {
            let label = cue.rawValue.replacingOccurrences(of:" ",with:"")
            if words[label] == nil { words[label] = .motion(cue) }
        }
        return words
    }()

    public static var hints: [String] {
        StageTrick.allCases.map(\.rawValue) + ["拍张照","跳个舞","跳起来","放烟花","下雨","圣诞小镇","拆礼物","吼一声","举起右拳","举起左拳","换场景","挥挥手","向左转","向右转","关闭语音"]
    }

    /// Only accept a complete request. Don't fire on a mention in a sentence,
    /// a question, or a negative such as “不要拍照”.
    public static func parse(_ text:String) -> VoiceCommand? {
        guard !text.contains("？"), !text.contains("?") else { return nil }
        var phrase = text.uppercased().filter { $0.isLetter || $0.isNumber }
        phrase = phrase.replacingOccurrences(of:"1",with:"一").replacingOccurrences(of:"2次",with:"两次")
        let prefixes = ["请帮我","可不可以","帮我","麻烦你","请你","请","小恐龙","恐龙","给我","我想要","来一个","我要","来个","再来","再","快点","快"]
        while let last = phrase.last, "呀吧啊啦哦咯".contains(last) { phrase.removeLast() }
        // “快” can be a request prefix or part of a command such as 快速合掌.
        while vocabulary[phrase] == nil, let prefix = prefixes.first(where:{ phrase.hasPrefix($0) }) {
            phrase.removeFirst(prefix.count)
        }
        return vocabulary[phrase]
    }
}

/// Apple Speech can revise an utterance repeatedly, then return the same text
/// as a final result. Keep the boundary of the last accepted command.
public struct VoiceTranscript {
    public init() {}
    private var consumed = ""
    private var last: VoiceCommand?
    private var lastAt = -100.0
    public mutating func newRequest() { consumed = "" }

    public mutating func accept(_ text:String, at time:Double) -> VoiceCommand? {
        let line = text.filter { !$0.isWhitespace }
        guard !line.isEmpty, line != consumed else { return nil }
        let suffix = consumed.isEmpty || !line.hasPrefix(consumed) ? line : String(line.dropFirst(consumed.count))
        guard let action = VoiceCommand.parse(suffix) else { return nil }
        consumed = line
        guard time-lastAt >= (action == last ? 1.15 : 0.32) else { return nil }
        last = action
        lastAt = time
        return action
    }
}

/// A spoken performance eases back into the player's current pose.
struct SpokenMotion {
    let cue:MotionCue
    let start:Double

    func apply(to pose:inout DinosaurPose, time:Double) {
        let t = Float(time-start)
        guard t >= 0 && t < 1.65 else { return }
        let u = min(1,min(t/0.26,(1.65-t)/0.36))
        let weight = u*u*(3-2*u)
        func blend(_ value:Float,_ target:Float) -> Float { value+(target-value)*weight }
        switch cue {
        case .mouth: pose.jawOpen = blend(pose.jawOpen,0.98)
        case .blink:
            let blink = pow(max(0,cos(9*(t-0.36))),4)
            pose.blinkLeft = blend(pose.blinkLeft,blink)
            pose.blinkRight = blend(pose.blinkRight,blink)
        case .smile: pose.smile = blend(pose.smile,1)
        case .nod: pose.headPitch = blend(pose.headPitch,0.28*cos(5*t))
        case .headLeft,.headRight: pose.headYaw = blend(pose.headYaw,cue == .headLeft ? -0.56 : 0.56)
        case .leftPalm,.rightPalm,.bothUp,.waveRight,.waveLeft:
            if cue != .rightPalm && cue != .waveRight {
                pose.armRaiseRight = blend(pose.armRaiseRight,1)
                pose.armSwingRight = blend(pose.armSwingRight,cue == .waveLeft ? sin(11*t) : -0.2)
            }
            if cue != .leftPalm && cue != .waveLeft {
                pose.armRaiseLeft = blend(pose.armRaiseLeft,1)
                pose.armSwingLeft = blend(pose.armSwingLeft,cue == .waveRight ? sin(11*t) : 0.2)
            }
            pose.walkStrength = blend(pose.walkStrength,0)
        default: break
        }
    }
}
