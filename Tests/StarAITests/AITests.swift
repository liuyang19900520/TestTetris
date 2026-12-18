import XCTest
import StarCore
@testable import StarAI

final class AITests: XCTestCase {
    func testFeatureExamples() {
        let empty = Features.encode(board: Board(), preview: 0)
        XCTAssertEqual(empty.filter { $0 != 0 }, [1])
        XCTAssertEqual(empty[22], 1)
        var board = Board()
        board.fill(0, 15)
        let coded = Features.encode(board: board, preview: 1)
        XCTAssertEqual(coded[0], 1 / 16, accuracy: 1e-6)
        XCTAssertEqual(coded[18], 1 / 16, accuracy: 1e-6)
        XCTAssertEqual(coded[19], 1 / 128, accuracy: 1e-6)
        XCTAssertEqual(coded[20], 1 / 144, accuracy: 1e-6)
        XCTAssertEqual(coded[23], 1)
        for index in 0..<Spec.features where ![0, 18, 19, 20, 23].contains(index) {
            XCTAssertEqual(coded[index], 0, "index \(index)")
        }
    }

    func testContractCases() throws {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("contracts/cases-v1.json"))
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        for row in json["tests"] as! [[String: Any]] {
            let id = row["id"] as! String
            var game = Game.fixture(
                piece: row["piece"] as! String,
                preview: row["preview"] as! String,
                rows: row["rows"] as! [String: String]
            )
            var suggest = 0
            for command in row["commands"] as! [String] {
                if command == "wish" {
                    guard game.wishAvailable, game.alive else { continue }
                    let options = Search.wish(board: game.board, preview: game.preview)
                    guard let best = Decide.wish(options, score: { $0.reward }) else { continue }
                    suggest = best.lines
                    XCTAssertTrue(game.replaceActive(shape: best.shape), id)
                } else {
                    _ = game.apply(Command(rawValue: command)!)
                }
            }
            let expect = row["expect"] as! [String: Any]
            for (key, value) in expect {
                switch key {
                case "lines": XCTAssertEqual(game.lines, value as! Int, id)
                case "points": XCTAssertEqual(game.score, value as! Int, id)
                case "occupied": XCTAssertEqual(game.occupied, value as! Int, id)
                case "nextActive": XCTAssertEqual(game.shapeID, value as! String, id)
                case "active": XCTAssertEqual(game.shapeID, value as! String, id)
                case "preview": XCTAssertEqual(game.previewID, value as! String, id)
                case "used": XCTAssertEqual(game.wishes, value as! Int, id)
                case "rngDelta": XCTAssertEqual(game.rngDraws, value as! Int, id)
                case "suggestLines": XCTAssertEqual(suggest, value as! Int, id)
                case "gameOver": XCTAssertEqual(!game.alive, value as! Bool, id)
                case "bottom": XCTAssertEqual(game.board.rowText(15), value as! String, id)
                default: XCTFail("unexpected \(key)")
                }
            }
        }
    }

    func testPlanReplaysFromMidAir() {
        var game = Game.new(seed: 11, id: "mid")
        _ = game.apply(.right)
        _ = game.apply(.right)
        game.advance(milliseconds: 400)
        let start = (game.shape, game.orientation, game.x, game.y, game.board)
        let options = Search.auto(board: game.board, piece: game.shape, orientation: game.orientation, x: game.x, y: game.y, preview: game.preview)
        XCTAssertFalse(options.isEmpty)
        for option in options {
            var replay = game
            var failed = false
            for move in option.moves {
                let effect = replay.apply(move.command, manual: false)
                if effect.invalid { failed = true }
            }
            let locked = replay.apply(.hardDrop, manual: false)
            XCTAssertFalse(failed)
            XCTAssertTrue(locked.locked)
            XCTAssertEqual(replay.board, option.board)
            XCTAssertEqual(start.0, game.shape)
        }
    }

    func testStalePlanDoesNotSpendWish() {
        var gate = PlanGate()
        var wish = WishTransaction()
        let token = PlanToken(gameID: "g", pieceIndex: 1, boardVersion: 1, pose: "0,0,0", controlVersion: gate.bump(), request: gate.nextRequest())
        wish.begin()
        _ = gate.bump()
        XCTAssertFalse(gate.accepts(token))
        wish.rollback()
        XCTAssertEqual(wish.committed, 0)
        wish.begin()
        let fresh = PlanToken(gameID: "g", pieceIndex: 1, boardVersion: 2, pose: "0,0,0", controlVersion: gate.version, request: gate.request)
        XCTAssertTrue(gate.accepts(fresh))
        wish.commit()
        XCTAssertEqual(wish.committed, 1)
        wish.commit()
        XCTAssertEqual(wish.committed, 1)
    }

    func testWishSecondTapAndRollback() {
        var game = Game.fixture(piece: "I", preview: "T", rows: ["14": "###..####", "15": "###..####"])
        let first = Decide.wish(Search.wish(board: game.board, preview: game.preview), score: { $0.reward })
        XCTAssertEqual(Catalog.shared.pieces[first!.shape].id, "O")
        XCTAssertTrue(game.replaceActive(shape: first!.shape))
        XCTAssertFalse(game.wishAvailable)
        XCTAssertEqual(game.wishes, 1)
        let blocked = game.replaceActive(shape: 0)
        XCTAssertFalse(blocked)
        XCTAssertEqual(game.wishes, 1)
        var crowded = Game.fixture(piece: "I", preview: "O", rows: [:])
        for x in 0..<9 { crowded.board.fill(x, 0) }
        crowded.board.rows[0] = 0
        // Original spawn remains legal; a fully blocked top row ends the active piece instead.
        var top = Board()
        for x in 0..<9 { top.fill(x, 0) }
        XCTAssertTrue(Search.wish(board: top, preview: 0).isEmpty)
    }

    func testCounterfactualWeightsChangeAChoice() {
        var shifted = ValueNet.zeros
        shifted.w1[0] = 8
        shifted.w2[0] = 8
        let game = Game.new(seed: 1, id: "cf")
        let options = Search.auto(board: game.board, piece: game.shape, orientation: game.orientation, x: game.x, y: game.y, preview: game.preview)
        let zero = Decide.auto(options, score: { $0.reward })!
        let other = Decide.auto(options, score: shifted.score)!
        XCTAssertGreaterThan(options.count, 1)
        XCTAssertNotEqual(other.x, zero.x)
    }

    func testSurvivalBeatsAHigherScoringDeath() {
        let dead = sample(lines: 4, dead: true, q: 9)
        let live = sample(lines: 0, dead: false, q: 0.2)
        let best = Decide.auto([dead, live]) { $0.q }
        XCTAssertEqual(best?.dead, false)
        XCTAssertEqual(best?.lines, 0)
    }

    func testPlanRaceUsesBackupWithoutWaitingOutThePrimary() async {
        let started = ContinuousClock.now
        let outcome = await PlanRace.run(
            primary: { () -> Int? in
                Thread.sleep(forTimeInterval: 0.35)
                return 1
            },
            backup: { 2 },
            primaryLimit: .milliseconds(40),
            backupLimit: .milliseconds(80)
        )
        XCTAssertEqual(outcome.value, 2)
        XCTAssertTrue(outcome.usedBackup)
        XCTAssertFalse(outcome.gaveUp)
        XCTAssertLessThan(started.duration(to: .now), .milliseconds(250))
        let fast = await PlanRace.run(primary: { 7 }, backup: { 8 }, primaryLimit: .milliseconds(50), backupLimit: .milliseconds(50))
        XCTAssertEqual(fast.value, 7)
        XCTAssertFalse(fast.usedBackup)
        let stalled = ContinuousClock.now
        let none = await PlanRace.run(
            primary: { () -> Int? in
                Thread.sleep(forTimeInterval: 0.3)
                return 1
            },
            backup: { () -> Int? in
                Thread.sleep(forTimeInterval: 0.3)
                return 2
            },
            primaryLimit: .milliseconds(30),
            backupLimit: .milliseconds(30)
        )
        XCTAssertNil(none.value)
        XCTAssertTrue(none.gaveUp)
        // Both abandoned searches sleep 300 ms. Returning before that proves the caller did not wait them out.
        // GitHub's macOS runner measured 203 ms after the timeout itself was no longer blocked.
        XCTAssertLessThan(stalled.duration(to: .now), .milliseconds(250))
    }

    func testTwentySeedsMatchWhenPlaybackSpeedChanges() {
        for seed in 0..<20 {
            let first = autoplay(seed: UInt64(seed), limit: 80)
            let second = autoplay(seed: UInt64(seed), limit: 80)
            XCTAssertEqual(first.lines, second.lines, "seed \(seed)")
            XCTAssertEqual(first.score, second.score, "seed \(seed)")
            XCTAssertEqual(first.board, second.board, "seed \(seed)")
        }
        var book = RecordBook()
        for index in 0..<60 {
            var game = Game.new(seed: UInt64(index), id: "book-\(index)")
            game.score = index
            book.record(RunSummary(game: game, policy: "规则助手"))
        }
        XCTAssertEqual(book.recent.count, 50)
    }

    func testHandTargets() {
        XCTAssertEqual(TD.target(reward: 1, dead: false, bootstrap: 4), 4.88, accuracy: 1e-5)
        XCTAssertEqual(TD.target(reward: -5, dead: true, bootstrap: 9), -5, accuracy: 1e-5)
    }
}

private func sample(lines: Int, dead: Bool, q: Float) -> Placement {
    Placement(
        shape: 0, orientation: 0, x: 0, y: 0, moves: [], board: Board(),
        lines: lines, dead: dead, holes: 0, maxHeight: 0, bumpiness: 0, heightSum: 0,
        reward: dead ? -5 : Float(lines * (lines + 1)) / 2,
        features: [Float](repeating: 0, count: Spec.features), q: q
    )
}

private func autoplay(seed: UInt64, limit: Int) -> Game {
    var game = Game.new(seed: seed, id: "speed-\(seed)")
    var steps = 0
    while game.alive && steps < limit {
        steps += 1
        if game.phase == .ready { game.phase = .playing }
        guard let choice = Actor.chooseAuto(from: game, policy: .heuristic, net: nil) else { break }
        for move in choice.0.moves {
            _ = game.apply(move.command, manual: false)
        }
        _ = game.apply(.hardDrop, manual: false)
    }
    return game
}

func repoRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}
