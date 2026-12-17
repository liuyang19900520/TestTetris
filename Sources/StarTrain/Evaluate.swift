import CryptoKit
import Foundation
import StarAI
import StarCore

struct Manifest: Codable {
    var sha256: String
    var eligible: Bool
    var trainingSteps: Int
    var selectedStep: Int
    var updates: Int
    var learningRate: Float
    var rulesSHA256: String
    var modelID: String
    var validation: [Trial]
    var report: String
    var quality: [String: Double]
}

enum Evaluator {
    static func export(checkpoint: URL, output: URL, commit: String) throws {
        let session = try Store.load(from: checkpoint, expectedCode: nil)
        if session.runSteps < 300_000 && session.steps < 300_000 {
            throw TrainError.message("导出拒绝不足 300000 步的检查点")
        }
        let steps = max(session.runSteps, session.steps)
        let modelID = "value-v1-\(steps)-\(session.bestStep)"
        let file = WeightFile(
            schema: 1,
            rulesSHA256: Catalog.shared.rulesSHA256,
            featureVersion: 1,
            architecture: [Spec.features, Spec.hidden, 1],
            w1: session.online.w1,
            b1: session.online.b1,
            w2: session.online.w2,
            b2: session.online.b2,
            trainingSteps: steps,
            updates: max(session.updates, 1),
            sourceCommit: commit,
            modelID: modelID
        )
        if let reason = file.validate() { throw TrainError.message(reason) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try WeightStore.encode(file)
        try data.write(to: output.appendingPathComponent("value-v1.json"), options: Data.WritingOptions.atomic)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let manifest = Manifest(
            sha256: digest,
            eligible: false,
            trainingSteps: steps,
            selectedStep: session.steps,
            updates: session.updates,
            learningRate: session.learningRate,
            rulesSHA256: session.rulesSHA256,
            modelID: modelID,
            validation: session.trials,
            report: "reports/evaluation.md",
            quality: [:]
        )
        let encoded = try JSONEncoder.pretty.encode(manifest)
        try encoded.write(to: output.appendingPathComponent("manifest.json"), options: Data.WritingOptions.atomic)
        print("exported \(modelID) \(digest.prefix(12))")
    }

    static func evaluate(model: URL, output: URL) throws -> Int {
        let data = try Data(contentsOf: model)
        let weights = try WeightStore.load(data)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let net = weights.net
        var runs: [String: [Run]] = [:]
        var summaries: [String: Summary] = [:]
        for policy in [Policy.random, .heuristic, .network] {
            var rows: [Run] = []
            var times: [Int] = []
            for seed in 2_000_000..<2_000_100 {
                var rng = SplitMix64(state: 7103 ^ UInt64(seed))
                let result = Player.episode(seed: UInt64(seed), policy: policy, net: net, maxPieces: 1_000, random: &rng)
                rows.append(Run(result))
                times.append(contentsOf: result.decisionMicros)
                if seed == 2_000_000 || seed % 25 == 0 {
                    print("eval \(policy.rawValue) \(seed)")
                    fflush(stdout)
                }
            }
            runs[policy.rawValue] = rows
            summaries[policy.rawValue] = Summary(rows: rows, times: times)
        }
        let wish = wishStudy(net: net)
        let oracle = oracleAudit(net: net)
        let networkMean = summaries["network"]!.meanLines
        let randomMean = summaries["random"]!.meanLines
        let heuristicMean = summaries["heuristic"]!.meanLines
        let floor = max(1, 1.5 * randomMean, 0.8 * heuristicMean)
        let eligible = networkMean >= floor && oracle.mismatches == 0 && oracle.verified >= 100
            && runs.values.allSatisfy { $0.allSatisfy { $0.illegal == 0 && $0.fallbacks == 0 && (1...1000).contains($0.pieces) } }
        let report = EvaluationReport(
            sha256: digest,
            modelID: weights.modelID,
            device: deviceLine(),
            date: ISO8601DateFormatter().string(from: Date()),
            toolchain: "Swift",
            runs: runs,
            summary: summaries,
            paired: paired(runs["network"]!, runs["heuristic"]!),
            wish: WishReport(
                verified: oracle.verified,
                mismatches: oracle.mismatches,
                samples: wish.samples,
                missing: wish.missing,
                immediateLinesWish: wish.immediateWish,
                immediateLinesDirect: wish.immediateDirect,
                followLinesWish: wish.followWish,
                followLinesDirect: wish.followDirect,
                earlyDeathWish: wish.deathWish,
                earlyDeathDirect: wish.deathDirect
            ),
            qualityFloor: floor,
            eligible: eligible
        )
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let encoded = try JSONEncoder.pretty.encode(report)
        try encoded.write(to: output.appendingPathComponent("evaluation.json"), options: Data.WritingOptions.atomic)
        try report.markdown(networkMean: networkMean, randomMean: randomMean, heuristicMean: heuristicMean)
            .write(to: output.appendingPathComponent("evaluation.md"), atomically: true, encoding: .utf8)
        try writeFixtures(net: net, to: output.appendingPathComponent("inference-v1.json"))
        let manifestURL = model.deletingLastPathComponent().appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            var manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
            manifest.sha256 = digest
            manifest.eligible = eligible
            manifest.quality = ["network": networkMean, "random": randomMean, "heuristic": heuristicMean, "floor": floor]
            let absolute = output.appendingPathComponent("evaluation.md").path
            let prefix = FileManager.default.currentDirectoryPath + "/"
            manifest.report = absolute.hasPrefix(prefix) ? String(absolute.dropFirst(prefix.count)) : "reports/evaluation.md"
            try JSONEncoder.pretty.encode(manifest).write(to: manifestURL, options: Data.WritingOptions.atomic)
        }
        print(String(format: "holdout network %.2f random %.2f heuristic %.2f floor %.2f eligible %@", networkMean, randomMean, heuristicMean, floor, eligible ? "yes" : "no"))
        return eligible ? 0 : 1
    }

    static func writeFixtures(net: ValueNet, to url: URL) throws {
        let rows = fixtureCases().map { item -> Fixture in
            let game = Game.fixture(piece: Catalog.shared.pieces[item.piece].id, preview: Catalog.shared.pieces[item.preview].id, rows: item.rows)
            let choice = Actor.chooseAuto(from: game, policy: .network, net: net)!.0
            return Fixture(
                rows: item.rows,
                piece: item.piece,
                preview: item.preview,
                lines: choice.lines,
                shape: choice.shape,
                x: choice.x,
                orientation: choice.orientation,
                q: choice.q
            )
        }
        try JSONEncoder.pretty.encode(rows).write(to: url, options: Data.WritingOptions.atomic)
    }

    static func fixtureCases() -> [(rows: [String: String], piece: Int, preview: Int)] {
        var cases: [(rows: [String: String], piece: Int, preview: Int)] = []
        cases.append(([:], 0, 0))
        cases.append((["15": "#........"], 1, 0))
        cases.append((["15": "#########"], 2, 1))
        cases.append((["14": "#.#.#.#.#", "15": "#########"], 3, 2))
        cases.append((["0": "........."], 4, 3))
        var rng = SplitMix64(state: 4242)
        while cases.count < 32 {
            var rows: [String: String] = [:]
            for y in 10..<16 {
                var text = ""
                for _ in 0..<9 { text.append(rng.next() % 3 == 0 ? "#" : ".") }
                if text.contains("#") { rows[String(y)] = text }
            }
            let piece = Int(rng.next() % UInt64(Catalog.shared.pieces.count))
            let preview = Int(rng.next() % UInt64(Catalog.shared.pieces.count))
            let board = board(from: rows)
            if Kinematics.canSpawn(piece: piece, board: board) {
                cases.append((rows, piece, preview))
            }
        }
        return cases
    }
}

private struct WishStudy {
    var samples = 0
    var missing = 0
    var immediateWish = 0
    var immediateDirect = 0
    var followWish = 0
    var followDirect = 0
    var deathWish = 0
    var deathDirect = 0
}

private func wishStudy(net: ValueNet) -> WishStudy {
    var study = WishStudy()
    for seed in 3_000_000..<3_000_100 {
        var game = Game.new(seed: UInt64(seed), id: "wish-\(seed)")
        var locks = 0
        while game.alive && locks < 20 {
            guard let (choice, _) = Actor.chooseAuto(from: game, policy: .heuristic, net: nil) else { break }
            if !Player.perform(&game, choice) { break }
            locks += 1
        }
        if locks < 20 || !game.alive {
            study.missing += 1
            continue
        }
        let snap = game
        let rngBefore = snap.rng.state
        var direct = snap
        guard let (directChoice, _) = Actor.chooseAuto(from: direct, policy: .heuristic, net: net) else {
            study.missing += 1
            continue
        }
        var wished = snap
        guard let (wishChoice, _) = Actor.chooseWish(from: wished, policy: .network, net: net) else {
            study.missing += 1
            continue
        }
        if direct.rng.state != rngBefore || wished.rng.state != rngBefore {
            study.missing += 1
            continue
        }
        study.samples += 1
        study.immediateDirect += directChoice.lines
        study.immediateWish += wishChoice.lines
        _ = Player.perform(&direct, directChoice)
        if wished.replaceActive(shape: wishChoice.shape) {
            _ = Player.perform(&wished, wishChoice)
        }
        let directFollow = follow(&direct, limit: 30)
        let wishFollow = follow(&wished, limit: 30)
        study.followDirect += directFollow.lines
        study.followWish += wishFollow.lines
        if directFollow.died { study.deathDirect += 1 }
        if wishFollow.died { study.deathWish += 1 }
    }
    return study
}

private func follow(_ game: inout Game, limit: Int) -> (lines: Int, died: Bool) {
    let start = game.lines
    var played = 0
    while game.alive && played < limit {
        guard let (choice, _) = Actor.chooseAuto(from: game, policy: .heuristic, net: nil) else { break }
        if !Player.perform(&game, choice) { break }
        played += 1
    }
    return (game.lines - start, !game.alive)
}

struct OracleResult { var verified: Int; var mismatches: Int }

func oracleAudit(net: ValueNet) -> OracleResult {
    var rng = SplitMix64(state: 9001)
    var verified = 0
    var mismatches = 0
    while verified < 120 {
        var board = Board()
        for y in 8..<16 {
            for x in 0..<9 where rng.next() % 4 == 0 { board.fill(x, y) }
        }
        for y in 0..<16 where board.rows[y] == Spec.fullRow { board.rows[y] = 0 }
        let preview = Int(rng.next() % UInt64(Catalog.shared.pieces.count))
        let engine = Search.wish(board: board, preview: preview)
        guard var chosen = Decide.wish(engine, score: net.score) else { continue }
        chosen.q = net.score(chosen)
        let other = OracleSearch.best(board: board, preview: preview, score: net.score)
        verified += 1
        if let other, oracleRank(other) > oracleRank(chosen) { mismatches += 1 }
    }
    return OracleResult(verified: verified, mismatches: mismatches)
}

private func oracleRank(_ placement: Placement) -> (Int, Int, Int, Int, Int, Int) {
    (placement.dead ? 0 : 1, placement.lines, Decide.scaled(placement.q), -placement.shape, -placement.holes, -placement.maxHeight)
}

enum OracleSearch {
    static func best(board: Board, preview: Int, score: (Placement) -> Float) -> Placement? {
        var options: [Placement] = []
        for piece in 0..<Catalog.shared.pieces.count {
            let start = spawn(piece)
            if !legal(start, board) { continue }
            var queue = [start]
            var seen: Set<Set<Cell>> = [start]
            var head = 0
            while head < queue.count {
                let pose = queue[head]
                head += 1
                let (lines, after) = drop(pose, board)
                let dead = !legal(spawn(preview), after)
                let stats = BoardStats.measure(after)
                let reward = Float(lines * (lines + 1)) / 2 - (dead ? 8 : 0)
                var placement = Placement(
                    shape: piece, orientation: 0, x: pose.map(\.x).min() ?? 0, y: pose.map(\.y).max() ?? 0,
                    moves: [], board: after, lines: lines, dead: dead, holes: stats.holeCount,
                    maxHeight: stats.maxHeight, bumpiness: stats.bumpiness, heightSum: stats.heightSum,
                    reward: reward, features: Features.encode(board: after, preview: preview), q: 0
                )
                placement.q = score(placement)
                options.append(placement)
                for name in ["left", "right", "cw", "ccw"] {
                    let moved = shift(pose, board, name)
                    if !seen.contains(moved) {
                        seen.insert(moved)
                        queue.append(moved)
                    }
                }
            }
        }
        return Decide.wish(options, score: { $0.q })
    }

    static func spawn(_ piece: Int) -> Set<Cell> {
        let kind = Catalog.shared.pieces[piece]
        let width = kind.widths[0]
        let dx = (8 - (width - 1)) / 2
        return Set(kind.orientations[0].map { Cell(x: $0.x + dx, y: $0.y) })
    }

    static func legal(_ cells: Set<Cell>, _ board: Board) -> Bool {
        for cell in cells {
            if cell.x < 0 || cell.x >= 9 || cell.y < 0 || cell.y >= 16 || board.occupied(cell.x, cell.y) { return false }
        }
        return true
    }

    static func shift(_ cells: Set<Cell>, _ dx: Int, _ dy: Int) -> Set<Cell> {
        Set(cells.map { Cell(x: $0.x + dx, y: $0.y + dy) })
    }

    static func shift(_ cells: Set<Cell>, _ board: Board, _ command: String) -> Set<Cell> {
        if command == "left" || command == "right" {
            let moved = shift(cells, command == "right" ? 1 : -1, 0)
            return legal(moved, board) ? moved : cells
        }
        let u = cells.map(\.x).min()!
        let v = cells.map(\.y).min()!
        let h = cells.map(\.y).max()! - v + 1
        let maxX = cells.map(\.x).max()!
        let rotated: Set<Cell> = Set(cells.map { cell in
            if command == "cw" {
                return Cell(x: u + h - 1 - (cell.y - v), y: v + (cell.x - u))
            }
            return Cell(x: u + (cell.y - v), y: v + maxX - cell.x)
        })
        for kick in [0, -1, 1, -2, 2] {
            let moved = shift(rotated, kick, 0)
            if legal(moved, board) { return moved }
        }
        return cells
    }

    static func drop(_ cells: Set<Cell>, _ board: Board) -> (Int, Board) {
        var pose = cells
        while legal(shift(pose, 0, 1), board) { pose = shift(pose, 0, 1) }
        var merged = board
        for cell in pose { merged.fill(cell.x, cell.y) }
        var kept: [UInt16] = []
        var lines = 0
        for row in merged.rows {
            if row == Spec.fullRow { lines += 1 } else { kept.append(row) }
        }
        var cleared = Board()
        let pad = 16 - kept.count
        for (offset, row) in kept.enumerated() { cleared.rows[pad + offset] = row }
        return (lines, cleared)
    }
}

struct Run: Codable {
    var seed: Int
    var lines: Int
    var pieces: Int
    var illegal: Int
    var fallbacks: Int
    var score: Int
    var truncated: Bool
    init(_ result: EpisodeResult) {
        seed = Int(result.seed)
        lines = result.lines
        pieces = result.pieces
        illegal = result.illegal
        fallbacks = result.fallbacks
        score = result.score
        truncated = result.truncated
    }
}

struct Summary: Codable {
    var meanLines: Double
    var medianLines: Double
    var p10: Double
    var p90: Double
    var truncation: Double
    var decisionMeanMs: Double
    var decisionP95Ms: Double
    init(rows: [Run], times: [Int]) {
        let lines = rows.map(\.lines).sorted()
        meanLines = Double(lines.reduce(0, +)) / Double(lines.count)
        medianLines = Double(lines[49] + lines[50]) / 2
        p10 = Double(lines[9])
        p90 = Double(lines[89])
        truncation = Double(rows.filter(\.truncated).count) / Double(rows.count)
        let sortedTimes = times.sorted()
        if sortedTimes.isEmpty {
            decisionMeanMs = 0
            decisionP95Ms = 0
        } else {
            decisionMeanMs = Double(sortedTimes.reduce(0, +)) / Double(sortedTimes.count) / 1000
            decisionP95Ms = Double(sortedTimes[min(sortedTimes.count - 1, Int(Double(sortedTimes.count - 1) * 0.95))]) / 1000
        }
    }
}

struct Pair: Codable { var mean: Double; var median: Double; var p10: Double; var p90: Double }

struct WishReport: Codable {
    var verified: Int
    var mismatches: Int
    var samples: Int
    var missing: Int
    var immediateLinesWish: Int
    var immediateLinesDirect: Int
    var followLinesWish: Int
    var followLinesDirect: Int
    var earlyDeathWish: Int
    var earlyDeathDirect: Int
}

struct EvaluationReport: Codable {
    var sha256: String
    var modelID: String
    var device: String
    var date: String
    var toolchain: String
    var runs: [String: [Run]]
    var summary: [String: Summary]
    var paired: Pair
    var wish: WishReport
    var qualityFloor: Double
    var eligible: Bool

    func markdown(networkMean: Double, randomMean: Double, heuristicMean: Double) -> String {
        """
        # 星格评测

        模型 \(modelID) 在本机实测，不是推测值。设备：\(device)。日期：\(date)。

        | 策略 | 平均消行 |
        |---|---|
        | 随机 | \(String(format: "%.2f", randomMean)) |
        | 规则助手 | \(String(format: "%.2f", heuristicMean)) |
        | 价值网络 | \(String(format: "%.2f", networkMean)) |

        门槛 \(String(format: "%.2f", qualityFloor))。资格：\(eligible ? "通过" : "未通过")。
        网络相对规则助手的平均配对差 \(String(format: "%.2f", paired.mean))。
        愿望穷举核对 \(wish.verified) 局，不一致 \(wish.mismatches)。愿望样本 \(wish.samples)，提前结束未取样 \(wish.missing)。
        真机时延、10 分钟主线程和 30 分钟内存未在此主机冒充为手机数据。
        """
    }
}

struct Fixture: Codable {
    var rows: [String: String]
    var piece: Int
    var preview: Int
    var lines: Int
    var shape: Int
    var x: Int
    var orientation: Int
    var q: Float
}

private func paired(_ network: [Run], _ heuristic: [Run]) -> Pair {
    let delta = zip(network, heuristic).map { Double($0.lines - $1.lines) }.sorted()
    let mean = delta.reduce(0, +) / Double(delta.count)
    return Pair(mean: mean, median: (delta[49] + delta[50]) / 2, p10: delta[9], p90: delta[89])
}

private func board(from rows: [String: String]) -> Board {
    var board = Board()
    for (key, text) in rows {
        let y = Int(key)!
        for (x, ch) in text.enumerated() where ch == "#" { board.fill(x, y) }
    }
    return board
}

private func deviceLine() -> String {
    let info = ProcessInfo.processInfo
    let version = info.operatingSystemVersion
    return "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) 开发机 Release 命令行，不是 iPhone"
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
