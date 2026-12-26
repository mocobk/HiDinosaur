import SwiftUI
import ImageIO
#if canImport(HiDinosaurCore)
import HiDinosaurCore
#endif

// Rendered by Blender. Keep decoded thumbnails off the main thread and cap residency
// when the user sweeps across a large number of cards.
public enum Portraits {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    public static func read(_ file: String) -> CGImage? {
        if let hit = cache.object(forKey: file as NSString) { return hit }
        guard let url = ResourceLocator.modelURL(named: file),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        cache.setObject(img, forKey: file as NSString, cost: img.height * img.bytesPerRow)
        return img
    }

    static func thumbnail(_ id: String, _ index: Int) -> CGImage? {
        read("Swivel/" + String(id.dropFirst(4)) + String(format: "-%02d.png", index))
    }

    public static func frames(for species: DinosaurSpecies) async -> [CGImage] {
        await Task.detached(priority: .utility) {
            (0..<18).compactMap { thumbnail(species.id, $0) }
        }.value
    }
}

public extension Color {
    static let dinoInk = Color(red: 0.055, green: 0.23, blue: 0.245)
    static let jungle = Color(red: 0.008, green: 0.52, blue: 0.38)
    static let mango = Color(red: 1, green: 0.77, blue: 0.16)
    static let paper = Color(red: 1, green: 0.993, blue: 0.946)
}

private struct Footprint: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 17, y: 60))
        p.addCurve(to: CGPoint(x: 9, y: 25), control1: CGPoint(x: 9,y: 49), control2: CGPoint(x: -6,y: 31))
        p.addCurve(to: CGPoint(x: 36, y: 42), control1: CGPoint(x: 19,y: 21), control2: CGPoint(x: 34,y: 46))
        p.addCurve(to: CGPoint(x: 49, y: 2), control1: CGPoint(x: 40,y: 38), control2: CGPoint(x: 35,y: 3))
        p.addCurve(to: CGPoint(x: 64, y: 42), control1: CGPoint(x: 65,y: -2), control2: CGPoint(x: 60,y: 42))
        p.addCurve(to: CGPoint(x: 93, y: 25), control1: CGPoint(x: 68,y: 42), control2: CGPoint(x: 85,y: 18))
        p.addCurve(to: CGPoint(x: 79, y: 69), control1: CGPoint(x: 103,y: 34), control2: CGPoint(x: 84,y: 53))
        p.addCurve(to: CGPoint(x: 26, y: 81), control1: CGPoint(x: 72,y: 106), control2: CGPoint(x: 34,y: 104))
        p.closeSubpath()
        return p.applying(CGAffineTransform(scaleX: rect.width / 100, y: rect.height / 100))
    }
}

public struct SpringPress: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.68), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

public enum IslandLayout {
    public static func columns(width: CGFloat) -> Int { max(3, Int(width / 149)) }
    public static func tileWidth(width: CGFloat, height: CGFloat) -> CGFloat {
        height < 520 ? 77 : max(93, min(152, min(width/8.5, height*0.18)))
    }
}

private struct DinoTile: View {
    let species: DinosaurSpecies
    let number: Int
    let selected: Bool
    let size: CGFloat
    let action: () -> Void
    @State private var still: CGImage?
    @State private var frames: [CGImage] = []
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var animate: Bool { (hover || selected) && !reduced }
    private var tint: Color {
        let tints: [Color] = [.green,.cyan,.orange,.teal,.purple,.red,.yellow,.pink,.blue,.indigo]
        return tints[number % tints.count]
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Group {
                    if animate && !frames.isEmpty {
                        TimelineView(.animation(minimumInterval: 1/20)) { ctx in
                            let t = ctx.date.timeIntervalSinceReferenceDate * 1.45
                            let index = Int((cos(t) + 1) * 0.5 * Double(frames.count-1))
                            Image(decorative: frames[index], scale: 1).resizable().scaledToFit()
                        }
                    } else if let still {
                        Image(decorative: still, scale: 1).resizable().scaledToFit()
                    } else {
                        Color.clear
                    }
                }
                .frame(width: size*0.86, height: size*0.75)
                .shadow(color: .dinoInk.opacity(0.15), radius: 3, y: 4)
                Text(species.nameZh)
                    .font(.system(size: min(17,size*0.123), weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .foregroundStyle(selected ? Color.jungle : Color.dinoInk)
            }
            .frame(width: size, height: size*1.06)
            .background(tint.opacity(selected ? 0.23 : 0.135), in: RoundedRectangle(cornerRadius: size*0.18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size*0.18, style: .continuous)
                    .strokeBorder(selected ? Color.jungle : Color.white.opacity(0.9), lineWidth: selected ? 3.5 : 2)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark").font(.system(size: size*0.103,weight: .black))
                        .foregroundStyle(.white).frame(width: size*0.205,height: size*0.205)
                        .background(Color.jungle, in: Circle())
                        .overlay(Circle().stroke(Color.paper, lineWidth: 2))
                        .offset(x: 3,y: -3)
                }
            }
            .offset(y: hover ? -4 : 0)
            .animation(.spring(response: 0.25), value: hover)
        }
        .accessibilityLabel("预览" + species.nameZh)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hover = $0 }
        .task(id: species.id) {
            let id = species.id
            let image = await Task.detached(priority: .userInitiated) { Portraits.thumbnail(id, 15) }.value
            if !Task.isCancelled { still = image }
        }
        .task(id: animate) {
            if animate {
                let loop = await Portraits.frames(for: species)
                if !Task.isCancelled { frames = loop }
            } else { frames = [] }
        }
    }
}

private struct Daylight: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval: 1/24, paused: reduced)) { ctx in
            Canvas { canvas, size in
                let t = ctx.date.timeIntervalSinceReferenceDate
                for i in 1...24 {
                    let n = Double(i)
                    let u = (0.72*n + t*0.016).truncatingRemainder(dividingBy: 1)
                    let v = 0.12 + 0.67 * (n*0.323).truncatingRemainder(dividingBy: 1) + 0.055*sin(t*0.81+n)
                    let r = 1.6 + 1.4 * (1 + cos(t*1.25+n))
                    let box = CGRect(x: size.width*u, y: size.height*v, width: r, height: r)
                    canvas.fill(Path(ellipseIn: box), with: .color(.white.opacity(r/6)))
                }
            }
        }.allowsHitTesting(false)
    }
}

public struct Island: View {
    @ObservedObject var model: AppViewModel
    @State private var index: Int
    @State private var grid = false
    @State private var help = false
    @State private var hero: CGImage?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private static let island = Portraits.read("island.png")
    private var current: DinosaurSpecies { model.catalog[index] }
    private var motion: Animation? { reduced ? nil : .spring(response: 0.38, dampingFraction: 0.8) }

    public init(model: AppViewModel) {
        self.model = model
        _index = State(initialValue: model.catalog.firstIndex { $0.id == model.species?.id } ?? 0)
    }

    public var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let vertical = w < h * 0.93
            let mini = h < 520
            let card = IslandLayout.tileWidth(width: w, height: h)
            let tray = 1.06 * card + (mini ? 22 : 77)
            let height = h - tray
            ZStack(alignment: .top) {
                Color.paper.ignoresSafeArea()
                if let bg = Self.island {
                    Image(decorative: bg, scale: 1).resizable()
                        .frame(width: vertical ? height*1.6 : w, height: height*1.15)
                        .frame(width: w).clipped()
                        .ignoresSafeArea()
                }
                Daylight().frame(height: height)
                if vertical {
                    portrait(width: w, height: height)
                } else {
                    landscape(width: w, height: height, mini: mini)
                }
                navigation(width: w, height: height, mini: mini, vertical: vertical)
                header(small: w < 630 || mini)
                    .padding(.horizontal, w < 630 ? 16 : 30).padding(.top, mini ? 4 : 16)
                VStack(spacing: 0) {
                    Spacer()
                    gallery(card: card, mini: mini, width: w, height: tray)
                }
                if grid { catalogue(width: w, height: h) }
                if let error = model.errorMessage {
                    Text(error).padding().foregroundStyle(.red).background(.white, in: Capsule())
                }
            }
            .frame(width: w, height: h)
        }
        .foregroundStyle(Color.dinoInk)
        .buttonStyle(SpringPress())
        .task(id: current.id) {
            let file = current.id + ".png"
            let image = await Task.detached(priority: .userInitiated) { Portraits.read(file) }.value
            guard !Task.isCancelled else { return }
            withAnimation(motion) { hero = image }
        }
        .task(id: index) {
            do { try await Task.sleep(nanoseconds: 160_000_000) } catch { return }
            await model.controller.preparePreview(current)
        }
        .alert("和恐龙一起玩", isPresented: $help) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("点选下方角色，再点「开始互动」打开摄像头。试试转头、眨眼、张嘴和挥手，最多可三人同台。\n\n拖动可旋转，捏合可缩放。拍照只保存恐龙舞台，摄像头画面仅在本机处理。\n\n「演示模式」无需摄像头。")
        }
    }

    private func header(small: Bool) -> some View {
        HStack(spacing: small ? 8 : 13) {
            HStack(spacing: 5) {
                Footprint().fill(Color.mango).frame(width: small ? 26 : 38, height: small ? 26 : 38)
                    .rotationEffect(.degrees(-18))
                Text("HiDinosaur")
                    .font(.system(size: small ? 24 : 35,weight: .black,design: .rounded))
                    .tracking(-1.5).foregroundStyle(.white)
            }
            .shadow(color: .dinoInk.opacity(0.45), radius: 1, y: 3)
            .shadow(color: .dinoInk.opacity(0.28), radius: 6)
            Spacer()
            if !small {
                Button { pick(Int.random(in: 1..<model.catalog.count) + index) } label: {
                    Label("随机选一只", systemImage: "dice.fill")
                        .font(.system(size: 15, weight: .bold)).padding(.horizontal,19)
                        .frame(height: 45).background(.white.opacity(0.91), in: Capsule())
                }
            } else {
                round("dice.fill", "随机选一只", size: 38) { pick(Int.random(in: 1..<model.catalog.count)+index) }
            }
            round(model.menuMusicEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill", "开关背景音乐", size: small ? 38 : 45) { model.menuMusicEnabled.toggle() }
            round("questionmark", "玩法说明", size: small ? 38 : 45) { help = true }
        }.shadow(color: .dinoInk.opacity(0.11),radius: 5,y: 3)
    }

    private func round(_ symbol: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size*0.43,weight: .heavy))
                .frame(width: size,height: size)
                .background(.white.opacity(0.92), in: Circle())
        }.accessibilityLabel(label).help(label)
    }

    private func pick(_ n: Int) {
        withAnimation(motion) {
            index = (n + model.catalog.count) % model.catalog.count
            grid = false
        }
    }

    private func navigation(width: CGFloat, height: CGFloat, mini: Bool, vertical: Bool) -> some View {
        let d: CGFloat = mini || vertical ? 39 : 54
        return HStack {
            round("chevron.left", "上一只", size: d) { pick(index-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Spacer()
            round("chevron.right", "下一只", size: d) { pick(index+1) }.keyboardShortcut(.rightArrow, modifiers: [])
        }
        .shadow(color: .dinoInk.opacity(0.16),radius: 7,y: 4)
        .padding(.horizontal, vertical ? 13 : width*0.027)
        .position(x: width/2, y: height*(vertical ? 0.55 : 0.51))
    }

    private func figure(_ size: CGFloat) -> some View {
        ZStack {
            if let hero {
                Ellipse()
                    .fill(Color(red: 0.35,green: 0.215,blue: 0.07).opacity(0.34))
                    .frame(width: size*0.65,height: size*0.085).blur(radius: size*0.022)
                    .offset(y: size*0.435)
                Image(decorative: hero,scale: 1)
                    .resizable().scaledToFit()
                    .shadow(color: .dinoInk.opacity(0.13),radius: 6,y: 7)
                    .id(ObjectIdentifier(hero))
                    .transition(.asymmetric(insertion: .scale(scale: 0.84, anchor: .bottom).combined(with: .opacity),
                                            removal: .scale(scale: 0.95,anchor: .bottom).combined(with: .opacity)))
            }
        }
        .frame(width: size,height: size)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 25).onEnded { gesture in
            if abs(gesture.translation.width) > 40 { pick(index + (gesture.translation.width < 0 ? 1 : -1)) }
        })
    }

    private func landscape(width w: CGFloat, height h: CGFloat, mini: Bool) -> some View {
        let scale = min(w/1170,h/579)
        let size = min(h*(mini ? 0.74 : 0.835), w*0.445)
        let k = max(0.63, min(1.36,scale))
        return ZStack(alignment: .topLeading) {
            figure(size).position(x: w*0.668, y: h*(mini ? 0.59 : 0.548))
            VStack(alignment: .leading,spacing: 0) {
                if !mini {
                    number.font(.system(size: 15*k,weight: .heavy,design: .rounded)).padding(.bottom,10*k)
                }
                Text(current.nameZh)
                    .font(.system(size: 73*k,weight: .black)).tracking(2)
                    .lineLimit(1).minimumScaleFactor(0.54)
                Text(current.nameEn)
                    .font(.system(size: 27*k,weight: .heavy,design: .rounded))
                    .foregroundStyle(Color.jungle)
                    .lineLimit(1).minimumScaleFactor(0.65)
                if !mini {
                    Text(current.tagline).font(.system(size: 19*k,weight: .semibold))
                        .padding(.top,14*k)
                }
                buttons(scale: k, sideBySide: mini)
                    .padding(.top,mini ? 14 : 32*k)
            }
            .shadow(color: Color.paper.opacity(0.8),radius: 8)
            .frame(width: w*0.332,alignment: .leading)
            .position(x: w*0.312,y:h*(mini ? 0.60 : 0.532))
        }.frame(width: w, height: h)
    }

    private var number: some View {
        Text(String(format: "NO. %02d  /  %02d",index+1,model.catalog.count))
            .tracking(1).foregroundStyle(.white)
            .padding(.horizontal,14).padding(.vertical,6)
            .background(Color.jungle, in: Capsule())
    }

    private func portrait(width w: CGFloat, height h: CGFloat) -> some View {
        let size = min(w*0.725,h*0.53)
        let scale = min(1,w/470)
        return ZStack {
            VStack(spacing: 0) {
                Text(current.nameZh).font(.system(size: min(49,h*0.078),weight: .black))
                    .minimumScaleFactor(0.65).lineLimit(1)
                Text(current.nameEn).font(.system(size: min(23,h*0.038),weight: .heavy,design: .rounded))
                    .foregroundStyle(Color.jungle)
            }.position(x: w*0.5, y: h*0.15+23)
            figure(size).position(x: w*0.5,y: h*0.565)
            buttons(scale: scale,sideBySide: true).position(x: w*0.5,y:h*0.90)
        }.frame(width: w,height: h)
    }

    private func buttons(scale k: CGFloat, sideBySide: Bool) -> some View {
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 17*k))
        let width = (sideBySide ? 179 : 225)*k
        return layout {
            Button {
                model.setSimulatedInput(false)
                model.select(current)
            } label: {
                Label("开始互动", systemImage: "video.fill")
                    .font(.system(size: (sideBySide ? 19 : 23)*k, weight: .heavy))
                    .frame(width: width,height: 59*k)
                    .background(LinearGradient(colors: [Color(red: 1,green: 0.87,blue: 0.26),.mango], startPoint: .top, endPoint: .bottom), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.88),lineWidth: 3))
                    .background(Capsule().fill(.orange).offset(y: 4*k))
                    .shadow(color: .brown.opacity(0.28),radius: 6,y: 6)
            }.accessibilityLabel("选择" + current.nameZh)
            Button {
                model.setSimulatedInput(true)
                model.select(current)
            } label: {
                Label("演示模式", systemImage: "play.fill")
                    .font(.system(size: 17*k,weight: .bold))
                    .frame(width: (sideBySide ? 153 : 185)*k,height: (sideBySide ? 56 : 44)*k)
                    .background(.white.opacity(0.94),in: Capsule())
                    .shadow(color: .dinoInk.opacity(0.15),radius: 5,y: 3)
            }.accessibilityLabel("演示模式").help("使用模拟输入，无需摄像头")
        }
    }

    private func tile(_ i: Int, width: CGFloat) -> some View {
        DinoTile(species: model.catalog[i],number: i, selected: i == index,size: width) { pick(i) }.id(i)
    }

    private func gallery(card: CGFloat, mini: Bool, width: CGFloat, height: CGFloat) -> some View {
        let margin = width < 650 ? CGFloat(18) : width*0.037
        return VStack(spacing: 0) {
            if !mini {
                HStack(spacing: 8) {
                    Footprint().fill(Color.jungle).frame(width: 24,height: 24).rotationEffect(.degrees(-18))
                    Text("选择恐龙").font(.system(size: 20,weight: .heavy))
                    Spacer()
                    Button { withAnimation(motion) { grid = true } } label: {
                        Label("全部 \(model.catalog.count) 只",systemImage: "square.grid.2x2.fill")
                            .font(.system(size: 15,weight: .bold)).foregroundStyle(Color.jungle)
                    }.accessibilityLabel("全部恐龙")
                }.padding(.horizontal,margin).padding(.top,17)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal,showsIndicators: false) {
                    LazyHStack(spacing: max(12,card*0.113)) {
                        ForEach(model.catalog.indices,id: \.self) { i in tile(i,width: card) }
                    }.padding(.horizontal,margin)
                }
                .onChange(of: index) { value in withAnimation(motion) { proxy.scrollTo(value,anchor: .center) } }
                .onAppear { proxy.scrollTo(index,anchor: .center) }
            }
        }
        .frame(width: width,height: height)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: mini ? 20 : 35,style: .continuous))
        .background(Color.paper.padding(.top,40).ignoresSafeArea())
        .shadow(color: .dinoInk.opacity(0.09),radius: 12,y: -4)
    }

    private func catalogue(width: CGFloat, height: CGFloat) -> some View {
        let count = IslandLayout.columns(width: width)
        let gap = CGFloat(14)
        let size = (width-gap*CGFloat(count+1))/CGFloat(count)
        return VStack {
            HStack {
                Text("全部恐龙").font(.title.bold())
                Spacer()
                round("xmark","关闭图鉴",size: 39) { withAnimation(motion) { grid = false } }
                    .keyboardShortcut(.cancelAction)
            }.padding(.horizontal,22).padding(.top,16)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(size),spacing: gap),count: count),spacing: gap) {
                    ForEach(model.catalog.indices,id: \.self) { i in tile(i,width: size) }
                }.padding(.vertical,14)
            }
        }
        .frame(width: width,height: height)
        .background(Color.paper.ignoresSafeArea())
        .transition(.move(edge: .bottom))
    }
}
