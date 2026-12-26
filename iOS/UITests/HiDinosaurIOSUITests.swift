import XCTest

/// Real UI tests on the iOS Simulator: taps, orientation changes and layout assertions.
/// No camera is used (--autotest swaps in a scripted camera, demo mode drives the dinosaur).
final class HiDinosaurIOSUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--autotest-hold"]
        if name.contains("testLandscapeRightFist") { app.launchArguments.append("--test-right-fist") }
        app.launch()
    }

    private func screenshot(_ name: String) {
        let image = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // Also persist into the test runner's Documents so the host can collect real
        // screenshots even when the .xcresult attachment export is unavailable.
        let dir = NSHomeDirectory() + "/Documents/ios-screenshots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + name + ".png"
        try? image.pngRepresentation.write(to: URL(fileURLWithPath: path))
        print("SCREENSHOT_PATH: \(path)")
    }

    private func wakeStage() {
        if app.buttons["返回选择"].exists { return }
        app.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.30)).tap()
        usleep(240_000)
        XCTAssertTrue(app.buttons["返回选择"].exists)
    }

    private func enterStage() {
        usleep(570_000)
        XCTAssertFalse(app.buttons["返回选择"].exists)
        XCTAssertFalse(app.buttons["拍照"].exists)
        wakeStage()
    }

    func testSelectionScreenAndNavigation() throws {
        XCTAssertTrue(app.staticTexts["HiDinosaur"].waitForExistence(timeout: 10),
                      "选择页标题应出现")
        let cards = app.buttons.matching(identifier: "选择霸王龙")
        XCTAssertTrue(cards.firstMatch.exists, "霸王龙卡片应存在")
        screenshot("selection-portrait")

        cards.firstMatch.tap()
        enterStage()
        let backFrame = app.buttons["返回选择"].frame
        print("CHROME_FRAME back=\(backFrame) screen=\(app.windows.firstMatch.frame)")
        XCTAssertTrue(backFrame.minY < 80,
                      "返回按钮应紧贴状态栏下方（实测 minY=\(backFrame.minY)）")
        XCTAssertTrue(app.buttons["演示模式开关"].exists,
                      "演示模式开关应存在")
        XCTAssertTrue(app.buttons["拍照"].exists, "拍照按钮应存在")
        XCTAssertTrue(app.buttons["放大"].exists && app.buttons["缩小"].exists
                        && app.buttons["重置缩放与旋转"].exists,
                      "缩放控件应统一为圆形玻璃按钮组")
        // The permission card must sit in the lower third so the dinosaur stays visible.
        let card = app.staticTexts["摄像头权限未开启"]
        XCTAssertTrue(card.exists, "权限提示卡应出现")
        let screenHeight = app.windows.firstMatch.frame.height
        XCTAssertTrue(card.frame.minY > screenHeight * 0.5,
                      "权限卡应靠下摆放，避免遮挡舞台中央")
        // The hint pill is hidden while the card is visible: no duplicated message.
        let duplicatedHint = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "请在「设置"))
        XCTAssertEqual(duplicatedHint.count, 0, "权限提示不应重复出现在提示条与卡片中")
        screenshot("interaction-portrait")

        // Demo mode replaces the camera so the main interaction flow can run without
        // granting photo/camera permissions during the test.
        wakeStage()
        app.buttons["演示模式开关"].tap()
        sleep(1)
        XCTAssertEqual(app.buttons["演示模式开关"].value as? String, "开",
                       "演示模式开关应切到开启状态，并同步到 AppController")
        XCTAssertFalse(app.staticTexts["摄像头权限未开启"].exists,
                       "开启演示模式后权限卡应消失")
        screenshot("interaction-demo")

        wakeStage()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        wakeStage()
        XCTAssertTrue(app.buttons["返回"].exists || app.buttons["返回选择"].exists,
                      "横屏后互动界面仍应可见")
        screenshot("interaction-landscapeLeft")

        XCUIDevice.shared.orientation = .portraitUpsideDown
        sleep(1)
        screenshot("interaction-portraitUpsideDown")

        XCUIDevice.shared.orientation = .landscapeRight
        sleep(1)
        screenshot("interaction-landscapeRight")

        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        wakeStage()
        XCTAssertTrue(app.buttons["返回"].exists || app.buttons["返回选择"].exists)
    }

    func testBackToSelection() throws {
        XCTAssertTrue(app.staticTexts["HiDinosaur"].waitForExistence(timeout: 10))
        let card = app.buttons.matching(identifier: "选择霸王龙").firstMatch
        XCTAssertTrue(card.exists)
        card.tap()
        enterStage()
        let back = app.buttons["返回选择"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        XCTAssertTrue(app.staticTexts["HiDinosaur"].waitForExistence(timeout: 5),
                      "返回后应回到选择页")
    }
}

extension HiDinosaurIOSUITests {
    func testGalleryAndGroupDemo() {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["全部恐龙"].waitForExistence(timeout: 10))
        app.buttons["全部恐龙"].tap()
        XCTAssertTrue(app.buttons["关闭图鉴"].waitForExistence(timeout: 4))
        let last = app.buttons["预览龙王龙"]
        for _ in 0..<6 {
            if last.exists && last.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(last.isHittable)
        last.tap()
        XCTAssertTrue(app.buttons["选择龙王龙"].waitForExistence(timeout: 3))
        app.buttons["下一只"].tap()
        XCTAssertTrue(app.buttons["选择霸王龙"].waitForExistence(timeout: 3))
        app.buttons["演示模式"].tap()
        enterStage()
        let group = app.buttons["三人同台"]
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        group.tap()
        XCTAssertEqual(group.value as? String,"开")
        app.buttons["切换场景"].tap()
        app.buttons["放大"].tap()
        app.buttons["重置缩放与旋转"].tap()
        screenshot("group")
        app.buttons["返回选择"].tap()
        XCTAssertTrue(app.buttons["选择霸王龙"].waitForExistence(timeout: 3))
    }
}

extension HiDinosaurIOSUITests {
    func testInteractivePlaybook() throws {
        XCUIDevice.shared.orientation = .portrait
        let play = app.buttons["互动玩法"]
        XCTAssertTrue(app.buttons["演示模式"].waitForExistence(timeout:10))
        app.buttons["演示模式"].tap()
        enterStage()
        XCTAssertTrue(play.waitForExistence(timeout:5))
        play.tap()
        XCTAssertTrue(app.buttons["触发烟花"].waitForExistence(timeout:4))
        screenshot("playbook")
        app.buttons["触发圣诞礼物"].tap()
        XCTAssertTrue(app.staticTexts["圣诞礼物"].waitForExistence(timeout:2))
        usleep(640_000)
        screenshot("christmas")
        app.buttons["切换场景"].tap()
        play.tap()
        app.buttons["触发召唤伙伴"].tap()
        sleep(2)
        wakeStage()
        play.tap()
        app.buttons["触发烟花"].tap()
        sleep(1)
        screenshot("guests")
        play.tap()
        app.buttons["触发下雪"].tap()
        XCTAssertTrue(app.staticTexts["下雪"].waitForExistence(timeout:2))
        screenshot("snow")
        play.tap()
        let toggle = app.switches["四季自动切换"]
        if !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout:3))
        toggle.tap()
        XCTAssertTrue(app.buttons["30 秒"].waitForExistence(timeout:3))
        app.buttons["关闭玩法"].tap()
        app.buttons["返回选择"].tap()
        XCTAssertTrue(app.buttons["选择霸王龙"].waitForExistence(timeout:4))
    }
}

extension HiDinosaurIOSUITests {
    private func waitForPrint(_ card: XCUIElement) {
        // A second 3s countdown must fit within a print's 5s lifetime. Poll
        // promptly after the shutter instead of waiting for a 1s XCTest tick.
        usleep(2_800_000)
        for _ in 0..<35 {
            if card.exists { return }
            usleep(75_000)
        }
        XCTFail("没有看到照片卡片")
    }

    func testStackAndPagePhotos() throws {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["演示模式"].waitForExistence(timeout:10))
        app.buttons["演示模式"].tap()
        enterStage()
        let shutter = app.buttons["拍照"]
        XCTAssertTrue(shutter.waitForExistence(timeout:5))
        shutter.tap()
        let card = app.buttons["查看刚拍的照片"]
        waitForPrint(card)
        // The center holds a tappable print while it flies into the corner.
        wakeStage()
        shutter.tap()
        let previous = app.buttons["查看之前的照片"]
        waitForPrint(previous)
        usleep(530_000)
        screenshot("photo-stack")
        card.tap()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout:3))
        screenshot("album")
        app.buttons["上一张"].tap()
        XCTAssertTrue(app.staticTexts["1 / 2"].waitForExistence(timeout:2))
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout:2))
        sleep(5)
        app.buttons["关闭相册"].tap()
        XCTAssertFalse(card.exists)
        app.buttons["舞台相册"].tap()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout:2))
        app.buttons["关闭相册"].tap()
        app.buttons["返回选择"].tap()
    }
}

extension HiDinosaurIOSUITests {
    func testImmersiveGifts() {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["演示模式"].waitForExistence(timeout:10))
        app.buttons["演示模式"].tap()
        enterStage()
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.42)).tap()
        usleep(350_000)
        XCTAssertFalse(app.buttons["返回选择"].exists)
        wakeStage()
        app.buttons["互动玩法"].tap()
        app.buttons["触发圣诞礼物"].tap()
        XCTAssertTrue(app.staticTexts["圣诞礼物"].waitForExistence(timeout:2))
        usleep(3_650_000)
        XCTAssertFalse(app.buttons["返回选择"].exists)
        XCTAssertFalse(app.buttons["放大"].exists)
        screenshot("immersive")
        sleep(7)
        for (x,message) in [(0.18,"接住礼物 1/3 · 弹跳惊喜"),(0.82,"接住礼物 2/3 · 转一圈"),(0.18,"集齐 3 份礼物 · 圣诞舞会")] {
            app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.69)).tap()
            XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout:1.5))
            XCTAssertTrue(app.buttons["返回选择"].exists)
            if x > 0.5 { sleep(2) }
        }
        usleep(1_700_000)
        screenshot("gift-dance")
    }
}

extension HiDinosaurIOSUITests {
    func testVoiceAndViewport() {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["演示模式"].waitForExistence(timeout:10))
        app.buttons["演示模式"].tap()
        enterStage()
        let mic = app.buttons["语音指令"]
        XCTAssertEqual(mic.value as? String,"开")
        mic.tap()
        XCTAssertEqual(mic.value as? String,"关")
        mic.tap()
        XCTAssertEqual(mic.value as? String,"开")
        let point = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.44))
        point.tap()
        usleep(450_000)
        XCTAssertFalse(app.buttons["返回选择"].exists)
        for direction in [UIDeviceOrientation.portrait,.landscapeLeft,.landscapeRight] {
            XCUIDevice.shared.orientation = direction
            usleep(850_000)
            let hint = app.descendants(matching:.any)["舞台提示"].firstMatch
            XCTAssertTrue(hint.waitForExistence(timeout:3))
            XCTAssertEqual(hint.frame.midX,app.windows.firstMatch.frame.midX,accuracy:3)
            screenshot("centered-\(direction.rawValue)")
        }
        XCUIDevice.shared.orientation = .portrait
        // Let the final rotation finish before calculating the tap coordinates.
        usleep(850_000)
        wakeStage()
        XCTAssertTrue(app.buttons["拍照"].exists)
        usleep(3_460_000)
        XCTAssertFalse(app.buttons["返回选择"].exists)
    }
}

extension HiDinosaurIOSUITests {
    func testLandscapeRightFist() {
        XCUIDevice.shared.orientation = .portrait
        let card = app.buttons["选择霸王龙"]
        XCTAssertTrue(card.waitForExistence(timeout:10))
        card.tap()
        let preview = app.descendants(matching:.any)["模拟取景"].firstMatch
        let action = app.descendants(matching:.any)["识别动作举起右拳"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout:4))
        for (device,video) in [(UIDeviceOrientation.portrait,"1"),(.landscapeLeft,"3"),(.landscapeRight,"4")] {
            XCUIDevice.shared.orientation = device
            usleep(1_150_000)
            XCTAssertEqual(preview.value as? String,video,"相机方向未跟随窗口")
            XCTAssertTrue(action.waitForExistence(timeout:2))
            XCTAssertFalse(app.staticTexts["识别动作举起左拳"].exists)
            screenshot("right-fist-\(video)")
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
