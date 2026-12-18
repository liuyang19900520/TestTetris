import Foundation
import StarAI
import StarCore

public enum SeedBook {
    public static let quickBase: UInt64 = 6_100_000
    public static let quickCount = 8
    public static let quickCap = 200
    public static let standardBase: UInt64 = 6_200_000
    public static let standardCount = 32
    public static let standardCap = 500
    public static let acceptanceBase: UInt64 = 6_300_000
    public static let acceptanceCount = 100
    public static let acceptanceCap = 1_000
    public static let labBase: UInt64 = 7_000_000

    public static var quick: [UInt64] { range(quickBase, quickCount) }
    public static var standard: [UInt64] { range(standardBase, standardCount) }
    public static var acceptance: [UInt64] { range(acceptanceBase, acceptanceCount) }

    public static func overlaps() -> Bool {
        let sets = [Set(quick), Set(standard), Set(acceptance)]
        return !sets[0].isDisjoint(with: sets[1])
            || !sets[0].isDisjoint(with: sets[2])
            || !sets[1].isDisjoint(with: sets[2])
            || quick.contains(where: { $0 >= labBase })
            || standard.contains(where: { $0 >= 2_000_000 && $0 < 2_000_100 })
            || acceptance.contains(where: { $0 >= 2_000_000 && $0 < 2_000_100 })
            || acceptance.contains(where: { $0 >= 1_000_000 && $0 < 1_000_032 })
    }

    private static func range(_ base: UInt64, _ count: Int) -> [UInt64] {
        (0..<count).map { base + UInt64($0) }
    }
}

public struct ExamPoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(kind)-\(step)" }
    public var kind: String
    public var step: Int
    public var meanLines: Double
    public var medianLines: Double
    public var meanScore: Double
    public var meanPieces: Double
    public var wins: Int
    public var ties: Int
    public var losses: Int
    public var pairedDelta: Double
    public var illegal: Int
    public var fallbacks: Int
    public var intervalLow: Double?
    public var intervalHigh: Double?
    public var lines: [Int]

    public init(kind: String, step: Int, meanLines: Double, medianLines: Double, meanScore: Double, meanPieces: Double, wins: Int, ties: Int, losses: Int, pairedDelta: Double, illegal: Int, fallbacks: Int, intervalLow: Double?, intervalHigh: Double?, lines: [Int]) {
        self.kind = kind
        self.step = step
        self.meanLines = meanLines
        self.medianLines = medianLines
        self.meanScore = meanScore
        self.meanPieces = meanPieces
        self.wins = wins
        self.ties = ties
        self.losses = losses
        self.pairedDelta = pairedDelta
        self.illegal = illegal
        self.fallbacks = fallbacks
        self.intervalLow = intervalLow
        self.intervalHigh = intervalHigh
        self.lines = lines
    }
}

public enum Promotion {
    public static func qualifies(mean: Double, median: Double, illegal: Int, fallbacks: Int, bestMean: Double?, bestMedian: Double?) -> Bool {
        if illegal != 0 || fallbacks != 0 { return false }
        guard let bestMean, let bestMedian else { return false }
        return mean >= bestMean * 1.03 && mean >= bestMean + 1 && median >= bestMedian
    }
}

public enum Pairing {
    public static func interval(_ deltas: [Double]) -> (low: Double, high: Double, mean: Double)? {
        guard deltas.count >= 2 else { return nil }
        let n = Double(deltas.count)
        let mean = deltas.reduce(0, +) / n
        let variance = deltas.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)
        let margin = 1.96 * (variance / n).squareRoot()
        return (mean - margin, mean + margin, mean)
    }
}

public enum ExamPlay {
    public static func run(kind: String, step: Int, net: ValueNet, seeds: [UInt64], maxPieces: Int, baseline: ValueNet?) -> ExamPoint {
        var lines: [Int] = []
        var scores: [Int] = []
        var pieces: [Int] = []
        var illegal = 0
        var fallbacks = 0
        var wins = 0
        var ties = 0
        var losses = 0
        var deltas: [Double] = []
        for seed in seeds {
            let own = episode(seed: seed, net: net, maxPieces: maxPieces)
            lines.append(own.lines)
            scores.append(own.score)
            pieces.append(own.pieces)
            illegal += own.illegal
            fallbacks += own.fallbacks
            if let baseline {
                let other = episode(seed: seed, net: baseline, maxPieces: maxPieces)
                let delta = Double(own.lines - other.lines)
                deltas.append(delta)
                if own.lines > other.lines { wins += 1 }
                else if own.lines < other.lines { losses += 1 }
                else { ties += 1 }
                illegal += other.illegal
                fallbacks += other.fallbacks
            }
        }
        let count = Double(lines.count)
        let sorted = lines.sorted()
        let median = medianOf(sorted)
        let span = Pairing.interval(deltas)
        return ExamPoint(
            kind: kind,
            step: step,
            meanLines: count == 0 ? 0 : Double(lines.reduce(0, +)) / count,
            medianLines: median,
            meanScore: count == 0 ? 0 : Double(scores.reduce(0, +)) / count,
            meanPieces: count == 0 ? 0 : Double(pieces.reduce(0, +)) / count,
            wins: wins,
            ties: ties,
            losses: losses,
            pairedDelta: span?.mean ?? (deltas.isEmpty ? 0 : deltas.reduce(0, +) / Double(deltas.count)),
            illegal: illegal,
            fallbacks: fallbacks,
            intervalLow: span?.low,
            intervalHigh: span?.high,
            lines: lines
        )
    }

    public static func episode(seed: UInt64, net: ValueNet, maxPieces: Int) -> (lines: Int, score: Int, pieces: Int, illegal: Int, fallbacks: Int) {
        var game = Game.new(seed: seed, id: "exam-\(seed)")
        var illegal = 0
        var fallbacks = 0
        while game.alive && game.phase != .ended && game.pieces < maxPieces {
            guard let (choice, observation) = Actor.chooseAuto(from: game, policy: .network, net: net) else {
                illegal += 1
                break
            }
            if observation.fallback != nil { fallbacks += 1 }
            if !PlacementPlayer.perform(&game, choice) { illegal += 1 }
        }
        return (game.lines, game.score, game.pieces, illegal, fallbacks)
    }

    static func medianOf(_ sorted: [Int]) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 { return Double(sorted[mid - 1] + sorted[mid]) / 2 }
        return Double(sorted[mid])
    }
}

public enum PlacementPlayer {
    @discardableResult
    public static func perform(_ game: inout Game, _ placement: Placement) -> Bool {
        for move in placement.moves {
            let effect = game.apply(move.command, manual: false)
            if effect.invalid { return false }
        }
        let effect = game.apply(.hardDrop, manual: false)
        return effect.locked && game.board == placement.board
    }
}

public struct DuelFrame: Sendable, Equatable {
    public var leftLines: Int
    public var rightLines: Int
    public var leftScore: Int
    public var rightScore: Int
    public var leftHoles: Int
    public var rightHoles: Int
    public var leftHeight: Int
    public var rightHeight: Int
    public var leftPieces: Int
    public var rightPieces: Int
    public var firstDifference: Int?
    public var finished: Bool
}

public struct DuelMatch: Sendable {
    public var left: Game
    public var right: Game
    public var leftNet: ValueNet
    public var rightNet: ValueNet
    public var firstDifference: Int?
    public var steps: Int

    public init(seed: UInt64, leftNet: ValueNet, rightNet: ValueNet) {
        left = Game.new(seed: seed, id: "duel-l-\(seed)")
        right = Game.new(seed: seed, id: "duel-r-\(seed)")
        self.leftNet = leftNet
        self.rightNet = rightNet
        firstDifference = nil
        steps = 0
    }

    public mutating func step() -> DuelFrame {
        let leftKey = play(&left, leftNet)
        let rightKey = play(&right, rightNet)
        steps += 1
        if firstDifference == nil, leftKey != rightKey { firstDifference = steps }
        return frame
    }

    public var frame: DuelFrame {
        let leftStats = BoardStats.measure(left.board)
        let rightStats = BoardStats.measure(right.board)
        let done = (!left.alive || left.phase == .ended) && (!right.alive || right.phase == .ended)
        return DuelFrame(
            leftLines: left.lines, rightLines: right.lines,
            leftScore: left.score, rightScore: right.score,
            leftHoles: leftStats.holeCount, rightHoles: rightStats.holeCount,
            leftHeight: leftStats.maxHeight, rightHeight: rightStats.maxHeight,
            leftPieces: left.pieces, rightPieces: right.pieces,
            firstDifference: firstDifference, finished: done
        )
    }

    private func play(_ game: inout Game, _ net: ValueNet) -> String {
        guard game.alive, game.phase != .ended else { return "end" }
        guard let (choice, _) = Actor.chooseAuto(from: game, policy: .network, net: net) else { return "none" }
        let key = choice.moves.map(\.command.rawValue).joined(separator: ",") + ",drop"
        if !PlacementPlayer.perform(&game, choice) { return "illegal" }
        return key
    }
}

public enum ManifestHistory {
    public struct Point: Sendable, Equatable {
        public var step: Int
        public var mean: Double
        public var median: Double
    }

    public static func validation(from data: Data) -> [Point] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["validation"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let step = row["step"] as? Int,
                  let mean = row["meanLines"] as? Double else { return nil }
            return Point(step: step, mean: mean, median: row["medianLines"] as? Double ?? mean)
        }
    }

    public static func networkMean(from data: Data) -> Double? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let quality = object["quality"] as? [String: Any] else { return nil }
        return quality["network"] as? Double
    }
}
