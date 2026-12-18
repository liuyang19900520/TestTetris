import Foundation
import StarAI
import StarCore

public struct Transition: Codable, Sendable, Equatable {
    public var features: [Float]
    public var target: Float

    public init(features: [Float], target: Float) {
        self.features = features
        self.target = target
    }
}

public struct Moments: Codable, Sendable, Equatable {
    public var m1: [Float]
    public var v1: [Float]
    public var mb1: [Float]
    public var vb1: [Float]
    public var m2: [Float]
    public var v2: [Float]
    public var mb2: [Float]
    public var vb2: [Float]

    public init(m1: [Float], v1: [Float], mb1: [Float], vb1: [Float], m2: [Float], v2: [Float], mb2: [Float], vb2: [Float]) {
        self.m1 = m1
        self.v1 = v1
        self.mb1 = mb1
        self.vb1 = vb1
        self.m2 = m2
        self.v2 = v2
        self.mb2 = mb2
        self.vb2 = vb2
    }

    public static func zeros() -> Moments {
        let hidden = Spec.hidden
        let wide = [Float](repeating: 0, count: hidden * Spec.features)
        let narrow = [Float](repeating: 0, count: hidden)
        return Moments(
            m1: wide, v1: wide, mb1: narrow, vb1: narrow,
            m2: narrow, v2: narrow, mb2: [0], vb2: [0]
        )
    }
}

public struct StudyState: Codable, Sendable, Equatable {
    public var online: ValueNet
    public var targetNet: ValueNet
    public var moments: Moments
    public var learningRate: Float
    public var adamStep: Int
    public var updates: Int
    public var batch: [Transition]
    public var nanRetries: Int
    public var failed: Bool

    public init(online: ValueNet, learningRate: Float) {
        self.online = online
        targetNet = online
        moments = .zeros()
        self.learningRate = learningRate
        adamStep = 0
        updates = 0
        batch = []
        nanRetries = 0
        failed = false
    }

    public static func fresh(seed: UInt64, learningRate: Float) -> StudyState {
        StudyState(online: ValueNet.xavier(seed: seed), learningRate: learningRate)
    }

    public func loss(_ samples: [Transition]) -> Float {
        StudyMath.meanLoss(net: online, samples: samples)
    }

    public mutating func learn() throws {
        try StudyMath.learn(&self)
    }
}

public enum StudyMath {
    public static let dailyRate: Float = 0.0001
    public static let batchSize = 64
    public static let targetPeriod = 250
    public static let clipNorm: Float = 5
    public static let warmupSteps = 100_000

    public static func epsilon(steps: Int) -> Double {
        if steps >= warmupSteps { return 0.02 }
        return 0.25 + (0.02 - 0.25) * Double(steps) / Double(warmupSteps)
    }

    public static func meanLoss(net: ValueNet, samples: [Transition]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var total: Float = 0
        for sample in samples {
            total += huber(net.forward(sample.features), sample.target)
        }
        return total / Float(samples.count)
    }

    public static func huber(_ prediction: Float, _ target: Float) -> Float {
        let gap = abs(prediction - target)
        return gap <= 1 ? 0.5 * gap * gap : gap - 0.5
    }

    public static func learn(_ study: inout StudyState) throws {
        let backup = study
        apply(&study)
        study.updates += 1
        if !study.online.isFiniteNet {
            study = backup
            study.learningRate /= 2
            study.nanRetries += 1
            if study.nanRetries > 1 {
                study.failed = true
                throw StudyError.nonFinite
            }
            apply(&study)
            study.updates += 1
            if !study.online.isFiniteNet {
                study.failed = true
                throw StudyError.nonFinite
            }
        } else {
            study.nanRetries = 0
        }
        if study.updates % targetPeriod == 0 { study.targetNet = study.online }
        study.batch.removeAll(keepingCapacity: true)
    }

    static func apply(_ study: inout StudyState) {
        var dw1 = [Float](repeating: 0, count: study.moments.m1.count)
        var db1 = [Float](repeating: 0, count: study.moments.mb1.count)
        var dw2 = [Float](repeating: 0, count: study.moments.m2.count)
        var db2 = Float(0)
        let count = Float(study.batch.count)
        let online = study.online
        for sample in study.batch {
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
        if norm > clipNorm {
            let clip = clipNorm / norm
            for index in dw1.indices { dw1[index] *= clip }
            for index in db1.indices { db1[index] *= clip }
            for index in dw2.indices { dw2[index] *= clip }
            db2 *= clip
        }
        study.adamStep += 1
        let step = study.adamStep
        let rate = study.learningRate
        adam(&study.online.w1, dw1, &study.moments.m1, &study.moments.v1, step: step, rate: rate)
        adam(&study.online.b1, db1, &study.moments.mb1, &study.moments.vb1, step: step, rate: rate)
        adam(&study.online.w2, dw2, &study.moments.m2, &study.moments.v2, step: step, rate: rate)
        adam(&study.online.b2, [db2], &study.moments.mb2, &study.moments.vb2, step: step, rate: rate)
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
            param[index] -= rate * (moment[index] / c1) / ((velocity[index] / c2).squareRoot() + eps)
        }
    }
}

public enum StudyError: Error, Equatable {
    case nonFinite
}

public enum LearnGate {
    public static func eligible(learning: Bool, auto: Bool, wish: Bool, fallback: Bool, exam: Bool, replay: Bool) -> Bool {
        learning && auto && !wish && !fallback && !exam && !replay
    }
}
