import StarAI
import StarCore
import StarLearning
import XCTest
@testable import Starwell

final class StoreTests: XCTestCase {
    @MainActor
    func testBackgroundPausesAndKeepsTheRun() {
        let store = GameStore(isolated: true)
        store.press(.left)
        let pieces = store.game.pieces
        store.enterBackground()
        XCTAssertEqual(store.modeText, "已暂停")
        store.resume()
        XCTAssertEqual(store.game.pieces, pieces)
        XCTAssertEqual(store.modeText, "手动操作")
    }

    @MainActor
    func testPressLeavesReady() {
        let store = GameStore(isolated: true)
        XCTAssertEqual(store.modeText, "准备")
        store.press(.left)
        XCTAssertEqual(store.game.phase, .playing)
        XCTAssertEqual(store.modeText, "手动操作")
    }

    @MainActor
    func testWishOncePerPiece() async {
        let store = GameStore(isolated: true)
        store.animations = false
        store.wish()
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(store.game.wishes, 1)
        store.wish()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.game.wishes, 1)
        XCTAssertEqual(store.message, "下一块可用")
    }

    @MainActor
    func testInterruptionsFiftyTimesDoNotDuplicatePieces() {
        let store = GameStore(isolated: true)
        for _ in 0..<50 {
            store.press(.left)
            store.pressStart()
            XCTAssertEqual(store.modeText, "已暂停")
            store.resume()
            store.enterBackground()
            store.resume()
            XCTAssertEqual(store.modeText, "手动操作")
            store.askRestart()
            store.askRestart()
            XCTAssertEqual(store.game.phase, .ready)
        }
        XCTAssertNil(store.game.invariantError())
    }

    @MainActor
    func testWishDuringAutoKeepsASingleSpend() async {
        let store = GameStore(isolated: true)
        store.animations = false
        store.toggleAuto()
        store.wish()
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(store.game.wishes, 1)
        let spent = store.game.wishes
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(store.game.wishes, spent)
        let category = RunCategory.classify(
            wishes: store.game.wishes,
            autoLocks: store.game.autoLocks,
            manualMoves: store.game.manualMoves,
            policyChanges: store.game.policyChanges
        )
        XCTAssertEqual(category, .wish)
    }

    @MainActor
    func testSaveRestoresAndCorruptFinishStaysSingle() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("starwell-save-\(UUID().uuidString)", isDirectory: true)
        let first = GameStore(isolated: true, directory: directory)
        first.press(.right)
        let x = first.game.x
        let seed = first.game.seed
        first.writeSave()
        let second = GameStore(isolated: true, directory: directory)
        XCTAssertEqual(second.modeText, "已暂停")
        XCTAssertEqual(second.game.seed, seed)
        XCTAssertEqual(second.game.x, x)
        try? Data("[]".utf8).write(to: directory.appendingPathComponent("save.json"))
        second.reloadSave()
        XCTAssertEqual(second.message, "存档已隔离，请重开")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        XCTAssertTrue(names.contains { $0.hasPrefix("corrupt-") })
        second.finish()
        second.enterBackground()
        second.finish()
        XCTAssertEqual(second.loadBook().recent.count, 1)
    }

    @MainActor
    func testBridgeCollectsAutoSamplesAndKeepsWeightsWhenLearningIsOff() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("starwell-learn-\(UUID().uuidString)", isDirectory: true)
        let bridge = LearningBridge(directory: directory, persists: true, allowsHeavy: false)
        bridge.attach(bundled: .zeros, id: "built-in", baseline: 1)
        let features = [Float](repeating: 0.2, count: Spec.features)
        bridge.noteLock(features: features, reward: 0, dead: false, eligible: true)
        bridge.noteLock(features: features, reward: 1, dead: false, eligible: true)
        let recorded = ContinuousClock.now
        while bridge.campaign.samples < 1, recorded.duration(to: .now) < .seconds(5) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(bridge.campaign.samples, 1)
        let before = bridge.campaign.study.online
        bridge.learningEnabled = false
        bridge.noteLock(features: features, reward: 1, dead: false, eligible: false)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(bridge.campaign.study.online, before)
        XCTAssertEqual(bridge.campaign.samples, 1)
    }

    func testReferencePhonesKeepHitsInside() {
        let phones = [(375.0, 667.0, 20.0, 0.0), (390.0, 844.0, 59.0, 34.0), (430.0, 932.0, 59.0, 34.0)]
        for phone in phones {
            let metrics = ConsoleLayout.measure(width: phone.0, height: phone.1, safeTop: phone.2, safeBottom: phone.3)
            XCTAssertLessThanOrEqual(metrics.shell.maxY, phone.1)
            XCTAssertEqual(metrics.board.width / metrics.cell, 9, accuracy: 0.01)
            XCTAssertEqual(metrics.board.height / metrics.cell, 16, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(metrics.shell.height - metrics.screen.height, 214)
            for hit in metrics.hits {
                XCTAssertGreaterThanOrEqual(hit.minSide, 44, "\(phone)")
                XCTAssertTrue(metrics.shell.contains(hit), "\(phone) \(hit)")
            }
            for (index, hit) in metrics.hits.enumerated() {
                for other in metrics.hits.dropFirst(index + 1) {
                    XCTAssertFalse(hit.intersects(other), "\(phone)")
                }
            }
        }
    }
}
