import XCTest

final class FlowUITests: XCTestCase {
    func testReadyManualAutoWishPauseAndRestart() {
        continueAfterFailure = false
        let app = launch(["--reset-save", "--disable-animations", "--ui-pace", "--model-mode", "heuristic", "--seed", "7"])
        let mode = app.descendants(matching: .any)["hud.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        XCTAssertEqual(mode.label, "准备")
        shot("ready")

        tap("pad.left", app)
        waitLabel(mode, "手动操作")
        shot("manual")
        tap("pad.right", app)
        tap("pad.soft", app)
        tap("pad.drop", app)
        tap("turn.cw", app)
        tap("turn.ccw", app)
        app.descendants(matching: .any)["pad.left"].press(forDuration: 0.35)

        tap("action.wish", app)
        let message = app.descendants(matching: .any)["hud.message"]
        let showed = expectation(for: NSPredicate(format: "label CONTAINS '换' OR label CONTAINS '合适' OR label CONTAINS '可用' OR label CONTAINS '没有'"), evaluatedWith: message)
        wait(for: [showed], timeout: 20)
        shot("wish")

        tap("action.auto", app)
        waitLabel(mode, "AI 自动")
        shot("auto")
        tap("action.start", app)
        waitLabel(mode, "已暂停")
        shot("pause")
        tap("menu.resume", app)
        waitLabel(mode, "AI 自动")
        tap("action.start", app)
        waitLabel(mode, "已暂停")
        tap("menu.restart", app)
        tap("menu.restart", app)
        waitLabel(mode, "准备")
    }

    func testEndedRetryAndMissingModelLabel() {
        let app = launch(["--reset-save", "--disable-animations", "--fixture", "ended", "--model-mode", "missing"])
        let mode = app.descendants(matching: .any)["hud.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        XCTAssertEqual(mode.label, "结束")
        XCTAssertEqual(app.descendants(matching: .any)["hud.policy"].label, "规则助手")
        shot("ended")
        tap("result.retry", app)
        XCTAssertEqual(mode.label, "准备")
    }

    func testBundledNetworkIsNamed() {
        let app = launch(["--reset-save", "--disable-animations"])
        let policy = app.descendants(matching: .any)["hud.policy"]
        XCTAssertTrue(policy.waitForExistence(timeout: 8))
        XCTAssertEqual(policy.label, "价值网络")
    }

    func testGrowthCenterIsReachableBeforeStartingGame() {
        let app = launch(["--reset-save"])
        let entry = app.buttons["action.growth"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        XCTAssertTrue(app.staticTexts["AI 成长中心"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["自动玩时学习"].exists)
        app.buttons["关闭"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
    }

    func testGrowthCenterShowsLiveTrainingFields() {
        let app = launch(["--reset-save", "--disable-animations"])
        tap("action.start", app)
        app.buttons["查看 AI"].tap()
        app.buttons["成长中心"].tap()
        XCTAssertTrue(app.staticTexts["AI 成长中心"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["累计训练方块"].exists)
        XCTAssertTrue(app.staticTexts["模型更新次数"].exists)
        shot("growth")
        app.buttons["从零培养"].tap()
        XCTAssertTrue(app.staticTexts["规则助手正在教学"].waitForExistence(timeout: 3))
        shot("lab")
        app.buttons["关闭"].tap()
        tap("action.start", app)
        app.buttons["查看 AI"].tap()
        app.buttons["成长中心"].tap()
        app.buttons["同题对战"].tap()
        app.buttons["开始同题"].tap()
        XCTAssertTrue(app.staticTexts["同题对战"].waitForExistence(timeout: 3))
        shot("duel")
    }

    func testCorruptModelStaysLabeled() {
        let app = launch(["--reset-save", "--disable-animations", "--model-mode", "corrupt"])
        XCTAssertEqual(app.descendants(matching: .any)["hud.policy"].label, "规则助手")
        tap("action.start", app)
        app.buttons["查看 AI"].tap()
        XCTAssertTrue(app.staticTexts["权重损坏"].waitForExistence(timeout: 3))
    }

    func testHitsFitTheRunningSimulator() {
        let app = launch(["--reset-save", "--disable-animations", "--model-mode", "heuristic"])
        let ids = ["action.auto", "action.wish", "pad.left", "pad.right", "pad.soft", "pad.drop", "turn.cw", "turn.ccw", "action.start", "action.growth"]
        var frames: [CGRect] = []
        let window = app.windows.firstMatch.frame
        for id in ids {
            let element = app.descendants(matching: .any)[id]
            XCTAssertTrue(element.waitForExistence(timeout: 5), id)
            XCTAssertTrue(element.isHittable, id)
            XCTAssertGreaterThanOrEqual(element.frame.width, 44, id)
            XCTAssertGreaterThanOrEqual(element.frame.height, 44, id)
            XCTAssertTrue(window.contains(element.frame), id)
            for other in frames {
                XCTAssertFalse(element.frame.intersects(other), id)
            }
            frames.append(element.frame)
        }
    }

    func testLargeTextAndBothAppearancesStayReachable() {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-save", "--disable-animations", "--model-mode", "heuristic", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        XCUIDevice.shared.appearance = .dark
        app.launch()
        let start = app.descendants(matching: .any)["action.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(start.isHittable)
        XCUIDevice.shared.appearance = .light
        XCTAssertTrue(start.isHittable)
        XCUIDevice.shared.appearance = .dark
    }

    func testCaptureNativeStorefrontScreens() {
        continueAfterFailure = false
        // Only clear previous test data. Do not force any seed, model, score or game fixture.
        let app = launch(["--reset-save"])
        let mode = app.descendants(matching: .any)["hud.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        XCTAssertEqual(mode.label, "准备")
        XCTAssertTrue(app.buttons["action.growth"].isHittable)
        shot("storefront-01-home")

        // Real manual actions make a small board without any pre-filled score or cells.
        tap("pad.left", app)
        tap("turn.ccw", app)
        tap("pad.right", app)
        tap("pad.right", app)
        tap("turn.ccw", app)
        tap("pad.left", app)
        tap("turn.cw", app)
        tap("turn.ccw", app)
        let isManual = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "手动操作"), object: mode)
        wait(for: [isManual], timeout: 5)
        shot("storefront-02-play")

        tap("action.growth", app)
        XCTAssertTrue(app.staticTexts["AI 成长中心"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["自动玩时学习"].exists)
        shot("storefront-03-growth")
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    private func waitLabel(_ element: XCUIElement, _ text: String) {
        let matched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", text), object: element)
        wait(for: [matched], timeout: 8)
    }

    private func tap(_ identifier: String, _ app: XCUIApplication) {
        let element = app.descendants(matching: .any)[identifier]
        XCTAssertTrue(element.waitForExistence(timeout: 5), identifier)
        element.tap()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
