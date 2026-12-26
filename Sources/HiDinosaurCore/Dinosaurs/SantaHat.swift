import SceneKit
import simd

/// In the Blender head template the eyes are at (±0.466, 2.744, 1.007).
/// Fit in that coordinate system, then transform once into the skull's bind space.
extension DinosaurRig {
    public var holidayHat: SCNNode? { bones[.head]?.childNode(withName:"SantaHat",recursively:false) }

    func dressForChristmas(_ active: Bool) {
        guard active else { holidayHat?.removeFromParentNode(); return }
        guard holidayHat == nil, let head = bones[.head], let bind = restModel[.head],
              let l = pivots[.eyeL], let r = pivots[.eyeR], let neck = pivots[.head] else { return }
        let eyes = (l+r)/2
        let height = (eyes.y-neck.y)/0.644
        let breadth = abs(l.x-r.x)/0.932
        guard height > 0, breadth > 0 else { return }
        let fit = SantaHat.Fit(species.id)
        let anchor = eyes + [0,(fit.y-2.744)*height,(fit.z-1.007)*height]
        var model = simd_float4x4(diagonal:[breadth*fit.rx,height*fit.rise,height*fit.rz,1])
        model.columns.3 = SIMD4(anchor,1)
        let hat = SantaHat.make(forward:fit.forward)
        hat.simdTransform = bind.inverse * model
        head.addChildNode(hat)
    }
}

private enum SantaHat {
    // x/z are half widths. Leave the brows, frill and independent horns exposed.
    struct Fit {
        let y,z,rx,rz,rise:Float
        let forward:Bool
        init(_ id:String) {
            let f:(Float,Float,Float,Float,Float)
            switch id {
            case "gen-triceratops": f=(3.245,0.545,0.285,0.30,0.435)
            case "gen-styracosaurus": f=(3.24,0.58,0.425,0.31,0.46)
            case "gen-pachyrhinosaurus": f=(3.205,0.735,0.36,0.235,0.414)
            case "gen-pachycephalosaurus": f=(3.51,0.38,0.455,0.46,0.455)
            case "gen-corythosaurus": f=(3.72,0.31,0.34,0.43,0.415)
            case "gen-dilophosaurus": f=(3.56,0.42,0.55,0.48,0.45)
            case "gen-parasaurolophus": f=(3.43,0.38,0.36,0.44,0.426)
            case "gen-oviraptor": f=(3.525,0.36,0.35,0.38,0.40)
            case "gen-brachiosaurus": f=(3.382,0.49,0.438,0.395,0.456)
            case "gen-pterodactylus": f=(3.23,0.53,0.415,0.30,0.465)
            case "gen-carnotaurus","gen-dracorex","gen-allosaurus": f=(3.24,0.407,0.377,0.385,0.475)
            case "gen-velociraptor","gen-microraptor","gen-gallimimus","gen-therizinosaurus":
                f=(3.48,-0.125,0.44,0.34,0.46)
            case "gen-compsognathus": f=(3.365,0.15,0.46,0.375,0.49)
            default: f=(3.205,0.43,0.515,0.439,0.505)
            }
            (y,z,rx,rz,rise) = f
            forward = id == "gen-triceratops" || id == "gen-pachyrhinosaurus"
        }
    }

    private typealias V = SIMD3<Float>
    // A swept tube with separate tangents at the folded tip, in units of brim radius.
    private static func knit(_ rings:[(Float,Float,Float,Float)], white:Bool, forward:Bool) -> SCNGeometry {
        let count = 48
        var points = [V](), faces = [Int32]()
        for (j,ring) in rings.enumerated() {
            let (dx,y,r,angle) = ring
            for i in 0..<count {
                let a = 2*Float.pi*Float(i)/Float(count)
                let pleat = white ? 0.013*cos(16*a) : 0.021*sin(7*a+0.3*y)
                let x = r*(1+pleat)*cos(a), z = r*(1+pleat)*sin(a)
                let p = V(dx+x*cos(angle),y-x*sin(angle),z)
                points.append(forward ? [p.z,p.y,p.x] : p)
                if j > 0 {
                    let k = Int32((j-1)*count+i)
                    let next = Int32((j-1)*count+(i+1)%count)
                    let n = Int32(count)
                    let pair = [k,k+n,next,next,k+n,next+n]
                    faces += forward ? Array(pair.reversed()) : pair
                }
            }
        }
        var normals = [V](repeating:.zero,count:points.count)
        for j in stride(from:0,to:faces.count,by:3) {
            let a = Int(faces[j]), b = Int(faces[j+1]), c = Int(faces[j+2])
            let n = simd_cross(points[b]-points[a],points[c]-points[a])
            normals[a] += n; normals[b] += n; normals[c] += n
        }
        func vector(_ p:V) -> SCNVector3 { SCNVector3(SCNFloat(p.x),SCNFloat(p.y),SCNFloat(p.z)) }
        let verts = SCNGeometrySource(vertices:points.map(vector))
        let shading = SCNGeometrySource(normals:normals.map { vector(simd_normalize($0)) })
        let geometry = SCNGeometry(sources:[verts,shading],elements:[SCNGeometryElement(indices:faces,primitiveType:.triangles)])
        geometry.materials = [felt(white ? 0xfff7e8 : 0xd70724)]
        return geometry
    }

    private static func felt(_ hex:Int) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = NSColor(srgbRed:CGFloat(hex >> 16)/255,green:CGFloat(hex >> 8 & 255)/255,
                                     blue:CGFloat(hex & 255)/255,alpha:1)
        m.specular.contents = NSColor(white:0.13,alpha:1)
        m.shininess = 0.18
        return m
    }

    static func make(forward:Bool) -> SCNNode {
        let root = SCNNode()
        root.name = "SantaHat"
        let crown = knit([(0,0,0.99,0),(0,0.24,0.96,0),(0.01,0.46,0.912,0.035),
                          (0.04,0.67,0.84,0.09),(0.097,0.87,0.75,0.20),
                          (0.18,1.032,0.655,0.35),(0.28,1.165,0.558,0.51),
                          (0.414,1.26,0.47,0.77),(0.586,1.313,0.40,1.145),
                          (0.777,1.325,0.346,1.56),(0.977,1.285,0.292,1.965),
                          (1.136,1.184,0.242,2.27),(1.25,1.054,0.196,2.59),
                          (1.325,0.886,0.155,2.84),(1.357,0.72,0.085,3.05)],
                         white:false,forward:forward)
        let brim = knit([(0,-0.155,0.006,0),(0,-0.155,0.886,0),(0,-0.138,1.006,0),
                         (0,-0.08,1.093,0),(0,0.01,1.133,0),(0,0.13,1.127,0),
                         (0,0.213,1.075,0),(0,0.258,0.97,0),(0,0.255,0.84,0)],
                        white:true,forward:false)
        root.addChildNode(SCNNode(geometry:crown))
        root.addChildNode(SCNNode(geometry:brim))
        func puff(_ center:V,_ scale:V,_ color:Int,_ tilt:Float=0) {
            let sphere = SCNSphere(radius:1)
            sphere.segmentCount = 16
            sphere.materials = [felt(color)]
            let node = SCNNode(geometry:sphere)
            node.simdPosition = center
            node.simdScale = scale
            node.simdEulerAngles.z = tilt
            root.addChildNode(node)
        }
        let tip:V = forward ? [0,0.657,1.365] : [1.365,0.657,0]
        puff(tip,V(repeating:0.297),0xfff9ec)
        for j in 0..<9 {
            let a = Float(j)*2.39996
            puff(tip+V(cos(a),sin(a),sin(2*a)*0.5)*0.182,V(repeating:0.132),0xfff9ef)
        }
        puff([-0.78,0.183,0.876],[0.105,0.227,0.066],0x057049,0.91)
        puff([-0.514,0.219,1.04],[0.096,0.199,0.061],0x178652,-0.52)
        puff([-0.632,0.068,0.991],V(repeating:0.109),0xff2136)
        puff([-0.48,0.027,1.075],V(repeating:0.083),0xd1091a)
        return root
    }
}
