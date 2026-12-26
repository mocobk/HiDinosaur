import SceneKit
import simd

private func holidayColor(_ hex:Int) -> NSColor {
    NSColor(srgbRed:CGFloat((hex >> 16)&255)/255,green:CGFloat((hex >> 8)&255)/255,
            blue:CGFloat(hex&255)/255,alpha:1)
}

/// Two arcs attached to the lens keep the lights clear of the cast even when zooming.
final class HolidayLights {
    let root = SCNNode()
    private var lamps: [SCNNode] = []
    private var wires: [SCNNode] = []
    private var lastSize: SIMD2<Float> = .zero

    init(camera:SCNNode) {
        root.name = "ChristmasLights"
        camera.addChildNode(root)
        let palette = [0xff4459,0xffdf64,0x28ebb8,0xffac4d,0x91deff]
        for i in 0...26 {
            let bulb = SCNSphere(radius:1)
            bulb.segmentCount = 12
            let color = holidayColor(palette[i%palette.count])
            bulb.firstMaterial?.lightingModel = .constant
            bulb.firstMaterial?.diffuse.contents = color
            let lamp = SCNNode(geometry:bulb)
            let glow = SCNPlane(width:7,height:6)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.writesToDepthBuffer = false
            material.blendMode = .add
            let space = CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(data:nil,width:48,height:48,bitsPerComponent:8,bytesPerRow:0,
                                   space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
               let gradient = CGGradient(colorsSpace:space,colors:[color.cgColor,
                     color.withAlphaComponent(0).cgColor] as CFArray,locations:[0,1]) {
                let c = CGPoint(x:24,y:24)
                ctx.drawRadialGradient(gradient,startCenter:c,startRadius:0,endCenter:c,endRadius:24,options:[])
                material.diffuse.contents = ctx.makeImage()
            }
            glow.materials = [material]
            let halo = SCNNode(geometry:glow)
            lamp.addChildNode(halo)
            root.addChildNode(lamp)
            lamps.append(lamp)
            if i > 0 {
                let strand = SCNCylinder(radius:1,height:1)
                strand.radialSegmentCount = 6
                strand.firstMaterial?.diffuse.contents = holidayColor(0x215645)
                let wire = SCNNode(geometry:strand)
                root.addChildNode(wire)
                wires.append(wire)
            }
        }
    }

    func update(time:Double,camera:SCNNode,aspect:CGFloat) {
        let height = 2*tan(Float(camera.camera?.fieldOfView ?? 30)*Float.pi/360)
        let size = SIMD2(height*Float(aspect),height)
        if size != lastSize {
            lastSize = size
            let radius = min(size.x,size.y)*0.009
            var last = SIMD3<Float>.zero
            for (i,lamp) in lamps.enumerated() {
                let t = Float(i)/Float(lamps.count-1)
                let sag = abs(sin(t*Float.pi*2))
                let p = SIMD3((t-0.5)*size.x,(0.50-0.114*sag)*size.y,-1)
                lamp.simdPosition = p-[0,radius,0]
                lamp.simdScale = [radius,1.31*radius,radius]
                if i > 0 {
                    let wire = wires[i-1]
                    wire.simdPosition = (p+last)/2
                    wire.simdOrientation = simd_quatf(from:[0,1,0],to:simd_normalize(p-last))
                    wire.simdScale = [radius*0.14,simd_length(p-last),radius*0.14]
                }
                last = p
            }
        }
        for (i,lamp) in lamps.enumerated() {
            lamp.opacity = CGFloat(0.72+0.28*cos(time*3.35+Double(i)*1.92))
        }
    }
}

enum HolidayParcel {
    static func make(_ i:Int) -> SCNNode {
        let gift = SCNNode()
        gift.name = "Present"
        let paper = holidayColor([0xdf143d,0x009677,0x4772e7,0xffae33][i%4])
        let ribbon = holidayColor(i%4 == 3 ? 0xc31339 : 0xffdf74)
        func part(_ shape:SCNGeometry, _ color:NSColor, _ at:SIMD3<Float>) -> SCNNode {
            let material = SCNMaterial()
            material.lightingModel = .blinn
            material.diffuse.contents = color
            material.specular.contents = NSColor(white:0.65,alpha:1)
            shape.materials = [material]
            let node = SCNNode(geometry:shape)
            node.simdPosition = at
            gift.addChildNode(node)
            return node
        }
        func box(_ w:CGFloat,_ h:CGFloat,_ d:CGFloat,_ y:Float,_ c:NSColor) {
            let shape = SCNBox(width:w,height:h,length:d,chamferRadius:0.036)
            shape.chamferSegmentCount = 2
            _ = part(shape,c,[0,y,0])
        }
        box(1,0.78,0.86,-0.08,paper)
        box(1.07,0.21,0.94,0.35,paper)
        box(0.18,0.94,0.96,0,ribbon)
        box(1.09,0.94,0.15,0,ribbon)
        for side:Float in [-1,1] {
            let ring = SCNTorus(ringRadius:0.17,pipeRadius:0.039)
            ring.ringSegmentCount = 14
            ring.pipeSegmentCount = 6
            let bow = part(ring,ribbon,[side*0.17,0.61,0])
            bow.simdScale = [1.11,1,0.57]
            bow.simdEulerAngles = [.pi/2,0,side*0.52]
        }
        return gift
    }
}
