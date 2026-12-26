import XCTest
import SceneKit
@testable import HiDinosaurCore

final class IslandTests: XCTestCase {
    func testThirtyPaintedRigs() throws {
        XCTAssertEqual(Set(DinosaurCatalog.all.map(\.nameZh)).count, 30)
        for species in DinosaurCatalog.all {
            let url = try XCTUnwrap(ResourceLocator.modelURL(named: species.modelFile))
            let model = try GLTFLoader.load(contentsOf: url)
            let geometry = try XCTUnwrap(model.skinned.first?.node.geometry)
            let skin = try XCTUnwrap(geometry.firstMaterial?.diffuse.contents as? NSImage)
            let cg = try XCTUnwrap(PlatformImage.cgImage(skin))
            XCTAssertEqual(cg.width, 1024)
            XCTAssertEqual(cg.height, 1024)
            XCTAssertEqual(geometry.sources(for: .texcoord).first?.vectorCount,
                           geometry.sources(for: .vertex).first?.vectorCount)
            XCTAssertEqual(model.skinned.first?.node.skinner?.bones.count, 16)
            XCTAssertTrue(model.document.generator?.contains("Blender") == true)
            XCTAssertTrue(RoarSoundbank.all.contains(RoarSoundbank.fileName(for: species)))
        }
    }

    func testEveryBackdropCyclesWithoutChangingTheCast() throws {
        let controller = AppController(cameraSource: ScriptedCameraSource(stateOnStart: .permissionDenied))
        XCTAssertTrue(controller.select(DinosaurCatalog.all.last!))
        let people = MockTrackingSource.choreography(time: 1.6, count: 3)
        controller.apply(frame: MultiPersonSynthesis.frame(people: people, at: 10),dt: 1/60,time: 10)
        let initial = controller.slots
        XCTAssertEqual(Set(initial.map(\.speciesID)).count, 3)
        let start = controller.backgroundTheme
        var themes = Set<String>()
        for _ in BackgroundFactory.themes {
            controller.cycleBackground()
            themes.insert(try XCTUnwrap(controller.backgroundTheme?.id))
            let image = try XCTUnwrap(controller.stage.backgroundImage)
            XCTAssertGreaterThan(image.size.width, 700)
            XCTAssertLessThan(image.size.width, controller.backgroundTheme?.id == "christmas" ? 4097 : 800)
            XCTAssertEqual(controller.slots, initial)
        }
        XCTAssertEqual(controller.backgroundTheme, start)
        XCTAssertEqual(themes.count, 9)
        controller.backToSelection()
    }

    func testSimulatedGesturesCoverBlinkRoarAndWave() {
        let cast = (0..<300).map { MockTrackingSource.choreography(time: Double($0)/30, count: 3) }
        for i in 0..<3 {
            let player = cast.map { $0[i] }
            XCTAssertTrue(player.contains { $0.face.blinkLeft == 1 })
            XCTAssertTrue(player.contains { $0.face.jawOpen > 0.8 })
            XCTAssertTrue(player.contains { ($0.hands.first?.position.y ?? 0) > 0.72 })
            XCTAssertTrue(player.contains { $0.hands.isEmpty })
        }
    }
}
