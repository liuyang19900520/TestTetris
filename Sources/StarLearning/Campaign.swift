import Foundation
import StarAI
import StarCore

public struct Campaign: Codable, Sendable, Equatable {
    public var schema = 1
    public var rulesSHA256 = Catalog.shared.rulesSHA256
    public var learningEnabled = true
    public var bundled: ValueNet
    public var bundledID: String
    public var baselineMean: Double
    public var active: ValueNet
    public var activeID: String
    public var study: StudyState
    public var best: ValueNet
    public var bestID: String
    public var bestMean: Double?
    public var bestMedian: Double?
    public var pendingFeatures: [Float]?
    public var qualifiedSteps = 0
    public var episodes = 0
    public var samples = 0
    public var recentLines: [Int] = []
    public var points: [ExamPoint] = []
    public var staged: ValueNet?
    public var stagedID: String?
    public var notice: String?
    public var acceptance: ExamPoint?

    public init(bundled: ValueNet, bundledID: String, baselineMean: Double) {
        self.bundled = bundled
        self.bundledID = bundledID
        self.baselineMean = baselineMean
        active = bundled
        activeID = bundledID
        study = StudyState(online: bundled, learningRate: StudyMath.dailyRate)
        best = bundled
        bestID = bundledID
    }

    public var recentMean: Double {
        guard !recentLines.isEmpty else { return 0 }
        return Double(recentLines.reduce(0, +)) / Double(recentLines.count)
    }

    public var batchProgress: Int { study.batch.count }
    public var untilQuick: Int { SeedBook.quickCount == 0 ? 0 : 512 - (qualifiedSteps % 512) }
    public var untilStandard: Int { 5_000 - (qualifiedSteps % 5_000) }

    public mutating func modelForNewGame() -> (ValueNet, String) {
        if let staged, let stagedID {
            active = staged
            activeID = stagedID
            self.staged = nil
            self.stagedID = nil
            notice = "新模型从本局开始出战"
        }
        return (active, activeID)
    }

    public mutating func breakChain() {
        pendingFeatures = nil
    }

    public mutating func observe(features: [Float], reward: Float, dead: Bool, eligible: Bool) throws {
        guard eligible else {
            breakChain()
            return
        }
        if let previous = pendingFeatures {
            let bootstrap: Float = dead ? 0 : study.targetNet.forward(features)
            let target = TD.target(reward: reward, dead: dead, bootstrap: bootstrap)
            study.batch.append(Transition(features: previous, target: target))
            samples += 1
            if study.batch.count >= StudyMath.batchSize {
                let before = study.online
                try study.learn()
                if study.online == before { notice = "这次更新没有改变权重" }
            }
        }
        qualifiedSteps += 1
        pendingFeatures = dead ? nil : features
        if !study.online.isFiniteNet {
            study = StudyState(online: bundled, learningRate: StudyMath.dailyRate)
            notice = "学习权重损坏，已回到内置模型"
        }
    }

    public mutating func noteEpisode(lines: Int) {
        episodes += 1
        recentLines.append(lines)
        if recentLines.count > 20 { recentLines.removeFirst(recentLines.count - 20) }
        pendingFeatures = nil
    }

    public mutating func record(_ point: ExamPoint, challenger: ValueNet, challengerID: String) -> Bool {
        points.append(point)
        guard point.kind == "standard" else { return false }
        if bestMean == nil {
            if challengerID == bestID {
                bestMean = point.meanLines
                bestMedian = point.medianLines
                notice = "已记下当前最佳模型的标准考试，作为以后的对照"
                return false
            }
            notice = "还没有最佳模型的标准考试，暂不更换历史最佳"
            return false
        }
        let ok = Promotion.qualifies(
            mean: point.meanLines,
            median: point.medianLines,
            illegal: point.illegal,
            fallbacks: point.fallbacks,
            bestMean: bestMean,
            bestMedian: bestMedian
        )
        if ok {
            best = challenger
            bestID = challengerID
            bestMean = point.meanLines
            bestMedian = point.medianLines
            staged = challenger
            stagedID = challengerID
            notice = "标准考试通过，下一局改用新模型"
            return true
        }
        notice = "标准考试没有超过历史最佳，出战模型不变"
        return false
    }
}

public struct LabArchive: Codable, Sendable, Equatable {
    public var schema = 1
    public var study: StudyState
    public var steps = 0
    public var episodes = 0
    public var seed = SeedBook.labBase
    public var explore = SplitMix64(state: 8101)
    public var game: Game?
    public var pending: [Float]?
    public var samples = 0
    public var points: [ExamPoint] = []
    public var best: ValueNet
    public var bestMean: Double?
    public var bestMedian: Double?
    public var notice = "从随机权重开始"

    public init() {
        let study = StudyState.fresh(seed: 8101, learningRate: StudyMath.dailyRate)
        self.study = study
        best = study.online
    }

    public var teaching: Bool { steps < StudyMath.warmupSteps }
    public var phase: String { teaching ? "规则助手正在教学" : "学习模型自己探索" }

    public mutating func reset() {
        self = LabArchive()
    }

    public mutating func step() throws {
        if game == nil || game?.alive == false || game?.phase == .ended {
            game = Game.new(seed: seed, id: "lab-\(seed)")
            seed += 1
            pending = nil
            episodes += 1
        }
        guard var current = game else { return }
        let found = Search.auto(
            board: current.board, piece: current.shape, orientation: current.orientation,
            x: current.x, y: current.y, preview: current.preview
        )
        let safe = found.contains(where: { !$0.dead }) ? found.filter { !$0.dead } : found
        guard let greedy = Decide.auto(safe, score: study.online.score) else {
            game = nil
            pending = nil
            return
        }
        let labeled = teaching ? (Decide.auto(safe, score: Decide.heuristic) ?? greedy) : greedy
        if let pending {
            let bootstrap = labeled.dead ? 0 : study.targetNet.forward(labeled.features)
            study.batch.append(Transition(features: pending, target: TD.target(reward: labeled.reward, dead: labeled.dead, bootstrap: bootstrap)))
            samples += 1
            if study.batch.count >= StudyMath.batchSize { try study.learn() }
        }
        let picked: Placement
        if teaching {
            picked = labeled
        } else if explore.nextUnit() < StudyMath.epsilon(steps: steps) {
            picked = safe[Int(explore.next() % UInt64(safe.count))]
        } else {
            picked = greedy
        }
        if !PlacementPlayer.perform(&current, picked) {
            game = nil
            pending = nil
            return
        }
        steps += 1
        if picked.dead || !current.alive || current.pieces >= 2_000 {
            pending = nil
            game = nil
        } else {
            pending = picked.features
            game = current
        }
        notice = phase
    }

    public mutating func record(_ point: ExamPoint) {
        points.append(point)
        guard point.kind == "standard" || point.kind == "acceptance" else { return }
        if bestMean == nil {
            bestMean = point.meanLines
            bestMedian = point.medianLines
            best = study.online
            notice = "已记下从零模型的第一次标准考试"
            return
        }
        let ok = Promotion.qualifies(
            mean: point.meanLines, median: point.medianLines,
            illegal: point.illegal, fallbacks: point.fallbacks,
            bestMean: bestMean, bestMedian: bestMedian
        )
        if ok {
            best = study.online
            bestMean = point.meanLines
            bestMedian = point.medianLines
            notice = "从零模型通过标准考试，已更新实验最佳"
        } else {
            notice = "从零模型没有超过实验最佳，最佳权重不变"
        }
    }
}

public enum ArchiveCheck {
    public static func campaign(_ campaign: Campaign, bundled: ValueNet, bundledID: String, baselineMean: Double) -> (Campaign, String?) {
        let finite = campaign.bundled.isFiniteNet && campaign.active.isFiniteNet && campaign.study.online.isFiniteNet && campaign.study.targetNet.isFiniteNet && campaign.best.isFiniteNet
        if campaign.schema != 1 || campaign.rulesSHA256 != Catalog.shared.rulesSHA256 || !finite {
            var fresh = Campaign(bundled: bundled, bundledID: bundledID, baselineMean: baselineMean)
            fresh.notice = "学习存档损坏或版本不符，已回到内置模型"
            return (fresh, fresh.notice)
        }
        return (campaign, nil)
    }

    public static func lab(_ lab: LabArchive) -> (LabArchive, String?) {
        if lab.schema != 1 || !lab.study.online.isFiniteNet || !lab.study.targetNet.isFiniteNet || !lab.best.isFiniteNet {
            var fresh = LabArchive()
            fresh.notice = "实验存档损坏，已重新从随机权重开始"
            return (fresh, fresh.notice)
        }
        return (lab, nil)
    }
}

public struct CurvePoint: Sendable, Equatable {
    public var step: Int
    public var current: Double
    public var best: Double

    public init(step: Int, current: Double, best: Double) {
        self.step = step
        self.current = current
        self.best = best
    }
}

public enum GrowthCurve {
    public static func series(points: [ExamPoint], baseline: Double) -> (samples: [CurvePoint], baseline: Double) {
        var best = baseline
        var samples: [CurvePoint] = []
        for point in points.sorted(by: { $0.step < $1.step }) {
            if point.kind == "standard", point.meanLines > best { best = point.meanLines }
            samples.append(CurvePoint(step: point.step, current: point.meanLines, best: best))
        }
        return (samples, baseline)
    }
}
