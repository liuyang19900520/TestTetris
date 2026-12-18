import XCTest
import StarAI
import StarCore
@testable import StarLearning

final class LearningTests: XCTestCase {
    func testAutoLockBuildsARealSample() throws {
        var campaign = Campaign(bundled: ValueNet.zeros, bundledID: "built-in", baselineMean: 1)
        let first = features(0.1)
        let second = features(0.4)
        try campaign.observe(features: first, reward: 0, dead: false, eligible: true)
        XCTAssertEqual(campaign.samples, 0)
        XCTAssertEqual(campaign.qualifiedSteps, 1)
        let bootstrap = campaign.study.targetNet.forward(second)
        try campaign.observe(features: second, reward: 1, dead: false, eligible: true)
        XCTAssertEqual(campaign.samples, 1)
        XCTAssertEqual(campaign.study.batch[0].features, first)
        XCTAssertEqual(campaign.study.batch[0].target, TD.target(reward: 1, dead: false, bootstrap: bootstrap))
    }

    func testUpdateChangesPrediction() throws {
        var study = StudyState(online: ValueNet.zeros, learningRate: 0.05)
        study.online.b1 = [Float](repeating: 0.2, count: Spec.hidden)
        study.targetNet = study.online
        let input = features(0.25)
        let before = study.online.forward(input)
        study.batch = [Transition(features: input, target: 1.5)]
        try study.learn()
        XCTAssertNotEqual(study.online.forward(input), before)
        XCTAssertEqual(study.updates, 1)
    }

    func testWeightsChangeALegalChoice() {
        let rewardOnly = ValueNet.zeros
        var shaped = ValueNet.zeros
        shaped.w1[9] = 40
        shaped.w2[0] = 40
        var differed = false
        for seed in 0..<40 {
            let game = Game.new(seed: UInt64(seed), id: "choice")
            let left = Actor.chooseAuto(from: game, policy: .network, net: rewardOnly)?.0
            let right = Actor.chooseAuto(from: game, policy: .network, net: shaped)?.0
            if left?.board != right?.board || left?.x != right?.x || left?.orientation != right?.orientation {
                differed = true
                break
            }
        }
        XCTAssertTrue(differed)
    }

    func testLearningOffKeepsWeights() throws {
        var campaign = Campaign(bundled: ValueNet.zeros, bundledID: "built-in", baselineMean: 1)
        let before = campaign.study.online
        try campaign.observe(features: features(0.2), reward: 1, dead: false, eligible: false)
        try campaign.observe(features: features(0.3), reward: 1, dead: false, eligible: false)
        XCTAssertEqual(campaign.study.online, before)
        XCTAssertEqual(campaign.samples, 0)
        XCTAssertEqual(campaign.qualifiedSteps, 0)
    }

    func testResumeMatchesContinuedTraining() throws {
        var campaign = Campaign(bundled: ValueNet.xavier(seed: 4), bundledID: "built-in", baselineMean: 2)
        try campaign.observe(features: features(0.2), reward: 0, dead: false, eligible: true)
        try campaign.observe(features: features(0.5), reward: 0.4, dead: false, eligible: true)
        let data = try JSONEncoder().encode(campaign)
        var resumed = try JSONDecoder().decode(Campaign.self, from: data)
        XCTAssertEqual(resumed.study.online, campaign.study.online)
        try resumed.observe(features: features(0.8), reward: 0.2, dead: true, eligible: true)
        try campaign.observe(features: features(0.8), reward: 0.2, dead: true, eligible: true)
        XCTAssertEqual(resumed.samples, campaign.samples)
        XCTAssertEqual(resumed.study.batch, campaign.study.batch)
        XCTAssertEqual(resumed.study.online, campaign.study.online)
    }

    func testRegressionDoesNotReplaceTheBest() {
        var campaign = Campaign(bundled: ValueNet.zeros, bundledID: "built-in", baselineMean: 20)
        let bar = point(kind: "standard", step: 0, mean: 10, median: 9)
        XCTAssertFalse(campaign.record(bar, challenger: ValueNet.zeros, challengerID: "built-in"))
        XCTAssertNil(campaign.staged)
        XCTAssertEqual(campaign.bestMean, 10)
        XCTAssertEqual(campaign.bestID, "built-in")
        var worseNet = ValueNet.zeros
        worseNet.b2[0] = 3
        let worse = point(kind: "standard", step: 10000, mean: 9, median: 8)
        XCTAssertFalse(campaign.record(worse, challenger: worseNet, challengerID: "worse"))
        XCTAssertNil(campaign.staged)
        XCTAssertEqual(campaign.bestID, "built-in")
        XCTAssertEqual(campaign.best.b2, ValueNet.zeros.b2)
        XCTAssertFalse(Promotion.qualifies(mean: 10, median: 9, illegal: 0, fallbacks: 0, bestMean: 10, bestMedian: 9))
        XCTAssertFalse(Promotion.qualifies(mean: 12, median: 8, illegal: 1, fallbacks: 0, bestMean: 10, bestMedian: 9))
    }

    func testPassedExamBecomesTheNextGame() {
        var campaign = Campaign(bundled: ValueNet.zeros, bundledID: "built-in", baselineMean: 20)
        _ = campaign.record(point(kind: "standard", step: 0, mean: 10, median: 8), challenger: ValueNet.zeros, challengerID: "built-in")
        var challenger = ValueNet.zeros
        challenger.b2[0] = 1
        let promoted = campaign.record(point(kind: "standard", step: 10000, mean: 12, median: 9), challenger: challenger, challengerID: "next")
        XCTAssertTrue(promoted)
        XCTAssertEqual(campaign.activeID, "built-in")
        let (net, id) = campaign.modelForNewGame()
        XCTAssertEqual(id, "next")
        XCTAssertEqual(net.b2, challenger.b2)
        XCTAssertEqual(campaign.modelForNewGame().1, "next")
    }

    func testSameModelAndSeedStayConsistent() {
        let net = ValueNet.xavier(seed: 9)
        let first = ExamPlay.episode(seed: 42, net: net, maxPieces: 20)
        let second = ExamPlay.episode(seed: 42, net: net, maxPieces: 20)
        XCTAssertEqual(first.lines, second.lines)
        XCTAssertEqual(first.score, second.score)
        XCTAssertEqual(first.pieces, second.pieces)
        var duel = DuelMatch(seed: 42, leftNet: net, rightNet: net)
        for _ in 0..<8 { _ = duel.step() }
        XCTAssertNil(duel.frame.firstDifference)
        XCTAssertEqual(duel.frame.leftLines, duel.frame.rightLines)
    }

    func testWishReplayAndExamDoNotEnterTheBatch() throws {
        XCTAssertFalse(LearnGate.eligible(learning: true, auto: true, wish: true, fallback: false, exam: false, replay: false))
        XCTAssertFalse(LearnGate.eligible(learning: true, auto: true, wish: false, fallback: true, exam: false, replay: false))
        XCTAssertFalse(LearnGate.eligible(learning: true, auto: true, wish: false, fallback: false, exam: true, replay: false))
        XCTAssertFalse(LearnGate.eligible(learning: true, auto: false, wish: false, fallback: false, exam: false, replay: true))
        XCTAssertFalse(LearnGate.eligible(learning: false, auto: true, wish: false, fallback: false, exam: false, replay: false))
        XCTAssertTrue(LearnGate.eligible(learning: true, auto: true, wish: false, fallback: false, exam: false, replay: false))
        var campaign = Campaign(bundled: ValueNet.zeros, bundledID: "built-in", baselineMean: 1)
        try campaign.observe(features: features(0.2), reward: 0, dead: false, eligible: true)
        try campaign.observe(features: features(0.3), reward: 1, dead: false, eligible: true)
        XCTAssertEqual(campaign.samples, 1)
        XCTAssertEqual(campaign.study.batch[0].features, features(0.2))
        try campaign.observe(features: features(0.4), reward: 1, dead: false, eligible: false)
        try campaign.observe(features: features(0.5), reward: 1, dead: false, eligible: true)
        XCTAssertEqual(campaign.samples, 1)
        XCTAssertEqual(campaign.study.batch[0].features, features(0.2))
    }

    func testExamSeedsDoNotOverlap() {
        XCTAssertFalse(SeedBook.overlaps())
        XCTAssertEqual(SeedBook.quick.count, 8)
        XCTAssertEqual(SeedBook.standard.count, 32)
        XCTAssertEqual(SeedBook.acceptance.count, 100)
    }

    func testLabStepTrainsFromRandomAndCanPauseByNotStepping() throws {
        var lab = LabArchive()
        XCTAssertTrue(lab.teaching)
        XCTAssertEqual(lab.phase, "规则助手正在教学")
        let before = lab.study.online
        for _ in 0..<70 { try lab.step() }
        XCTAssertGreaterThanOrEqual(lab.steps, 70)
        XCTAssertNotEqual(lab.study.online, before)
        let paused = lab.study.online
        XCTAssertEqual(lab.study.online, paused)
    }

    func testManifestCurveReadsRealHistory() throws {
        let json = #"{"quality":{"network":12.5},"validation":[{"step":10,"meanLines":1.5,"medianLines":1}]}"#.data(using: .utf8)!
        let points = ManifestHistory.validation(from: json)
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points[0].step, 10)
        XCTAssertEqual(ManifestHistory.networkMean(from: json), 12.5)
        let curve = GrowthCurve.series(points: [point(kind: "quick", step: 512, mean: 4, median: 3)], baseline: 12.5)
        XCTAssertEqual(curve.baseline, 12.5)
        XCTAssertEqual(curve.samples[0].current, 4)
    }

    func testCorruptArchiveFallsBackToTheBundledModel() {
        let bundled = ValueNet.xavier(seed: 2)
        var damaged = Campaign(bundled: bundled, bundledID: "built-in", baselineMean: 12)
        damaged.schema = 9
        let checked = ArchiveCheck.campaign(damaged, bundled: bundled, bundledID: "built-in", baselineMean: 12)
        XCTAssertEqual(checked.0.schema, 1)
        XCTAssertEqual(checked.0.active, bundled)
        XCTAssertNotNil(checked.1)
    }

    func testQuickExamUsesTheRegisteredSeeds() {
        let net = ValueNet.zeros
        let report = ExamPlay.run(kind: "quick", step: 512, net: net, seeds: [SeedBook.quick[0]], maxPieces: 6, baseline: nil)
        XCTAssertEqual(report.kind, "quick")
        XCTAssertEqual(report.lines.count, 1)
        XCTAssertEqual(report.illegal, 0)
    }
}

private func features(_ value: Float) -> [Float] {
    [Float](repeating: value, count: Spec.features)
}

private func point(kind: String, step: Int, mean: Double, median: Double) -> ExamPoint {
    ExamPoint(
        kind: kind, step: step, meanLines: mean, medianLines: median,
        meanScore: 0, meanPieces: 10, wins: 0, ties: 0, losses: 0,
        pairedDelta: 0, illegal: 0, fallbacks: 0, intervalLow: nil, intervalHigh: nil, lines: []
    )
}
