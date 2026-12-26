import Foundation
import SceneKit
import CoreGraphics

/// Bounded, camera-relative SceneKit effects. Rendering the same scene offscreen
/// includes the visible particles in souvenir photos without any of the UI.
final class StageEffects {
    private let root = SCNNode()
    private var particles: [SCNNode] = []
    private var start = 0.0
    private var giftTargets = [Int:(center:CGPoint,radius:CGFloat)]()
    private var opened = [Int:Double]()
    private var bursts: [(node:SCNNode,start:Double)] = []
    private var aspect:CGFloat = 1
    var giftCenters: [CGPoint] { giftTargets.keys.sorted().compactMap { giftTargets[$0]?.center } }

    /// Coordinates in the rendered viewport, with the origin at bottom left.
    func unwrap(at point:CGPoint, time:Double, byHand:Bool) -> Bool {
        guard kind == .christmas else { return false }
        var best: (Int,CGFloat)?
        for (i,target) in giftTargets {
            let distance = hypot((point.x-target.center.x)*aspect,point.y-target.center.y)
            let radius = max(target.radius,min(1,aspect)*(byHand ? 0.088 : 0.057))
            if distance <= radius && distance < (best?.1 ?? .infinity) { best = (i,distance) }
        }
        guard let (i,_) = best else { return false }
        giftTargets.removeValue(forKey:i)
        opened[i] = time
        let gift = particles[i]
        gift.isHidden = true
        let burst = SCNNode()
        burst.simdPosition = gift.simdPosition
        burst.simdScale = gift.simdScale
        for j in 0..<14 {
            let star = SCNNode(geometry:plane(.christmas,palette[j%palette.count]))
            burst.addChildNode(star)
        }
        root.addChildNode(burst)
        bursts.append((burst,time))
        return true
    }

    private func animateStars(_ time:Double) {
        bursts.removeAll { item in
            let t = Float(time-item.start)
            if t >= 0.94 { item.node.removeFromParentNode(); return true }
            for (j,star) in item.node.childNodes.enumerated() {
                let a = 2.4*Float(j)
                let d = (1-exp(-t*4))*(1.1+Float(j%3)*0.54)
                star.simdPosition = [cos(a)*d,sin(a)*d+1.5*t-2.5*t*t,0]
                star.simdScale = SIMD3(repeating:(0.48+0.18*cos(a))*(1-t))
                star.simdEulerAngles.z = a+5*t
            }
            return false
        }
    }
    private var duration = 0.0
    private(set) var kind: StageTrick?
    private var planes: [String:SCNPlane] = [:]
    private let palette: [UInt32] = [0xffbc31,0xff5484,0x34d8ff,0xc38aff,0x52f6ab,0xff9546]

    func clear() {
        giftTargets.removeAll()
        opened.removeAll()
        bursts.forEach { $0.node.removeFromParentNode() }
        bursts.removeAll()
        root.removeFromParentNode()
        particles.forEach { $0.removeFromParentNode() }
        particles.removeAll(keepingCapacity:true)
        kind = nil
    }

    func launch(_ action: StageTrick, on camera: SCNNode, at time: Double) {
        clear()
        start = time
        kind = action
        root.name = "StageEffects"
        camera.addChildNode(root)
        let count: Int
        switch action {
        case .fireworks: count = 3*49; duration = 6.7
        case .rain: count = 155; duration = 12
        case .snow: count = 102; duration = 14
        case .petals: count = 76; duration = 9
        case .christmas: count = 100; duration = .infinity
        case .hearts: count = 55; duration = 8
        case .bubbles: count = 48; duration = 10
        default: clear(); return
        }
        for i in 0..<count {
            let color: UInt32
            switch action {
            case .fireworks: color = palette[(i/49*2+i%2)%palette.count]
            case .snow: color = 0xffffff
            case .rain: color = 0xbdefff
            case .christmas: color = i < 48 ? 0xffda64 : 0xffffff
            case .hearts: color = [0xff246c,0xff7098,0xffb2cd,0xff5538][i%4]
            case .petals: color = [0xff548c,0xffadc4,0xffcd61][i%3]
            default: color = palette[i%palette.count]
            }
            let node: SCNNode
            if action == .christmas && i < 12 { node = HolidayParcel.make(i) }
            else { node = SCNNode(geometry:plane(action == .christmas && i >= 48 ? .snow : action,color)) }
            root.addChildNode(node)
            particles.append(node)
        }
    }

    /// Draw sprite masks once, sharing the material and texture across particles.
    private func plane(_ action: StageTrick, _ rgb: UInt32) -> SCNPlane {
        let key = action.rawValue+String(rgb)
        if let cached = planes[key] { return cached }
        let g = SCNPlane(width:1,height:1)
        let m = SCNMaterial()
        let ctx = CGContext(data:nil,width:96,height:96,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let r = CGFloat((rgb>>16)&255)/255, b = CGFloat(rgb&255)/255, green = CGFloat((rgb>>8)&255)/255
        ctx.setFillColor(red:r,green:green,blue:b,alpha:1)
        ctx.setStrokeColor(red:r,green:green,blue:b,alpha:0.98)
        ctx.setShadow(offset:.zero,blur:9,color:CGColor(red:r,green:green,blue:b,alpha:1))
        let disc = CGRect(x:7,y:7,width:82,height:82)
        switch action {
        case .snow:
            ctx.translateBy(x:48,y:48)
            ctx.setLineWidth(5)
            ctx.setLineCap(.round)
            for _ in 0..<6 {
                ctx.move(to:.zero); ctx.addLine(to:CGPoint(x:0,y:40))
                ctx.move(to:CGPoint(x:-10,y:32)); ctx.addLine(to:CGPoint(x:0,y:21))
                ctx.addLine(to:CGPoint(x:10,y:32))
                ctx.strokePath()
                ctx.rotate(by:.pi/3)
            }
        case .bubbles:
            ctx.setLineWidth(3)
            ctx.strokeEllipse(in:disc)
            ctx.setFillColor(red:r,green:green,blue:b,alpha:0.16)
            ctx.fillEllipse(in:disc)
            ctx.setStrokeColor(gray:1,alpha:0.94)
            ctx.setLineWidth(6); ctx.setLineCap(.round)
            ctx.addArc(center:CGPoint(x:48,y:48),radius:32,startAngle:1.9,endAngle:2.68,clockwise:false)
            ctx.strokePath()
            ctx.setFillColor(gray:1,alpha:0.84)
            ctx.fillEllipse(in:CGRect(x:66,y:20,width:9,height:9))
        case .christmas:
            ctx.translateBy(x:48,y:48)
            for i in 0..<10 {
                let theta = CGFloat(i)*CGFloat.pi/5
                let radius: CGFloat = i%2 == 0 ? 40 : 18
                let p = CGPoint(x:sin(theta)*radius,y:cos(theta)*radius)
                if i == 0 { ctx.move(to:p) } else { ctx.addLine(to:p) }
            }
            ctx.closePath()
            ctx.fillPath()
            ctx.setFillColor(gray:1,alpha:0.86)
            ctx.fillEllipse(in:CGRect(x:-9,y:-9,width:18,height:18))
        case .hearts:
            ctx.move(to:CGPoint(x:48,y:8))
            ctx.addCurve(to:CGPoint(x:48,y:74),control1:CGPoint(x:-40,y:74),control2:CGPoint(x:39,y:105))
            ctx.addCurve(to:CGPoint(x:48,y:8),control1:CGPoint(x:57,y:105),control2:CGPoint(x:136,y:74))
            ctx.fillPath()
            ctx.setFillColor(gray:1,alpha:0.65)
            ctx.fillEllipse(in:CGRect(x:22,y:62,width:10,height:13))
        case .petals:
            ctx.move(to:CGPoint(x:40,y:4))
            ctx.addCurve(to:CGPoint(x:50,y:89),control1:CGPoint(x:2,y:29),control2:CGPoint(x:1,y:94))
            ctx.addCurve(to:CGPoint(x:40,y:4),control1:CGPoint(x:101,y:97),control2:CGPoint(x:78,y:32))
            ctx.fillPath()
            ctx.setFillColor(gray:1,alpha:0.35)
            ctx.fillEllipse(in:CGRect(x:26,y:45,width:18,height:31))
        case .fireworks:
            ctx.setLineWidth(14); ctx.setLineCap(.round)
            ctx.move(to:CGPoint(x:48,y:12)); ctx.addLine(to:CGPoint(x:48,y:67)); ctx.strokePath()
            ctx.fillEllipse(in:CGRect(x:20,y:35,width:56,height:56))
            ctx.setFillColor(gray:1,alpha:1)
            ctx.fillEllipse(in:CGRect(x:34,y:52,width:28,height:31))
        default:
            ctx.fillEllipse(in:disc)
            ctx.setFillColor(gray:1,alpha:0.9)
            ctx.fillEllipse(in:CGRect(x:35,y:14,width:26,height:52))
        }
        m.diffuse.contents = ctx.makeImage()
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        m.blendMode = .alpha
        g.materials = [m]
        planes[key] = g
        return g
    }

    func update(time: Double, camera: SCNNode, aspect: CGFloat) {
        guard let kind else { return }
        self.aspect = aspect
        giftTargets.removeAll(keepingCapacity:true)
        if !bursts.isEmpty { animateStars(time) }
        let elapsed = time-start
        if elapsed >= duration { clear(); return }
        let fade = Float(max(0,min(1,min(elapsed*4,(duration-elapsed)*1.5))))
        let unit = 2*tan(Float(camera.camera?.fieldOfView ?? 30) * .pi/360)
        let ratio = Float(aspect)
        let dim = min(ratio,1)
        let t = Float(elapsed)
        func fract(_ x: Float) -> Float { x-floor(x) }
        for (i,n) in particles.enumerated() {
            let a = fract(Float(i)*0.618034+0.19)
            let b = fract(Float(i)*0.393421+0.35)
            let f = fract(Float(i)*0.724423+0.67)
            let gift = kind == .christmas && i < 12
            if kind == .christmas && t >= 10 && i > 1 { n.isHidden = true; continue }
            if let openedAt = opened[i],time-openedAt < 2.4 { n.isHidden = true; continue }
            let depth: Float = gift ? 2.35 : (i%5 == 0 && kind != .fireworks ? 1.4 : 14)
            let h = unit*depth
            var x: Float = (a-0.5)*ratio
            var y: Float = 0
            var w: Float = 0.01
            var height: Float = 0.01
            var angle: Float = 0
            var alpha: Float = 1
            switch kind {
            case .fireworks:
                let batch = i/49, ray = i%49
                let age = (t-Float(batch)*0.68).truncatingRemainder(dividingBy: 2.8)
                let second = t-Float(batch)*0.68 > 2.8
                let cx = (second ? -1 : Float(1)) * [-0.31,0.31,0.06][batch] * ratio
                let cy: Float = [0.21,0.17,0.32][batch] - (second ? 0.06 : 0)
                if age < 0 || t-Float(batch)*0.68 > 5.58 { alpha = 0 }
                else if age < 0.44 {
                    x = cx; y = -0.44+(cy+0.44)*age/0.44
                    w = 0.021; height = 0.08; alpha = ray == 0 ? 1 : 0
                } else if ray == 0 { alpha = 0 }
                else {
                    let u = age-0.44
                    let theta = Float(ray)*2.39996
                    let radius = (0.1+0.17*f)*(1-exp(-u*3.2))*dim
                    x = cx+radius*cos(theta)
                    y = cy+radius*sin(theta)-0.105*u*u*dim
                    w = 0.012+0.011*b; height = 0.015+0.053*exp(-u*2)
                    angle = atan2(sin(theta)-u*0.88,cos(theta)) - .pi/2
                    alpha = min(1,max(0,(1.87-u)*1.6))*(0.84+0.16*cos(u*18+b*13))
                }
            case .rain:
                y = 0.55-fract(t*(0.93+0.62*b)+f)*1.1
                x = (fract(a+t*0.106)-0.5)*ratio
                angle = 0.10; w = 0.0029+f*0.0016; height = 0.038+0.04*b; alpha = 0.78
            case .christmas where i < 12:
                let age = t-Float(i)*0.245
                let u = age.truncatingRemainder(dividingBy:3.09)
                let side: Float = i%2 == 0 ? -1 : 1
                let fall = min(1,max(0,u/1.44))
                let bounce = max(0,u-1.44)
                x = side*(0.24+0.186*b+0.025*sin(t*3+f*10))*ratio
                y = 0.61-(0.95+0.045*a)*fall*fall
                    + 0.14*abs(sin(8*bounce))*exp(-bounce*3.25)
                angle = (0.42*sin(3.2*u+f*8))*(1-fall)
                n.simdEulerAngles.x = 0.29
                n.simdEulerAngles.y = side*(0.39+1.56*(1-fall))
                w = 0.055+b*0.036
                height = w
                alpha = age < 0 ? 0 : max(0,min(1,(2.52-u)*2.6))
            case .christmas where i < 48:
                y = 0.59-fract(f+t*0.34)*1.18
                x += sin(f*19+t*2.3)*0.057
                angle = t*1.3+f*4
                w = 0.012+0.034*b
                height = w
                alpha = 0.74+0.26*sin(t*6+a*16)
            case .hearts:
                y = fract(t*(0.21+0.15*b)+f)*1.2-0.6
                x += sin(t*2.6+f*22)*0.045
                w = (0.04+0.059*b)*(1+0.12*sin(t*10+f*6))
                height = w
                angle = 0.28*sin(t*2+f*9)
            case .bubbles:
                y = fract(t*(0.14+0.12*b)+f)*1.18-0.59
                x += sin(t*1.45+f*35)*0.072
                w = 0.043+0.077*b; height = w
            default:
                let speed: Float = kind == .petals ? 0.19 : 0.12
                y = 0.56-fract(f+t*speed*(0.75+b))*1.12
                x += sin(f*25+t*(1+b))*0.074
                angle = t*(b+0.8)+f*8
                height = 0.016+0.048*b
                w = kind == .petals ? height*(0.3+0.7*abs(sin(angle))) : height
                alpha = 0.93
            }
            if kind == .christmas {
                // The shower ends with two accessible presents on either side of the stage.
                let settle = min(1,max(0,(t-9)*1.0))
                if i < 2 {
                    let side:Float = i == 0 ? -1 : 1
                    // Portrait leaves open snow below the cast. On wide screens this
                    // row contains the visitors' faces, so dock below and further in.
                    let wide = min(1,max(0,(ratio-0.75)/0.55))
                    x += (side*(0.32-0.085*wide)*ratio-x)*settle
                    y += ((-0.19-0.17*wide+0.009*sin(t*3+Float(i)))-y)*settle
                    alpha += (1-alpha)*settle
                    angle *= 1-settle
                    n.simdEulerAngles.y += (side*0.37-n.simdEulerAngles.y)*settle
                    w += (0.104-0.030*wide-w)*settle
                    height = w
                } else { alpha *= 1-settle }
                if let at = opened[i] { alpha *= min(1,Float(time-at-2.4)*4) }
                if gift && alpha*fade > 0.38 && abs(y) < 0.49 && abs(x) < 0.49*ratio {
                    giftTargets[i] = (CGPoint(x:CGFloat(x/ratio+0.5),y:CGFloat(y+0.5)),CGFloat(w*dim*0.78))
                }
            }
            n.isHidden = alpha <= 0
            if n.isHidden { continue }
            n.simdPosition = [x*h,y*h,-depth]
            n.simdScale = [w*h*dim,height*h*dim,gift ? w*h*dim : 1]
            n.simdEulerAngles.z = angle
            n.opacity = CGFloat(alpha*fade*(depth < 2 ? 0.66 : 1))
        }
    }
}
