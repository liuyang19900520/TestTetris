import Foundation
import StarCore

public struct ValueNet: Sendable, Equatable, Codable {
    public var w1: [Float]
    public var b1: [Float]
    public var w2: [Float]
    public var b2: [Float]

    public init(w1: [Float], b1: [Float], w2: [Float], b2: [Float]) {
        self.w1 = w1
        self.b1 = b1
        self.w2 = w2
        self.b2 = b2
    }

    public static var zeros: ValueNet {
        ValueNet(
            w1: [Float](repeating: 0, count: Spec.hidden * Spec.features),
            b1: [Float](repeating: 0, count: Spec.hidden),
            w2: [Float](repeating: 0, count: Spec.hidden),
            b2: [Float](repeating: 0, count: 1)
        )
    }

    public static func xavier(seed: UInt64 = 7101) -> ValueNet {
        var rng = SplitMix64(state: seed)
        func draw(_ fanIn: Int, _ fanOut: Int) -> Float {
            let limit = (6.0 / Double(fanIn + fanOut)).squareRoot()
            return Float((rng.nextUnit() * 2 - 1) * limit)
        }
        return ValueNet(
            w1: (0..<(Spec.hidden * Spec.features)).map { _ in draw(Spec.features, Spec.hidden) },
            b1: [Float](repeating: 0, count: Spec.hidden),
            w2: (0..<Spec.hidden).map { _ in draw(Spec.hidden, 1) },
            b2: [Float](repeating: 0, count: 1)
        )
    }

    public var isFiniteNet: Bool {
        (w1 + b1 + w2 + b2).allSatisfy(\.isFinite)
    }

    public func forward(_ input: [Float]) -> Float {
        precondition(input.count == Spec.features)
        var hidden = [Float](repeating: 0, count: Spec.hidden)
        for neuron in 0..<Spec.hidden {
            var sum = b1[neuron]
            let row = neuron * Spec.features
            for column in 0..<Spec.features {
                sum += w1[row + column] * input[column]
            }
            hidden[neuron] = sum > 0 ? sum : 0
        }
        var output = b2[0]
        for neuron in 0..<Spec.hidden {
            output += w2[neuron] * hidden[neuron]
        }
        return output
    }

    public func score(_ placement: Placement) -> Float {
        let value = forward(placement.features)
        if placement.dead { return placement.reward }
        return placement.reward + Spec.gamma * value
    }
}

public struct WeightFile: Sendable, Codable, Equatable {
    public var schema: Int
    public var rulesSHA256: String
    public var featureVersion: Int
    public var architecture: [Int]
    public var w1: [Float]
    public var b1: [Float]
    public var w2: [Float]
    public var b2: [Float]
    public var trainingSteps: Int
    public var updates: Int
    public var sourceCommit: String
    public var modelID: String

    public init(schema: Int, rulesSHA256: String, featureVersion: Int, architecture: [Int], w1: [Float], b1: [Float], w2: [Float], b2: [Float], trainingSteps: Int, updates: Int, sourceCommit: String, modelID: String) {
        self.schema = schema
        self.rulesSHA256 = rulesSHA256
        self.featureVersion = featureVersion
        self.architecture = architecture
        self.w1 = w1
        self.b1 = b1
        self.w2 = w2
        self.b2 = b2
        self.trainingSteps = trainingSteps
        self.updates = updates
        self.sourceCommit = sourceCommit
        self.modelID = modelID
    }

    public var net: ValueNet { ValueNet(w1: w1, b1: b1, w2: w2, b2: b2) }

    public func validate() -> String? {
        if schema != 1 || featureVersion != 1 { return "版本不符" }
        if architecture != [Spec.features, Spec.hidden, 1] { return "维度错" }
        if rulesSHA256 != Catalog.shared.rulesSHA256 { return "规则不符" }
        if w1.count != Spec.hidden * Spec.features || b1.count != Spec.hidden || w2.count != Spec.hidden || b2.count != 1 {
            return "维度错"
        }
        if !net.isFiniteNet { return "非有限值" }
        if sourceCommit.count != 40 || modelID.isEmpty { return "缺少模型标识" }
        return nil
    }
}

public enum WeightStore {
    public static func load(_ data: Data) throws -> WeightFile {
        let file = try JSONDecoder().decode(WeightFile.self, from: data)
        if let reason = file.validate() { throw WeightError.invalid(reason) }
        return file
    }

    public static func encode(_ file: WeightFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(file)
    }
}

public enum WeightError: Error, Equatable {
    case invalid(String)
}

public enum TD {
    public static func target(reward: Float, dead: Bool, bootstrap: Float) -> Float {
        dead ? reward : reward + Spec.gamma * bootstrap
    }
}

public struct RankedSpot: Sendable, Equatable {
    public var name: String
    public var lines: Int
    public var q: Float
}

public struct Readout: Sendable, Equatable {
    public var policy: String
    public var fallback: String?
    public var candidates: Int
    public var lines: Int
    public var reward: Float
    public var value: Float
    public var q: Float
    public var reason: String
    public var top: [RankedSpot]
}

public enum Actor {
    public static func chooseAuto(from game: Game, policy: Policy, net: ValueNet?) -> (Placement, Readout)? {
        let found = Search.auto(
            board: game.board,
            piece: game.shape,
            orientation: game.orientation,
            x: game.x,
            y: game.y,
            preview: game.preview
        )
        return choose(found, mode: .auto, policy: policy, net: net)
    }

    public static func chooseWish(from game: Game, policy: Policy, net: ValueNet?) -> (Placement, Readout)? {
        let resolved: Policy = policy == .random ? .heuristic : policy
        let found = Search.wish(board: game.board, preview: game.preview)
        return choose(found, mode: .wish, policy: resolved, net: net)
    }

    private static func choose(_ found: [Placement], mode: Mode, policy: Policy, net: ValueNet?) -> (Placement, Readout)? {
        guard !found.isEmpty else { return nil }
        let scorer = scorer(policy: policy, net: net)
        let best: Placement?
        switch mode {
        case .auto: best = Decide.auto(found, score: scorer)
        case .wish: best = Decide.wish(found, score: scorer)
        }
        guard var choice = best else { return nil }
        choice.q = scorer(choice)
        let ranked = found.sorted { mode == .auto ? Decide.autoBetter($0, $1, score: scorer) : Decide.wishBetter($0, $1, score: scorer) }
        let top = ranked.prefix(3).map { RankedSpot(name: $0.shapeID, lines: $0.lines, q: scorer($0)) }
        let fallback = policy == .network && net == nil
        let reason: String
        if mode == .wish {
            reason = choice.dead ? "换块后仍难出生" : "优先能接住下一块，再比本次消行和估值"
        } else if fallback {
            reason = "网络不可用，改用规则助手"
        } else {
            reason = "模型从以前许多局里学会估计这个落点以后还能拿多少奖励"
        }
        let observation = Readout(
            policy: fallback ? Policy.heuristic.label : policy.label,
            fallback: fallback ? "规则助手" : nil,
            candidates: found.count,
            lines: choice.lines,
            reward: choice.reward,
            value: choice.dead ? 0 : (choice.q - choice.reward) / Spec.gamma,
            q: choice.q,
            reason: reason,
            top: top
        )
        return (choice, observation)
    }

    public static func scorer(policy: Policy, net: ValueNet?) -> (Placement) -> Float {
        switch policy {
        case .random, .heuristic:
            return Decide.heuristic
        case .network:
            guard let net else { return Decide.heuristic }
            return { net.score($0) }
        }
    }
}

public enum Mode { case auto, wish }

public enum Policy: String, Sendable, Codable {
    case random, heuristic, network

    public var label: String {
        switch self {
        case .random: return "随机"
        case .heuristic: return "规则助手"
        case .network: return "价值网络"
        }
    }
}
