import Foundation

/// All effects can also be launched from the play panel, including in the camera-free demo.
public enum StageTrick: String, CaseIterable {
    case christmas = "圣诞礼物"
    case rain = "太阳雨", snow = "下雪", fireworks = "烟花", guests = "召唤伙伴"
    case grow = "变大", shrink = "变小", bubbles = "彩虹泡泡", petals = "花瓣雨"
    case photo = "拍照", spin = "转一圈", jump = "弹跳", dance = "跳舞"
    case hearts = "爱心派对", clear = "恢复舞台"

    public var guide: String {
        switch self {
        case .christmas: return "一手比 V，另一手张开"
        case .rain: return "在画面左边来回挥手"
        case .snow: return "在画面右边来回挥手"
        case .fireworks: return "张开双手，快速合掌"
        case .guests: return "举起右手握拳"
        case .grow: return "在胸前向两边张开手掌"
        case .shrink: return "在胸前握紧双拳"
        case .bubbles: return "举起左手握拳"
        case .petals: return "双手交叉挥动"
        case .photo: return "脸旁单手比 V 保持 1 秒"
        case .spin: return "左手张开，右手握拳"
        case .jump: return "高举双拳，或点头两次"
        case .dance: return "左拳右掌，或保持笑容"
        case .hearts: return "双手一起比 V"
        case .clear: return "清空特效并重置视角"
        }
    }

    public var icon: String {
        switch self {
        case .christmas: return "gift.fill"
        case .rain: return "cloud.sun.rain.fill"
        case .snow: return "snowflake"
        case .fireworks: return "sparkles"
        case .guests: return "pawprint.fill"
        case .grow: return "arrow.up.left.and.arrow.down.right"
        case .shrink: return "arrow.down.right.and.arrow.up.left"
        case .bubbles: return "bubbles.and.sparkles"
        case .petals: return "camera.macro"
        case .photo: return "camera.fill"
        case .spin: return "rotate.3d"
        case .jump: return "arrow.up.circle.fill"
        case .dance: return "music.note"
        case .hearts: return "heart.fill"
        case .clear: return "arrow.counterclockwise"
        }
    }
}

/// Describes what the camera saw, separately from the effect it might trigger.
public enum MotionCue: String, CaseIterable {
    case leftFist = "举起左拳", rightFist = "举起右拳"
    case leftPalm = "举起左手", rightPalm = "举起右手"
    case waveLeft = "左手挥动", waveRight = "右手挥动"
    case bothUp = "举起双手", turnLeft = "向左转肩", turnRight = "向右转肩"
    case spread = "胸前张掌", squeeze = "胸前握拳", jump = "高举双拳"
    case clap = "快速合掌", cross = "交叉挥手", spin = "左掌右拳", dance = "左拳右掌"
    case photo = "单手比 V", hearts = "双手比 V", christmas = "比 V 加张掌", catchGift = "接住礼物"
    case smile = "保持笑容", nod = "点头", doubleNod = "点头两次", mouth = "张嘴"
    case blink = "眨眼", headLeft = "向左转头", headRight = "向右转头"
}

extension StageTrick {
    public var cue: MotionCue? {
        switch self {
        case .bubbles: return .leftFist
        case .guests: return .rightFist
        case .rain: return .waveLeft
        case .snow: return .waveRight
        case .fireworks: return .clap
        case .spin: return .spin
        case .dance: return .dance
        case .jump: return .jump
        case .petals: return .cross
        case .christmas: return .christmas
        case .grow: return .spread
        case .shrink: return .squeeze
        case .photo: return .photo
        case .hearts: return .hearts
        case .clear: return nil
        }
    }
}

/// One director per primary participant. Durations use capture time so a frozen image
/// never completes a hold. Camera yaw velocity is eased separately at display rate.
struct StageGesture {
    private(set) var observation: MotionCue?
    private(set) var progress: Double = 0
    private var lastTime: Double?
    private var owner: Int?
    private var held: StageTrick?
    private var since = 0.0
    private var latched = false
    private var lastHold = -10.0
    private var lastRaised = -10.0
    private var nextAllowed = [StageTrick:Double]()
    private var gate = 0.0
    private var waveSide: HandSide?
    private var extreme: CGFloat = 0
    private var direction: CGFloat = 0
    private var reversals = 0
    private var waveTime = 0.0
    private var wideTime = -10.0
    private var clapAt: Double?
    private var passAt = -10.0
    private var crossed = false
    private var nodStart: Double?
    private var nodLow: Float = 0
    private var nodRest: Float = 0
    private var lastNod = -10.0
    private var raisedAt: Double?
    private var turnAt: Double?
    private var shoulderSpan: CGFloat = 0
    private var bias: CGFloat = 0
    private var filtered: CGFloat = 0
    private(set) var turnRate: Float = 0
    private(set) var turningReady = false
    private var turnDirection: CGFloat = 0

    mutating func consume(_ person: PersonTracker.Person?, time t: Double) -> StageTrick? {
        guard let p = person, p.isPresent else {
            resetMotion()
            return nil
        }
        if owner != p.id {
            resetMotion()
            owner = p.id
        }
        if let last = lastTime, t <= last { return nil }
        if let last = lastTime, t-last > 0.29 { resetMotion() }
        let dt = min(0.1,t-(lastTime ?? t))
        lastTime = t
        let box = p.face.boundingBox
        let w = max(0.12, min(0.38,box.width))
        let high = box.midY - 0.16*box.height
        let chest = box.midY - 1.02*box.height
        let hands = p.hands.filter { $0.confidence > 0.18 }.sorted { $0.position.x < $1.position.x }
        var action: StageTrick?
        var delay = 0.62
        let lifted = hands.filter { $0.position.y > high-0.015 }
        let wrists = [BodyJoint.wristLeft, .wristRight].compactMap { p.body?.position(of:$0) }
        let bothUp = lifted.count == 2 || (wrists.count == 2 && wrists.allSatisfy { $0.y > high-0.035 })
        let open = lifted.allSatisfy { !$0.victory && $0.openness > 0.31 }
        updateTurn(p, raised: bothUp && open, time:t, dt:dt)
        if lifted.count != 1 { waveSide = nil }
        if !lifted.isEmpty || bothUp { nodStart = nil; lastNod = -10 }
        if let hit = sweep(hands,wrists:wrists,body:p.body,width:w,box:box,time:t) {
            action = hit
            delay = 0
        } else if hands.count == 2, min(hands[0].position.y,hands[1].position.y) > chest,
                  !crossed, hands[1].position.x-hands[0].position.x > 0.85*w {
            let l = hands[0], r = hands[1]
            let gap = r.position.x-l.position.x
            // A relaxed hand near the waist must not turn a raised fist into a duet.
            let pair = lifted.count != 1 || abs(l.position.y-r.position.y) < box.height*0.50
            if l.victory && r.victory && lifted.count == 2 {
                action = .hearts
            } else if lifted.count == 2 && ((l.victory && r.openness > 0.61) || (r.victory && l.openness > 0.61)) {
                action = .christmas
            } else if !l.victory && !r.victory {
                if pair && l.openness > 0.56 && r.openness < 0.31 { action = .spin }
                else if pair && r.openness > 0.56 && l.openness < 0.31 { action = .dance }
                else if l.openness < 0.31 && r.openness < 0.31 {
                    if lifted.count == 2 { action = .jump }
                    else if max(l.position.y,r.position.y) < high-0.025 { action = .shrink }
                } else if lifted.isEmpty && gap > w*1.69 && min(l.openness,r.openness) > 0.67 {
                    action = .grow
                }
            }
            delay = action == .christmas ? 0.72 : 0.43
        }
        if action == nil, lifted.count == 1, !bothUp, !crossed, let hand = lifted.first {
            if hand.victory {
                action = .photo
                delay = 1
                waveSide = nil
            } else if hand.openness < 0.31 {
                action = hand.position.x < box.midX ? .bubbles : .guests
                delay = 0.48
                waveSide = nil
            } else if hand.openness > 0.46 {
                let x = hand.position.x-box.midX
                if waveSide != hand.side || t-waveTime > 0.63 {
                    waveSide = hand.side
                    direction = 0
                    extreme = x
                    reversals = 0
                    waveTime = t
                }
                let d = x-extreme
                if direction*d > 0 { extreme = x }
                else if abs(d) > max(0.048,w*0.34) {
                    if direction != 0 { reversals += 1 }
                    direction = d > 0 ? 1 : -1
                    waveTime = t
                    extreme = x
                    if reversals >= 2 {
                        action = hand.side == .left ? .rain : .snow
                        waveSide = nil
                        delay = 0
                    }
                }
            }
        } else if action == nil, lifted.isEmpty, !bothUp, !crossed {
            if doubleNod(p.face.pitch,time:t) { action = .jump; delay = 0 }
            else if p.face.smile > (held == .dance ? 0.42 : 0.60) {
                action = .dance
                delay = 0.68
            }
        }
        observation = action?.cue
        if lifted.isEmpty && action == .dance { observation = .smile }
        if lifted.isEmpty && action == .jump { observation = .doubleNod }
        if observation == nil {
            if bothUp && open {
                observation = turnRate < 0 ? .turnLeft : (turnRate > 0 ? .turnRight : .bothUp)
            } else if let palm = lifted.first, palm.openness > 0.46 && !crossed {
                let moving = direction != 0 && t-waveTime < 0.38
                if palm.side == .left { observation = moving ? .waveLeft : .leftPalm }
                else { observation = moving ? .waveRight : .rightPalm }
            } else if nodStart != nil { observation = .nod }
            else if p.face.jawOpen > 0.48 { observation = .mouth }
            else if max(p.face.blinkLeft,p.face.blinkRight) > 0.72 { observation = .blink }
            else if abs(p.face.yaw) > 0.27 { observation = p.face.yaw > 0 ? .headRight : .headLeft }
        }
        progress = 0
        // One missed palm should not restart a one-second pose. A sample that
        // missed the pose cannot complete the hold or fire the shutter.
        if action == nil, held != nil, t-lastHold < 0.15 { return nil }
        if action != nil { lastHold = t }
        if held != action { held = action; since = t; latched = false }
        if action != nil && delay > 0 { progress = min(1,max(0,(t-since)/delay)) }
        guard let action, !latched, t-since >= delay, t >= gate, t >= nextAllowed[action,default:0] else { return nil }
        latched = true
        gate = t+0.78
        nextAllowed[action] = t+(action == .photo ? 3.3 : action == .guests ? 4 : action == .dance ? 5 : 2.2)
        return action
    }

    mutating func resetMotion() {
        let allowed = nextAllowed
        let cool = gate
        self = StageGesture()
        nextAllowed = allowed
        gate = cool
    }

    // The tracker sorts palms by screen position every frame. Anatomical wrist order
    // relative to the shoulders survives a crossing, even when one palm is occluded.
    private mutating func sweep(_ hands: [HandSample], wrists: [CGPoint], body: BodySample?,
                                width w: CGFloat, box: CGRect, time t: Double) -> StageTrick? {
        let points = wrists.count == 2 ? wrists : hands.map(\.position)
        if points.count == 2, min(points[0].y,points[1].y) > box.midY - 1.32*box.height {
            let dx = points[1].x-points[0].x
            let dy = abs(points[1].y-points[0].y)
            let gap = abs(dx)
            var reversed = false
            if wrists.count == 2, let left = body?.position(of:.shoulderLeft),
               let right = body?.position(of:.shoulderRight) {
                reversed = dx*(right.x-left.x) < 0 && gap > w*0.21
            }
            if !reversed && gap > w*0.74 && wrists.count == 2 { crossed = false }
            if !reversed && gap > w*1.16 {
                wideTime = t
                crossed = false
            }
            if t-wideTime < 0.73 && gap < 0.72*w {
                if dy > box.height*0.18 { passAt = t; clapAt = nil }
                else if t-wideTime < 0.48 && clapAt == nil && t-passAt > 0.35 { clapAt = t }
            }
            let pass = wrists.count < 2 && t-passAt < 0.42 && gap > w*0.85
            if !crossed && ((reversed && (t-wideTime < 0.95 || clapAt != nil)) || pass) {
                crossed = true
                clapAt = nil
                passAt = -10
                wideTime = -10
                return .petals
            }
        } else if t-wideTime > 0.8 { crossed = false }
        // Delay the clap just enough to disambiguate palms passing through each other.
        if let clapAt, t-clapAt > 0.21 {
            self.clapAt = nil
            wideTime = -10
            return .fireworks
        }
        return nil
    }

    private mutating func doubleNod(_ pitch: Float, time t: Double) -> Bool {
        if let start = nodStart {
            nodLow = min(nodLow,pitch)
            if t-start > 0.85 { nodStart = nil; lastNod = -10; nodRest = pitch }
            else if pitch > nodLow+0.057 && pitch > nodRest-0.052 {
                nodStart = nil
                if t-start < 0.065 || t-lastNod < 0.19 { return false }
                if t-lastNod < 1.45 { lastNod = -10; return true }
                lastNod = t
            }
        } else if pitch < nodRest-0.085 {
            nodStart = t
            nodLow = pitch
        } else {
            nodRest += (pitch-nodRest)*0.09
        }
        return false
    }

    private mutating func updateTurn(_ p: PersonTracker.Person, raised: Bool, time t: Double, dt: Double) {
        guard let body = p.body, let l = body.position(of: .shoulderLeft),
              let r = body.position(of: .shoulderRight), abs(r.x-l.x) > 0.075 else {
            turnRate = 0
            if t-lastRaised > 0.14 { stopTurn() }
            return
        }
        let width = abs(r.x-l.x)
        let nose = body.position(of: .nose)?.x ?? p.face.boundingBox.midX
        let offset = (nose - (l.x+r.x)/2) / width
        // Learn the resting span before the hands rise. Turning while raising the
        // arms should not redefine the narrower shoulder span as the neutral pose.
        if shoulderSpan == 0 { shoulderSpan = width; bias = offset }
        guard raised else {
            if t-lastRaised > 0.35 {
                shoulderSpan += (width-shoulderSpan)*0.17
                bias += (offset-bias)*0.17
            }
            stopTurn()
            return
        }
        lastRaised = t
        if raisedAt == nil { raisedAt = t }
        if t-(raisedAt ?? t) < 0.22 {
            if width > shoulderSpan { shoulderSpan += (width-shoulderSpan)*0.28 }
            return
        }
        turningReady = true
        let contraction = 1-width/shoulderSpan
        let strength = max(0,min(1,(contraction-0.028)/0.085))
        let target = max(-0.42,min(0.42,offset-bias + CGFloat(p.face.yaw)*0.15))*strength
        filtered += (target-filtered)*(1-exp(-dt/0.087))
        let sign: CGFloat = filtered >= 0 ? 1 : -1
        if abs(filtered) < 0.026 || turnDirection*sign < 0 || abs(target) < 0.018 {
            turnAt = nil; turnRate = 0; turnDirection = 0
        } else if abs(filtered) > 0.049 || turnDirection != 0 {
            if turnAt == nil { turnAt = t; turnDirection = sign }
            if t-(turnAt ?? t) >= 0.175 {
                turnRate = Float(sign)*min(1.24,Float(abs(filtered)-0.018)*7.6)
            }
        }
    }

    private mutating func stopTurn() {
        raisedAt = nil
        turnAt = nil
        turningReady = false
        turnDirection = 0
        turnRate = 0
        filtered = 0
    }
}
