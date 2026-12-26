import AppKit
import ImageIO

// Lay out the same portrait files and catalog order the app uses.
let source = try String(contentsOfFile: "Sources/HiDinosaurCore/Dinosaurs/DinosaurCatalog.swift", encoding: .utf8)
let regex = try NSRegularExpression(pattern: #"id: "(gen-[a-z]+)", modelFile: "[^"]+",\s*nameZh: "([^"]+)", nameEn: "([^"]+)""#)
let entries = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
precondition(entries.count == 30)
let w = 1730, h = 2132
let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
canvas.interpolationQuality = .high
func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: 1)
}
let deep = color(0x073c3b), accent = color(0x036956)
func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
    CGRect(x: x, y: CGFloat(h)-y-height, width: width, height: height)
}
func label(_ text: String, _ x: CGFloat, _ top: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight,
           _ ink: NSColor, _ align: NSTextAlignment = .left) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attr = NSAttributedString(string:text, attributes: [.font: NSFont(descriptor: font.fontDescriptor.withDesign(.rounded)!, size:size)!, .foregroundColor:ink])
    let box = attr.size()
    attr.draw(at: CGPoint(x:x - (align == .right ? box.width : align == .center ? box.width/2 : 0), y:CGFloat(h)-top-box.height))
}
color(0xfffcf2).setFill()
rect(0,0,CGFloat(w),CGFloat(h)).fill()
label("HiDinosaur",48,29,68,.black,deep)
label("恐龙岛图鉴",451,51,43,.heavy,accent)
label("BLENDER   /   30  CHARACTERS",1671,64,25,.heavy,accent,.right)
let palette: [UInt32] = [0xd4f4dc,0xd9eff8,0xffeac8,0xdaf4ef,0xeee4fa,0xffdfd5,0xffefbc,0xfbe3ec]
for (i,match) in entries.enumerated() {
    func field(_ k: Int) -> String { (source as NSString).substring(with: match.range(at:k)) }
    let x = CGFloat(48 + 330 * (i % 5)), y = CGFloat(134 + 326 * (i / 5))
    let bg = NSBezierPath(roundedRect:rect(x,y,314,310), xRadius:34, yRadius:34)
    color(palette[i % palette.count]).setFill()
    bg.fill()
    label(String(format:"%02d",i+1),x+19,y+16,19,.heavy,accent)
    let path = "Sources/HiDinosaurCore/Resources/ModelsHD/" + field(1) + ".png"
    let file = CGImageSourceCreateWithURL(URL(fileURLWithPath:path) as CFURL,nil)!
    let portrait = CGImageSourceCreateImageAtIndex(file,0,nil)!
    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width:0,height:-6),blur:12,color:deep.withAlphaComponent(0.27).cgColor)
    canvas.draw(portrait,in:rect(x+35,y+1,244,244))
    canvas.restoreGState()
    label(field(2),x+157,y+237,28,.heavy,deep,.center)
    label(field(3),x+157,y+274,18,.bold,accent,.center)
}
let dest = URL(fileURLWithPath: "docs/gallery.png")
let out = CGImageDestinationCreateWithURL(dest as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(out,canvas.makeImage()!,nil)
precondition(CGImageDestinationFinalize(out))
