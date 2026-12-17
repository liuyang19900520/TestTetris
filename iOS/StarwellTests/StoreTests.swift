import StarCore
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
