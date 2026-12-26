import SwiftUI
import ImageIO

struct InstantPrint: Identifiable {
    let id: URL
    let image: CGImage
}

public struct AlbumButton: View {
    @ObservedObject var model: AppViewModel
    public init(model: AppViewModel) { self.model = model }

    public var body: some View {
        Button { model.openAlbum() } label: {
            Image(systemName:"photo.stack.fill")
                .font(.system(size:18,weight:.bold)).foregroundStyle(Color.dinoInk)
                .frame(width:44,height:44).background(.white.opacity(0.94),in:Circle())
                .shadow(color:.black.opacity(0.12),radius:5,y:3)
        }.buttonStyle(SpringPress()).accessibilityLabel("舞台相册")
        #if os(macOS)
        .help("舞台相册")
        #endif
    }
}

public struct PhotoTray: View {
    @ObservedObject var model: AppViewModel
    public init(model: AppViewModel) { self.model = model }

    public var body: some View {
        GeometryReader { proxy in
            ForEach(Array(model.prints.reversed().enumerated()),id:\.element.id) { depth, print in
                FlyingPrint(photo:print, size:proxy.size, depth:depth) {
                    model.openAlbum(at:print.id)
                }
                .zIndex(-Double(depth))
                .transition(.opacity.combined(with:.scale(scale:0.88,anchor:.bottomLeading)))
            }
        }
        .allowsHitTesting(!model.prints.isEmpty)
        .animation(.easeOut(duration:0.23),value:model.prints.map(\.id))
    }
}

private struct FlyingPrint: View {
    let photo: InstantPrint
    let size: CGSize
    let depth: Int
    let open: () -> Void
    @State private var landed = false
    @State private var flash = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let ratio = CGFloat(photo.image.width)/CGFloat(photo.image.height)
        let width = min(208,size.width*0.31,size.height*0.28*ratio)
        let height = width/ratio
        let offset = CGFloat(min(3,depth))
        let x = width/2+29+offset*29
        #if os(iOS)
        let margin: CGFloat = size.height < 470 ? 45 : 77
        #else
        let margin: CGFloat = 39
        #endif
        let y = size.height-height/2-margin-offset*14
        ZStack {
            Color.white.opacity(flash ? 0.57 : 0).ignoresSafeArea().allowsHitTesting(false)
            Button(action:open) {
                VStack(spacing:0) {
                    Image(decorative:photo.image,scale:1)
                        .resizable().frame(width:width,height:height)
                    HStack(spacing:4) {
                        Image(systemName:"pawprint.fill").foregroundStyle(Color.jungle)
                        Text("HiDinosaur").font(.system(size:11,weight:.heavy,design:.rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength:0)
                        Image(systemName:"arrow.up.left.and.arrow.down.right")
                    }
                    .font(.system(size:10,weight:.bold)).foregroundStyle(Color.dinoInk)
                    .frame(width:width,height:22)
                }
                .padding([.horizontal,.top],6).padding(.bottom,2)
                .background(Color.white,in:RoundedRectangle(cornerRadius:5))
                .shadow(color:.black.opacity(0.32),radius:5,y:4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(depth == 0 ? "查看刚拍的照片" : "查看之前的照片")
            .rotationEffect(.degrees(landed ? (depth%2 == 0 ? -6 : 6) : 0))
            .scaleEffect(landed || reduced ? 1 : min(3,size.width*0.67/width,size.height*0.67/height))
            .position(x:landed || reduced ? x : size.width/2, y:landed || reduced ? y : size.height/2)
        }
        .task {
            flash = !reduced
            try? await Task.sleep(nanoseconds:50_000_000)
            withAnimation(.easeOut(duration:0.18)) { flash = false }
            withAnimation(.spring(response:0.42,dampingFraction:0.84)) { landed = true }
        }
    }
}

public struct PhotoAlbum: View {
    @ObservedObject var model: AppViewModel
    public init(model: AppViewModel) { self.model = model }
    public var body: some View {
        if model.albumOpen {
            ZStack {
                Color(red:0.036,green:0.092,blue:0.108).opacity(0.96).ignoresSafeArea()
                VStack(spacing:12) {
                    HStack {
                        Label("舞台相册",systemImage:"photo.stack.fill")
                            .font(.system(size:20,weight:.heavy,design:.rounded))
                        Spacer()
                        Button { model.closeAlbum() } label: {
                            Image(systemName:"xmark").frame(width:44,height:44)
                                .background(.white.opacity(0.16),in:Circle())
                        }.accessibilityLabel("关闭相册")
                    }
                    if model.album.indices.contains(model.photoIndex) {
                        let url = model.album[model.photoIndex]
                        AlbumPage(url:url).id(url)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance:28).onEnded { drag in
                                let delta = drag.translation
                                if abs(delta.width) > abs(delta.height) {
                                    model.changePhoto(by:delta.width < 0 ? 1 : -1)
                                }
                            })
                            .transition(.opacity)
                            .animation(.easeInOut(duration:0.18),value:model.photoIndex)
                        HStack(spacing:22) {
                            pageButton(-1)
                            Text("\(model.photoIndex+1) / \(model.album.count)")
                                .monospacedDigit().frame(minWidth:75)
                            pageButton(1)
                        }
                    } else {
                        VStack(spacing:16) {
                            Image(systemName:"camera.fill").font(.system(size:45)).foregroundStyle(Color.mango)
                            Text("还没有照片").font(.title3.bold())
                            Text("回到舞台，点拍照或在脸旁比 V").font(.body)
                        }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
                .padding(.horizontal,22).padding(.vertical,9)
                .foregroundStyle(Color.white)
                .font(.system(size:17,weight:.bold,design:.rounded))
                .buttonStyle(.plain)
            }
            .transition(.identity)
            .accessibilityAddTraits(.isModal)
        }
    }

    private func pageButton(_ delta:Int) -> some View {
        let canMove = model.album.indices.contains(model.photoIndex+delta)
        return Button { model.changePhoto(by:delta) } label: {
            Image(systemName:delta < 0 ? "chevron.left" : "chevron.right")
                .frame(width:48,height:44).background(.white.opacity(0.16),in:Capsule())
        }
        .accessibilityLabel(delta < 0 ? "上一张" : "下一张")
        .opacity(canMove ? 1 : 0.32).disabled(!canMove)
        .keyboardShortcut(delta < 0 ? .leftArrow : .rightArrow,modifiers:[])
    }
}

private struct AlbumPage: View {
    let url: URL
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(decorative:image,scale:1).resizable().scaledToFit()
                    .padding(6).background(.white,in:RoundedRectangle(cornerRadius:6))
                    .shadow(color:.black.opacity(0.45),radius:14,y:8)
            } else if failed {
                Text("这张照片已移走或无法读取")
            } else { ProgressView().tint(.white) }
        }
        .task(id:url) {
            let result = await Task.detached(priority:.userInitiated) { [url] () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
                let options = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                               kCGImageSourceThumbnailMaxPixelSize:1600,
                               kCGImageSourceShouldCacheImmediately:true] as CFDictionary
                return CGImageSourceCreateThumbnailAtIndex(source,0,options)
            }.value
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}
