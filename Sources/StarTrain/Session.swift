import Foundation
import StarAI
import StarCore
import StarLearning

struct Sample: Codable, Sendable {
    var features: [Float]
    var target: Float
}

struct Trial: Codable, Sendable {
    var step: Int
    var meanLines: Double
    var medianLines: Double
}

public struct EpisodeResult: Sendable, Equatable {
    public var seed: UInt64
    public var score: Int
    public var lines: Int
    public var pieces: Int
    public var truncated: Bool
    public var illegal: Int
    public var fallbacks: Int
    public var decisionMicros: [Int]
}

enum Player {
    @discardableResult
    static func perform(_ game: inout Game, _ placement: Placement) -> Bool {
        for move in placement.moves {
            let effect = game.apply(move.command, manual: false)
            if effect.invalid { return false }
        }
        let effect = game.apply(.hardDrop, manual: false)
        return effect.locked && game.board == placement.board
    }

    static func episode(
        seed: UInt64,
        policy: Policy,
        net: ValueNet?,
        maxPieces: Int,
        random: inout SplitMix64
    ) -> EpisodeResult {
        var game = Game.new(seed: seed, id: "ep-\(seed)")
        var micros: [Int] = []
        var illegal = 0
        var fallbacks = 0
        while game.alive && game.phase != .ended && game.pieces < maxPieces {
            let clock = ContinuousClock()
            let started = clock.now
            if policy == .random {
                let found = Search.auto(
                    board: game.board, piece: game.shape, orientation: game.orientation,
                    x: game.x, y: game.y, preview: game.preview
                )
                let safe = found.contains(where: { !$0.dead }) ? found.filter { !$0.dead } : found
                if safe.isEmpty { illegal += 1; break }
                let pick = safe[Int(random.next() % UInt64(safe.count))]
                if !perform(&game, pick) { illegal += 1 }
            } else {
                guard let (choice, observation) = Actor.chooseAuto(from: game, policy: policy, net: net) else {
                    illegal += 1
                    break
                }
                if observation.fallback != nil { fallbacks += 1 }
                if !perform(&game, choice) { illegal += 1 }
            }
            let parts = started.duration(to: clock.now).components
            micros.append(Int(parts.seconds) * 1_000_000 + Int(parts.attoseconds / 1_000_000_000_000))
        }
        return EpisodeResult(
            seed: seed,
            score: game.score,
            lines: game.lines,
            pieces: max(game.pieces, 0),
            truncated: game.alive && game.pieces >= maxPieces,
            illegal: illegal,
            fallbacks: fallbacks,
            decisionMicros: micros
        )
    }
}

struct Session: Codable {
    var schema = 1
    var rulesSHA256 = Catalog.shared.rulesSHA256
    var featureVersion = 1
    var steps = 0
    var updates = 0
    var learningRate: Float = 0.001
    var online = ValueNet.xavier(seed: 7101)
    var target = ValueNet.xavier(seed: 7101)
    var m1: [Float]
    var v1: [Float]
    var mb1: [Float]
    var vb1: [Float]
    var m2: [Float]
    var v2: [Float]
    var mb2: [Float]
    var vb2: [Float]
    var adamStep = 0
    var batch: [Sample] = []
    var prev: [Float]?
    var game: Game?
    var nextSeed = 1
    var explore = SplitMix64(state: 7102)
    var trials: [Trial] = []
    var bestStep = -1
    var bestUpdates = 0
    var bestMean = -Double.greatestFiniteMagnitude
    var bestMedian = -Double.greatestFiniteMagnitude
    var bestOnline = ValueNet.zeros
    var nanRetries = 0
    var failed = false
    var runSteps = 0
    var codeVersion: String
    var validationInterval = 25_000
    var pieceCap = 2_000
    var warmupSteps = 100_000

    init(codeVersion: String) {
        let zeros1 = [Float](repeating: 0, count: Spec.hidden * Spec.features)
        let zerosB = [Float](repeating: 0, count: Spec.hidden)
        let zeros2 = [Float](repeating: 0, count: Spec.hidden)
        m1 = zeros1; v1 = zeros1; mb1 = zerosB; vb1 = zerosB
        m2 = zeros2; v2 = zeros2; mb2 = [0]; vb2 = [0]
        online = ValueNet.xavier(seed: 7101)
        target = online
        bestOnline = online
        self.codeVersion = codeVersion
    }

    mutating func train(until targetSteps: Int) throws {
        if steps > targetSteps { throw TrainError.message("检查点步数 \(steps) 大于目标 \(targetSteps)") }
        while steps < targetSteps && nextSeed <= 999_999 && !failed {
            if game == nil {
                game = Game.new(seed: UInt64(nextSeed), id: "train-\(nextSeed)")
                nextSeed += 1
                prev = nil
            }
            guard var current = game else { break }
            let found = Search.auto(
                board: current.board, piece: current.shape, orientation: current.orientation,
                x: current.x, y: current.y, preview: current.preview
            )
            let safe = found.contains(where: { !$0.dead }) ? found.filter { !$0.dead } : found
            guard let greedy = Decide.auto(safe, score: online.score) else {
                game = nil
                prev = nil
                break
            }
            let teaching = steps < warmupSteps
            let labeled = teaching ? (Decide.auto(safe, score: Decide.heuristic) ?? greedy) : greedy
            if let prev {
                let bootstrap = labeled.dead ? 0 : self.target.forward(labeled.features)
                batch.append(Sample(features: prev, target: TD.target(reward: labeled.reward, dead: labeled.dead, bootstrap: bootstrap)))
                if batch.count >= 64 { try learn() }
            }
            let picked: Placement
            if teaching {
                picked = labeled
            } else if explore.nextUnit() < Self.epsilon(steps: steps) {
                picked = safe[Int(explore.next() % UInt64(safe.count))]
            } else {
                picked = greedy
            }
            let matched = Player.perform(&current, picked)
            if !matched { throw TrainError.message("训练落子无法重放") }
            steps += 1
            runSteps = steps
            if picked.dead || !current.alive || current.pieces >= pieceCap {
                prev = nil
                game = nil
            } else {
                prev = picked.features
                game = current
            }
            if validationInterval > 0, steps.isMultiple(of: validationInterval) {
                validate()
            }
            if steps % 5_000 == 0 {
                print("steps \(steps) updates \(updates) seeds \(nextSeed)")
                fflush(stdout)
            }
        }
        if !batch.isEmpty { try learn() }
    }

    func probeDelta() -> (Float, Float) {
        let probe = Features.encode(board: Board(), preview: 0)
        return (0, online.forward(probe))
    }

    mutating func validate() {
        var lines: [Int] = []
        let net = online
        for offset in 0..<32 {
            var rng = SplitMix64(state: 0)
            let result = Player.episode(
                seed: UInt64(1_000_000 + offset),
                policy: .network,
                net: net,
                maxPieces: 500,
                random: &rng
            )
            lines.append(result.lines)
        }
        let mean = Double(lines.reduce(0, +)) / Double(lines.count)
        let sorted = lines.sorted()
        let median = Double(sorted[15] + sorted[16]) / 2
        trials.append(Trial(step: steps, meanLines: mean, medianLines: median))
        if mean > bestMean || (mean == bestMean && median > bestMedian) {
            bestMean = mean
            bestMedian = median
            bestStep = steps
            bestUpdates = updates
            bestOnline = online
        }
        print(String(format: "validation step %d mean %.2f median %.2f", steps, mean, median))
        fflush(stdout)
    }

    static func epsilon(steps: Int) -> Double { StudyMath.epsilon(steps: steps) }

    func loss(_ samples: [Sample]) -> Float {
        StudyMath.meanLoss(net: online, samples: samples.map { Transition(features: $0.features, target: $0.target) })
    }

    mutating func learn() throws {
        var study = StudyState(online: online, learningRate: learningRate)
        study.targetNet = target
        study.moments = Moments(m1: m1, v1: v1, mb1: mb1, vb1: vb1, m2: m2, v2: v2, mb2: mb2, vb2: vb2)
        study.adamStep = adamStep
        study.updates = updates
        study.batch = batch.map { Transition(features: $0.features, target: $0.target) }
        study.nanRetries = nanRetries
        study.failed = failed
        do {
            try study.learn()
        } catch {
            failed = true
            throw TrainError.message("出现非有限权重")
        }
        online = study.online
        target = study.targetNet
        m1 = study.moments.m1
        v1 = study.moments.v1
        mb1 = study.moments.mb1
        vb1 = study.moments.vb1
        m2 = study.moments.m2
        v2 = study.moments.v2
        mb2 = study.moments.mb2
        vb2 = study.moments.vb2
        adamStep = study.adamStep
        updates = study.updates
        batch = study.batch.map { Sample(features: $0.features, target: $0.target) }
        nanRetries = study.nanRetries
        failed = study.failed
        learningRate = study.learningRate
    }
}

enum TrainError: Error, CustomStringConvertible {
    case message(String)
    var description: String { switch self { case .message(let text): return text } }
}

enum Store {
    static func save(_ session: Session, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(session)
        try data.write(to: directory.appendingPathComponent("checkpoint.plist"), options: Data.WritingOptions.atomic)
    }

    static func load(from directory: URL, expectedCode: String?) throws -> Session {
        let url = directory.appendingPathComponent("checkpoint.plist")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TrainError.message("找不到续训检查点 \(directory.path)")
        }
        let session = try PropertyListDecoder().decode(Session.self, from: Data(contentsOf: url))
        if session.schema != 1 || session.featureVersion != 1 || session.rulesSHA256 != Catalog.shared.rulesSHA256 {
            throw TrainError.message("检查点与当前规则或版本不一致")
        }
        if let expectedCode, session.codeVersion != expectedCode {
            throw TrainError.message("检查点源码版本不一致，拒绝当成续训")
        }
        return session
    }

    static func rotateLatest(_ session: Session, output: URL) throws {
        let latest = output.appendingPathComponent("latest")
        let previous = output.appendingPathComponent("previous")
        if FileManager.default.fileExists(atPath: latest.path) {
            if FileManager.default.fileExists(atPath: previous.path) {
                try FileManager.default.removeItem(at: previous)
            }
            try FileManager.default.copyItem(at: latest, to: previous)
        }
        try save(session, to: latest)
    }
}
