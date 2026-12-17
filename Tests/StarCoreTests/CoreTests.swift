import XCTest
@testable import StarCore

final class CoreTests: XCTestCase {
    func testRulesMatchContractBytes() throws {
        let bundled = try Data(contentsOf: Bundle.module.url(forResource: "rules-v1", withExtension: "json")!)
        let source = try Data(contentsOf: repoRoot().appendingPathComponent("contracts/rules-v1.json"))
        XCTAssertEqual(bundled, source)
        XCTAssertEqual(Catalog.shared.pieces.map(\.id), ["I", "O", "T", "J", "L", "S", "Z"])
        XCTAssertEqual(Catalog.shared.pieces.map(\.name), ["长条", "方块", "丁字", "左钩", "右钩", "右阶", "左阶"])
        XCTAssertTrue(Catalog.shared.pieces.allSatisfy { $0.cellCount == 4 })
    }

    func testRotationsCloseAndRestore() {
        for piece in Catalog.shared.pieces.indices {
            var orientation = 0
            var x = Kinematics.spawnX(piece: piece)
            var y = 3
            let start = Set(Kinematics.cells(piece: piece, orientation: 0, x: x, y: y))
            for _ in 0..<4 {
                let turned = Kinematics.rotate(piece: piece, orientation: orientation, x: x, y: y, board: Board(), clockwise: true)
                XCTAssertNotNil(turned, "piece \(piece)")
                orientation = turned!.orientation
                x = turned!.x
                y = turned!.y
            }
            XCTAssertEqual(Set(Kinematics.cells(piece: piece, orientation: orientation, x: x, y: y)), start)
        }
    }

    func testWallAndFailedMoveDoNotMutate() {
        var game = Game.new(seed: 7, id: "wall")
        for _ in 0..<8 { _ = game.apply(.left) }
        let saved = game
        let effect = game.apply(.left)
        XCTAssertTrue(effect.invalid)
        XCTAssertEqual(game.x, saved.x)
        XCTAssertEqual(game.board, saved.board)
        XCTAssertEqual(game.orientation, saved.orientation)
    }

    func testLineClearOrderAndScore() {
        var game = Game.fixture(piece: "O", preview: "I", rows: ["13": "#........", "14": "###..####", "15": "###..####"])
        let effect = game.apply(.hardDrop)
        XCTAssertEqual(effect.lines, 2)
        XCTAssertEqual(game.score, 300)
        XCTAssertEqual(game.occupied, 1)
        XCTAssertEqual(game.board.rowText(15), "#........")
        XCTAssertEqual(game.shapeID, "I")
        XCTAssertNil(game.invariantError())
    }

    func testSpawnFailureKeepsScore() {
        var game = Game.fixture(piece: "I", preview: "O", rows: ["0": "....#...."])
        XCTAssertFalse(game.alive)
        XCTAssertEqual(game.phase, .ended)
        XCTAssertEqual(game.score, 0)
        let ignored = game.apply(.hardDrop)
        XCTAssertTrue(ignored.gameOver)
        XCTAssertEqual(game.score, 0)
    }

    func testRandomInputsHoldInvariants() {
        for seed in 0..<100 {
            var game = Game.new(seed: UInt64(seed), id: "rand-\(seed)")
            var stream = SplitMix64(state: UInt64(seed) ^ 99)
            var expected = 0
            for _ in 0..<500 {
                if !game.alive { break }
                let before = game.occupied
                let size = Catalog.shared.pieces[game.shape].cellCount
                let roll = Int(stream.next() % 12)
                let effect: StepEffect
                switch roll {
                case 0, 1: effect = game.apply(.left)
                case 2, 3: effect = game.apply(.right)
                case 4: effect = game.apply(.down)
                case 5: effect = game.apply(.cw)
                case 6: effect = game.apply(.ccw)
                case 7: effect = game.apply(.hardDrop)
                case 8:
                    _ = game.apply(.pause)
                    effect = game.apply(.resume)
                default:
                    game.advance(milliseconds: Int(stream.next() % 80))
                    effect = StepEffect()
                }
                XCTAssertNil(game.invariantError(), "seed \(seed)")
                if effect.locked {
                    expected = game.occupied
                    XCTAssertEqual(game.occupied - before, size - 9 * effect.lines)
                    XCTAssertFalse(game.board.rows.contains(Spec.fullRow))
                }
                _ = expected
            }
        }
    }

    func testClockAgreesAcrossFrameRates() {
        let inputs: [(time: Int, seq: Int, command: Command)] = [
            (200, 0, .left), (200, 1, .left), (400, 0, .cw), (900, 0, .down),
            (1200, 0, .pause), (1600, 0, .resume), (1800, 0, .right), (2200, 0, .hardDrop),
        ]
        func run(_ slice: Int) -> Game {
            var game = Game.new(seed: 42, id: "clock")
            _ = game.apply(.down)
            game.simulate(totalMs: 4000, slice: slice, inputs: inputs)
            return game
        }
        let a = run(33)
        let b = run(16)
        let c = run(8)
        XCTAssertEqual(a.locks.map(\.board), b.locks.map(\.board))
        XCTAssertEqual(b.locks.map(\.board), c.locks.map(\.board))
        XCTAssertEqual(a.locks.map(\.preview), b.locks.map(\.preview))
        XCTAssertEqual(a.score, b.score)
        XCTAssertEqual(b.score, c.score)
        XCTAssertEqual(a.preview, c.preview)
    }

    func testRecordsAndCorruptSave() throws {
        var game = Game.new(seed: 3, id: "same")
        _ = game.apply(.hardDrop)
        var book = RecordBook()
        book.record(RunSummary(game: game, policy: "规则助手"))
        book.record(RunSummary(game: game, policy: "规则助手"))
        XCTAssertEqual(book.recent.count, 1)
        var wished = game
        wished.wishes = 1
        wished.wished = true
        XCTAssertEqual(RunCategory.classify(wishes: 1, autoLocks: 4, manualMoves: 2, policyChanges: 1), .wish)
        XCTAssertEqual(RunCategory.classify(wishes: 0, autoLocks: 4, manualMoves: 0, policyChanges: 0), .auto)
        XCTAssertEqual(RunCategory.classify(wishes: 0, autoLocks: 0, manualMoves: 3, policyChanges: 0), .manual)
        XCTAssertEqual(RunCategory.classify(wishes: 0, autoLocks: 2, manualMoves: 1, policyChanges: 0), .mixed)
        let saved = try JSONEncoder().encode(SavedGame(game: game, modelID: "none"))
        XCTAssertNoThrow(try SavedGame.decode(saved))
        XCTAssertThrowsError(try SavedGame.decode(Data("[]".utf8)))
    }

    func testLayoutFitsReferencePhones() {
        let phones: [(Double, Double, Double, Double)] = [
            (375, 667, 20, 0),
            (390, 844, 59, 34),
            (430, 932, 59, 34),
        ]
        for phone in phones {
            let metrics = ConsoleLayout.measure(width: phone.0, height: phone.1, safeTop: phone.2, safeBottom: phone.3)
            let canvas = Box(x: 0, y: 0, width: phone.0, height: phone.1)
            XCTAssertTrue(canvas.contains(metrics.shell), "\(phone)")
            XCTAssertTrue(metrics.screen.contains(metrics.board))
            XCTAssertEqual(metrics.board.width / metrics.cell, 9, accuracy: 0.01)
            XCTAssertEqual(metrics.board.height / metrics.cell, 16, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(metrics.shell.height - (metrics.screen.height + 16), 214)
            XCTAssertLessThan(metrics.turnCW.y, metrics.turnCCW.y, "A sits above B")
            for hit in metrics.hits {
                XCTAssertGreaterThanOrEqual(hit.minSide, 44, "\(phone) \(hit)")
                XCTAssertTrue(metrics.shell.contains(hit), "\(phone)")
            }
            for pair in metrics.hits.indices.dropFirst() {
                for earlier in metrics.hits.indices where earlier < pair {
                    XCTAssertFalse(metrics.hits[earlier].intersects(metrics.hits[pair]), "\(phone)")
                }
            }
        }
    }

    func testRNGDraws() throws {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("contracts/cases-v1.json"))
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let rows = json["rng"] as! [[String: Any]]
        XCTAssertEqual(rows.reduce(0) { $0 + ($1["draws"] as! [String]).count }, 36)
        for row in rows {
            var rng = SplitMix64(state: UInt64(row["seed"] as! Int))
            let draws = row["draws"] as! [String]
            for expected in draws {
                XCTAssertEqual(Catalog.shared.pieces[rng.nextShape()].id, expected)
            }
        }
    }

    func testScoreTextAndSpokenBoard() {
        XCTAssertEqual(ScoreText.sidebar(42), "00000042")
        XCTAssertEqual(ScoreText.sidebar(99_999_999), "99999999")
        XCTAssertEqual(ScoreText.sidebar(100_000_000), "100.00M")
        XCTAssertEqual(ScoreText.full(100_000_000), "100000000")
        let game = Game.new(seed: 3, id: "speak")
        XCTAssertTrue(game.spokenSummary.contains("当前"))
        XCTAssertTrue(game.spokenSummary.contains("预告"))
        XCTAssertTrue(game.spokenSummary.contains("分数"))
    }

    func testPadDeadZoneAndDiagonals() {
        XCTAssertNil(PadSteer.resolve(dx: 4, dy: 3, previous: nil))
        XCTAssertNil(PadSteer.resolve(dx: 12, dy: 12, previous: nil))
        XCTAssertEqual(PadSteer.resolve(dx: 12, dy: 12, previous: .left), .left)
        XCTAssertEqual(PadSteer.resolve(dx: -20, dy: 4, previous: nil), .left)
        XCTAssertEqual(PadSteer.resolve(dx: 3, dy: 20, previous: .left), .down)
        XCTAssertEqual(PadSteer.resolve(dx: 2, dy: -30, previous: nil), .up)
        XCTAssertEqual(PadDirection.up.command, .cw)
        XCTAssertEqual(PadDirection.down.command, .down)
        XCTAssertEqual(PadDirection(.cw), .up)
        XCTAssertNil(PadDirection(.hardDrop))
    }

    func testReplayPlaysAcceptedEventsWithoutWritingRecords() {
        var game = Game.new(seed: 9, id: "replay")
        var tape = ReplayTape(game: game)
        game.advance(milliseconds: 180)
        let clock = game.clock
        let moved = game.apply(.left)
        XCTAssertFalse(moved.invalid)
        tape.accept(clock: clock, action: "left", wishID: nil, auto: false, board: nil, pieces: game.pieces, game: game)
        _ = game.replaceActive(shape: Catalog.shared.index("O")!)
        tape.accept(clock: game.clock, action: "wish", wishID: "O", auto: false, board: nil, pieces: game.pieces, game: game)
        let played = tape.playback()
        XCTAssertEqual(played.shapeID, "O")
        XCTAssertEqual(played.x, game.x)
        let book = RecordBook()
        let before = book
        _ = tape.playback()
        XCTAssertEqual(book, before)
        game.pieces = 2000
        tape.accept(clock: game.clock, action: "hardDrop", wishID: nil, auto: true, board: game.board.checksum, pieces: 2000, game: game)
        XCTAssertTrue(tape.fragment)
        XCTAssertTrue(tape.events.isEmpty)
        XCTAssertEqual(tape.origin.pieces, 2000)
    }
}

func repoRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}
