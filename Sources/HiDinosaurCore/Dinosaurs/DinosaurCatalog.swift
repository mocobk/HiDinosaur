import Foundation

/// One selectable dinosaur.
public struct DinosaurSpecies {
    public let id: String
    public let modelFile: String
    public let nameZh: String
    public let nameEn: String
    public let tagline: String
    /// Part-based hints for the Gobkit models. Ignored when `regionHints` is set.
    public let hints: RigHints
    /// Region hints for single-shell high-detail models. When set, `RegionRigBuilder` is used
    /// instead of `RigBuilder`.
    public let regionHints: RegionHints?
    /// True for models from `tools/blender/studio.py`, which ship their own complete skeleton
    /// (including eyelids) and need no re-rigging.
    public let usesGeneratedRig: Bool
    /// Multiplier for the "cute exaggeration" layer (bounce, tail wag, eye squint).
    public let exaggeration: Float

    public init(id: String, modelFile: String, nameZh: String, nameEn: String,
                tagline: String, hints: RigHints = RigHints(),
                regionHints: RegionHints? = nil,
                usesGeneratedRig: Bool = false,
                exaggeration: Float = 1.0) {
        self.id = id
        self.modelFile = modelFile
        self.nameZh = nameZh
        self.nameEn = nameEn
        self.tagline = tagline
        self.hints = hints
        self.regionHints = regionHints
        self.usesGeneratedRig = usesGeneratedRig
        self.exaggeration = exaggeration
    }

    /// True when this species uses a single-shell high-detail model.
    public var isRegionRig: Bool { regionHints != nil && !usesGeneratedRig }
}

public enum DinosaurCatalog {
    public static let generated: [DinosaurSpecies] = [
        DinosaurSpecies(
            id: "gen-trex", modelFile: "gen-trex.glb",
            nameZh: "霸王龙", nameEn: "Tyrannosaurus",
            tagline: "小短手，大嗓门",
            usesGeneratedRig: true,
            exaggeration: 1.0),
        DinosaurSpecies(
            id: "gen-triceratops", modelFile: "gen-triceratops.glb",
            nameZh: "三角龙", nameEn: "Triceratops",
            tagline: "三只角，顶天立地",
            usesGeneratedRig: true,
            exaggeration: 0.9),
        DinosaurSpecies(
            id: "gen-stegosaurus", modelFile: "gen-stegosaurus.glb",
            nameZh: "剑龙", nameEn: "Stegosaurus",
            tagline: "背上一排小船帆",
            usesGeneratedRig: true,
            exaggeration: 0.9),
        DinosaurSpecies(
            id: "gen-spinosaurus", modelFile: "gen-spinosaurus.glb",
            nameZh: "棘龙", nameEn: "Spinosaurus",
            tagline: "背上的帆比船还大",
            usesGeneratedRig: true,
            exaggeration: 1.0),
        DinosaurSpecies(
            id: "gen-ankylosaurus", modelFile: "gen-ankylosaurus.glb",
            nameZh: "甲龙", nameEn: "Ankylosaurus",
            tagline: "自带装甲的小坦克",
            usesGeneratedRig: true,
            exaggeration: 0.85),
        DinosaurSpecies(
            id: "gen-carnotaurus", modelFile: "gen-carnotaurus.glb",
            nameZh: "食肉牛龙", nameEn: "Carnotaurus",
            tagline: "头顶一对小恶魔角",
            usesGeneratedRig: true,
            exaggeration: 1.1),
        DinosaurSpecies(
            id: "gen-pachycephalosaurus", modelFile: "gen-pachycephalosaurus.glb",
            nameZh: "肿头龙", nameEn: "Pachycephalosaurus",
            tagline: "铁头功冠军",
            usesGeneratedRig: true,
            exaggeration: 1.0),
        DinosaurSpecies(
            id: "gen-oviraptor", modelFile: "gen-oviraptor.glb",
            nameZh: "窃蛋龙", nameEn: "Oviraptor",
            tagline: "长着羽毛的跑步健将",
            usesGeneratedRig: true,
            exaggeration: 1.1),
        DinosaurSpecies(
            id: "gen-pterodactylus", modelFile: "gen-pterodactylus.glb",
            nameZh: "翼龙", nameEn: "Pterodactylus",
            tagline: "张开翅膀就是一片天",
            usesGeneratedRig: true,
            exaggeration: 1.15),
        DinosaurSpecies(
            id: "gen-plesiosaurus", modelFile: "gen-plesiosaurus.glb",
            nameZh: "蛇颈龙", nameEn: "Plesiosaurus",
            tagline: "脖子长到看不见尾巴",
            usesGeneratedRig: true,
            exaggeration: 0.95),
        DinosaurSpecies(
            id: "gen-velociraptor", modelFile: "gen-velociraptor.glb",
            nameZh: "速龙", nameEn: "Velociraptor",
            tagline: "带镰刀爪的小短手飞毛腿",
            usesGeneratedRig: true,
            exaggeration: 1.2),
        DinosaurSpecies(
            id: "gen-parasaurolophus", modelFile: "gen-parasaurolophus.glb",
            nameZh: "副栉龙", nameEn: "Parasaurolophus",
            tagline: "头顶自带一根小号",
            usesGeneratedRig: true,
            exaggeration: 1.0),
        DinosaurSpecies(
            id: "gen-brachiosaurus", modelFile: "gen-brachiosaurus.glb",
            nameZh: "腕龙", nameEn: "Brachiosaurus",
            tagline: "脖子一伸，云朵当零食",
            usesGeneratedRig: true,
            exaggeration: 0.9),
        DinosaurSpecies(
            id: "gen-compsognathus", modelFile: "gen-compsognathus.glb",
            nameZh: "美颌龙", nameEn: "Compsognathus",
            tagline: "巴掌大小，胆子最大",
            usesGeneratedRig: true,
            exaggeration: 1.25),
        DinosaurSpecies(id: "gen-dilophosaurus", modelFile: "gen-dilophosaurus.glb",
                        nameZh: "双脊龙", nameEn: "Dilophosaurus", tagline: "两把小扇子，开跑就起风", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-styracosaurus", modelFile: "gen-styracosaurus.glb",
                        nameZh: "戟龙", nameEn: "Styracosaurus", tagline: "一圈长刺，像个小太阳", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-diplodocus", modelFile: "gen-diplodocus.glb",
                        nameZh: "梁龙", nameEn: "Diplodocus", tagline: "长脖子配上小皮鞭", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-therizinosaurus", modelFile: "gen-therizinosaurus.glb",
                        nameZh: "镰刀龙", nameEn: "Therizinosaurus", tagline: "我的长指甲，专挑嫩叶", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-allosaurus", modelFile: "gen-allosaurus.glb",
                        nameZh: "异特龙", nameEn: "Allosaurus", tagline: "眉骨高高，走路带风", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-kentrosaurus", modelFile: "gen-kentrosaurus.glb",
                        nameZh: "钉状龙", nameEn: "Kentrosaurus", tagline: "尾巴一甩，亮出尖刺", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-corythosaurus", modelFile: "gen-corythosaurus.glb",
                        nameZh: "冠龙", nameEn: "Corythosaurus", tagline: "戴上头盔，唱支小曲", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-amargasaurus", modelFile: "gen-amargasaurus.glb",
                        nameZh: "阿马加龙", nameEn: "Amargasaurus", tagline: "两排长刺，从脖子排到背", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-iguanodon", modelFile: "gen-iguanodon.glb",
                        nameZh: "禽龙", nameEn: "Iguanodon", tagline: "竖起拇指，给你点赞", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-ceratosaurus", modelFile: "gen-ceratosaurus.glb",
                        nameZh: "角鼻龙", nameEn: "Ceratosaurus", tagline: "鼻尖独角，抬头打招呼", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-gallimimus", modelFile: "gen-gallimimus.glb",
                        nameZh: "似鸡龙", nameEn: "Gallimimus", tagline: "长腿一迈，跑过一阵风", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-pachyrhinosaurus", modelFile: "gen-pachyrhinosaurus.glb",
                        nameZh: "厚鼻龙", nameEn: "Pachyrhinosaurus", tagline: "鼻子上有一块小盾牌", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-baryonyx", modelFile: "gen-baryonyx.glb",
                        nameZh: "重爪龙", nameEn: "Baryonyx", tagline: "长嘴弯爪，河边钓鱼", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-edmontonia", modelFile: "gen-edmontonia.glb",
                        nameZh: "埃德蒙顿甲龙", nameEn: "Edmontonia", tagline: "肩披尖刺，背着小堡垒", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-microraptor", modelFile: "gen-microraptor.glb",
                        nameZh: "小盗龙", nameEn: "Microraptor", tagline: "四翼轻轻，滑过树梢", usesGeneratedRig: true),
        DinosaurSpecies(id: "gen-dracorex", modelFile: "gen-dracorex.glb",
                        nameZh: "龙王龙", nameEn: "Dracorex", tagline: "戴上尖角王冠，向你问好", usesGeneratedRig: true),
    ]

    /// Every selectable dinosaur — exactly one entry per species, all procedural.
    public static let all: [DinosaurSpecies] = generated

    public static func species(id: String) -> DinosaurSpecies? {
        all.first { $0.id == id }
    }
}
