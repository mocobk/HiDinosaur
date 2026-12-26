import AppKit
import ImageIO
let mobile = CommandLine.arguments.contains("--ios")
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: mobile ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
let frame = CGRect(x: 0,y: 0,width: 1024,height: 1024)
if !mobile {
    ctx.translateBy(x: 74, y: 74)
    ctx.scaleBy(x: 0.855, y: 0.855)
    ctx.addPath(CGPath(roundedRect: frame, cornerWidth: 225, cornerHeight: 225,transform: nil))
    ctx.clip()
}
let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(),
                          colorComponents: [1,0.61,0.16,1, 1,0.93,0.39,1], locations: [0,1], count: 2)!
ctx.drawLinearGradient(gradient,start: .zero,end: CGPoint(x: 0,y: 1024),options: [])
let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: "Sources/HiDinosaurCore/Resources/ModelsHD/gen-trex.png") as CFURL,nil)!
let trex = CGImageSourceCreateImageAtIndex(source,0,nil)!
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 24,color: NSColor.brown.withAlphaComponent(0.45).cgColor)
ctx.draw(trex,in: CGRect(x: 25,y: -572,width: 1600,height: 1600))
let file = mobile ? "iOS/Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" : "build/icon.png"
let output = CGImageDestinationCreateWithURL(URL(fileURLWithPath: file) as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(output,ctx.makeImage()!,nil)
precondition(CGImageDestinationFinalize(output))
