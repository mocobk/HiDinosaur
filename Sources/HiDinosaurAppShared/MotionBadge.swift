import SwiftUI
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

/// The same mirrored, two-colour vocabulary is used in both the prompt and the
/// recognition badge. Position and silhouette carry the meaning without colour.
public struct MotionIcon: View {
    public let cue: MotionCue
    public let height: CGFloat
    public init(_ cue: MotionCue,height: CGFloat = 32) { self.cue = cue; self.height = height }

    private enum Hand { case palm, fist, victory }
    public var body: some View {
        Canvas { ctx,size in
            ctx.scaleBy(x:size.width/80,y:size.height/50)
            let mint = Color(red:0.20,green:0.95,blue:0.83)
            let gold = Color(red:1,green:0.76,blue:0.25)
            let ink = Color(red:0.05,green:0.14,blue:0.18)
            func symbol(_ name:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:Color = .white) {
                let symbol = Text(Image(systemName:name)).font(.system(size:size,weight:.bold,design:.rounded))
                    .foregroundColor(color)
                ctx.draw(symbol,at:CGPoint(x:x,y:y))
            }
            func hand(_ left:Bool,_ pose:Hand,_ x:CGFloat,_ y:CGFloat = 25,
                      _ rotation:Double = 0,_ scale:CGFloat = 1) {
                let color = left ? mint : gold
                var g = ctx
                g.translateBy(x:x,y:y)
                g.rotate(by:.degrees(rotation))
                g.scaleBy(x:left ? scale : -scale,y:scale)
                func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ c:Color,_ rot:Double=0) {
                    var a = g
                    a.translateBy(x:x,y:y)
                    a.rotate(by:.degrees(rot))
                    let rect = CGRect(x:-w/2,y:-h/2,width:w,height:h)
                    let path = Path(roundedRect:rect,cornerRadius:min(w,h)*0.43)
                    a.fill(path,with:.color(c))
                }
                let shift: CGFloat = pose == .fist ? -3 : 0
                box(-1,15+shift,13,11,color)
                box(-1,5+shift,24,21,color)
                box(10,4+shift,7,17,color,34)
                if pose == .palm {
                    for i in 0...3 {
                        let length: CGFloat = [14,19,22,18][i]
                        box(CGFloat(i)*6.5-11,-length/2,5.3,length,color,Double(i)*6-9)
                    }
                } else {
                    let top = pose == .victory ? 0 : -6
                    for i in 0..<(pose == .fist ? 4 : 2) {
                        let y = CGFloat(top)+(i == 0 ? 1 : 0)
                        box(CGFloat(i)*6.4-10.4,y,7.6,13,ink)
                        box(CGFloat(i)*6.4-10.4,y-0.7,6,11,color)
                    }
                    if pose == .victory {
                        box(-1,-10,6.2,25,color,-16)
                        box(9,-10,6.2,25,color,18)
                    }
                    box(5,5+shift,17,8,ink,-17)
                    box(6,5+shift,16,6,color,-17)
                }
                box(-1,18+shift,14,3,.white)
            }
            func pair(_ a:Hand,_ b:Hand) { hand(true,a,21); hand(false,b,59) }
            func face(_ mood:MotionCue) {
                let c = CGPoint(x:32,y:25)
                ctx.fill(Path(ellipseIn:CGRect(x:12,y:5,width:40,height:40)),with:.color(gold))
                for x:CGFloat in [25,39] {
                    let rect = CGRect(x:x-2,y:18,width:4,height:mood == .blink ? 2 : 6)
                    ctx.fill(Path(roundedRect:rect,cornerRadius:2),with:.color(ink))
                }
                if mood == .mouth {
                    ctx.fill(Path(ellipseIn:CGRect(x:25,y:26,width:14,height:15)),with:.color(ink))
                } else {
                    var p = Path()
                    p.move(to:CGPoint(x:c.x-10,y:29))
                    p.addQuadCurve(to:CGPoint(x:c.x+10,y:29),control:CGPoint(x:c.x,y:44))
                    ctx.stroke(p,with:.color(ink),style:StrokeStyle(lineWidth:3.5,lineCap:.round))
                }
                switch mood {
                case .nod,.doubleNod:
                    symbol("arrow.down",64,18,19)
                    if mood == .doubleNod { symbol("2.circle.fill",64,37,14,mint) }
                case .headLeft: symbol("arrow.left",62,25,19)
                case .headRight: symbol("arrow.right",62,25,19)
                case .mouth: symbol("waveform",64,25,17)
                case .blink: symbol("eye.slash.fill",62,25,17)
                default: symbol("sparkles",64,16,17,mint)
                }
            }
            switch cue {
            case .leftFist,.rightFist,.leftPalm,.rightPalm,.waveLeft,.waveRight:
                let left = cue == .leftFist || cue == .leftPalm || cue == .waveLeft
                let wave = cue == .waveLeft || cue == .waveRight
                let fist = cue == .leftFist || cue == .rightFist
                hand(left,fist ? .fist : .palm,left ? 23 : 57,25,wave ? (left ? -18 : 18) : 0,1.12)
                symbol(wave ? "arrow.left.and.right" : "arrow.up",left ? 59 : 21,24,21)
            case .clap:
                hand(true,.palm,24,29,26,0.85); hand(false,.palm,56,29,-26,0.85)
                symbol("sparkle",40,7,13)
            case .cross:
                hand(true,.palm,55,22,32,0.9); hand(false,.palm,25,22,-32,0.9)
                symbol("xmark",40,37,22)
            case .spin: pair(.palm,.fist)
            case .dance: pair(.fist,.palm)
            case .photo: hand(false,.victory,25); symbol("camera.fill",58,26,18)
            case .christmas: pair(.victory,.palm)
            case .hearts: pair(.victory,.victory)
            case .catchGift: hand(true,.palm,22,27,-15,0.86); symbol("gift.fill",56,24,23,gold)
            case .bothUp,.turnLeft,.turnRight,.spread,.squeeze,.jump:
                let shape:Hand = cue == .squeeze || cue == .jump ? .fist : .palm
                hand(true,shape,15,25,0,0.84); hand(false,shape,65,25,0,0.84)
                let icon:String
                switch cue {
                case .turnLeft: icon = "arrow.uturn.left"
                case .turnRight: icon = "arrow.uturn.right"
                case .spread: icon = "arrow.left.and.right"
                case .squeeze: icon = "arrow.right.and.line.vertical.and.arrow.left"
                default: icon = "arrow.up"
                }
                symbol(icon,40,20,16)
            default: face(cue)
            }
        }.frame(width:height*1.6,height:height)
        .accessibilityHidden(true)
    }
}

public struct MotionBadge: View {
    @ObservedObject var model:AppViewModel
    let width:CGFloat
    public init(model:AppViewModel,width:CGFloat) { self.model = model; self.width = width }

    public var body: some View {
        if let cue = model.liveCue {
            let small = width < 156
            VStack(spacing:3) {
                MotionIcon(cue,height:small ? 32 : 48)
                Text(cue.rawValue).font(.system(size:small ? 12 : 16,weight:.heavy,design:.rounded))
                    .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.78)
            }
            .padding(.vertical,small ? 6 : 9).frame(width:width)
            .background(Color.dinoInk.opacity(0.94),in:RoundedRectangle(cornerRadius:16))
            .overlay(alignment:.bottomLeading) {
                Capsule().fill(Color.mango).frame(width:(width-32)*model.cueProgress,height:3)
                    .padding(.leading,16).padding(.bottom,2)
            }
            .overlay(RoundedRectangle(cornerRadius:16).stroke(.white.opacity(0.34),lineWidth:1))
            .shadow(color:.black.opacity(0.16),radius:6,y:2)
            .accessibilityElement(children:.ignore).accessibilityLabel("识别动作"+cue.rawValue)
            .allowsHitTesting(false)
        }
    }
}

/// Mirrors an injected camera's landmarks for UI verification without opening a device.
public struct ScriptedPreview: View {
    @ObservedObject var model:AppViewModel
    public init(model:AppViewModel) { self.model = model }
    public var body: some View {
        ZStack {
            Color.dinoInk
            Canvas { ctx,size in
                for point in model.previewOverlay.facePoints.flatMap({$0}) {
                    let rect = CGRect(x:point.x*size.width-1.5,y:(1-point.y)*size.height-1.5,width:3,height:3)
                    ctx.fill(Path(ellipseIn:rect),with:.color(Color.mint))
                }
            }
            VStack { Spacer(); Text("模拟输入").font(.caption2.bold()).foregroundStyle(.white).padding(5) }
        }.clipShape(RoundedRectangle(cornerRadius:14))
    }
}
