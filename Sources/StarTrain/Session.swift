import Foundation
import StarAI
import StarCore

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

    static func epsilon(steps: Int) -> Double {
        if steps >= 100_000 { return 0.02 }
        return 0.25 + (0.02 - 0.25) * Double(steps) / 100_000
    }

    func loss(_ samples: [Sample]) -> Float {
        var total: Float = 0
        for sample in samples {
            let prediction = online.forward(sample.features)
            let gap = abs(prediction - sample.target)
            total += gap <= 1 ? 0.5 * gap * gap : gap - 0.5
        }
        return total / Float(samples.count)
    }

    mutating func learn() throws {
        let backup = self
        applyUpdate()
        updates += 1
        if !online.isFiniteNet {
            self = backup
            learningRate /= 2
            nanRetries += 1
            if nanRetries > 1 { failed = true; throw TrainError.message("出现非有限权重") }
            applyUpdate()
            updates += 1
            if !online.isFiniteNet { failed = true; throw TrainError.message("学习率减半后仍非有限") }
        } else {
            nanRetries = 0
        }
        if updates % 250 == 0 { target = online }
        batch.removeAll(keepingCapacity: true)
    }

    mutating func applyUpdate() {
        var dw1 = [Float](repeating: 0, count: m1.count)
        var db1 = [Float](repeating: 0, count: mb1.count)
        var dw2 = [Float](repeating: 0, count: m2.count)
        var db2 = Float(0)
        let count = Float(batch.count)
        for sample in batch {
            var pre = [Float](repeating: 0, count: Spec.hidden)
            var hidden = [Float](repeating: 0, count: Spec.hidden)
            let input = sample.features
            for neuron in 0..<Spec.hidden {
                var sum = online.b1[neuron]
                let row = neuron * Spec.features
                for column in 0..<Spec.features { sum += online.w1[row + column] * input[column] }
                pre[neuron] = sum
                hidden[neuron] = sum > 0 ? sum : 0
            }
            var prediction = online.b2[0]
            for neuron in 0..<Spec.hidden { prediction += online.w2[neuron] * hidden[neuron] }
            let error = prediction - sample.target
            let dy: Float = abs(error) <= 1 ? error : (error > 0 ? 1 : -1)
            db2 += dy
            for neuron in 0..<Spec.hidden {
                dw2[neuron] += dy * hidden[neuron]
                let downstream = dy * online.w2[neuron]
                let dz: Float = pre[neuron] > 0 ? downstream : 0
                db1[neuron] += dz
                let row = neuron * Spec.features
                if dz != 0 {
                    for column in 0..<Spec.features { dw1[row + column] += dz * input[column] }
                }
            }
        }
        let scale = 1 / count
        for index in dw1.indices { dw1[index] *= scale }
        for index in db1.indices { db1[index] *= scale }
        for index in dw2.indices { dw2[index] *= scale }
        db2 *= scale
        var norm: Float = db2 * db2
        for value in dw1 { norm += value * value }
        for value in db1 { norm += value * value }
        for value in dw2 { norm += value * value }
        norm = norm.squareRoot()
        if norm > 5 {
            let clip = 5 / norm
            for index in dw1.indices { dw1[index] *= clip }
            for index in db1.indices { db1[index] *= clip }
            for index in dw2.indices { dw2[index] *= clip }
            db2 *= clip
        }
        adamStep += 1
        var w1 = online.w1
        var b1 = online.b1
        var w2 = online.w2
        var b2 = online.b2
        var moment1 = m1
        var velocity1 = v1
        var momentB1 = mb1
        var velocityB1 = vb1
        var moment2 = m2
        var velocity2 = v2
        var momentB2 = mb2
        var velocityB2 = vb2
        let step = adamStep
        let rate = learningRate
        Self.adam(&w1, dw1, &moment1, &velocity1, step: step, rate: rate)
        Self.adam(&b1, db1, &momentB1, &velocityB1, step: step, rate: rate)
        Self.adam(&w2, dw2, &moment2, &velocity2, step: step, rate: rate)
        Self.adam(&b2, [db2], &momentB2, &velocityB2, step: step, rate: rate)
        online.w1 = w1
        online.b1 = b1
        online.w2 = w2
        online.b2 = b2
        m1 = moment1
        v1 = velocity1
        mb1 = momentB1
        vb1 = velocityB1
        m2 = moment2
        v2 = velocity2
        mb2 = momentB2
        vb2 = velocityB2
    }

    static func adam(_ param: inout [Float], _ grad: [Float], _ moment: inout [Float], _ velocity: inout [Float], step: Int, rate: Float) {
        let b1: Float = 0.9
        let b2: Float = 0.999
        let eps: Float = 1e-8
        let t = Float(step)
        let c1 = 1 - pow(b1, t)
        let c2 = 1 - pow(b2, t)
        for index in param.indices {
            moment[index] = b1 * moment[index] + (1 - b1) * grad[index]
            velocity[index] = b2 * velocity[index] + (1 - b2) * grad[index] * grad[index]
            let correctedM = moment[index] / c1
            let correctedV = velocity[index] / c2
            param[index] -= rate * correctedM / (correctedV.squareRoot() + eps)
        }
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
