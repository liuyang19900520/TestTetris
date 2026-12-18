import Foundation
import Observation
import StarAI
import StarCore
import StarLearning
import UIKit

enum ModelSlot: String, CaseIterable, Identifiable {
    case bundled = "内置模型"
    case active = "出战模型"
    case study = "学习中"
    case best = "历史最佳"
    case lab = "从零实验"
    var id: String { rawValue }
}

@MainActor
@Observable
final class LearningBridge {
    var campaign: Campaign
    var lab = LabArchive()
    var showGrowth = false
    var showLab = false
    var showDuel = false
    var selectedPoint: ExamPoint?
    var labRunning = false
    var labFast = false
    var examRunning = false
    var examLabel = ""
    var duelLeft = ModelSlot.bundled
    var duelRight = ModelSlot.study
    var duelSeed: UInt64 = 6_400_000
    var duel: DuelMatch?
    var duelFrame: DuelFrame?
    var duelPaused = true
    var notice: String?
    var manifestPoints: [ManifestHistory.Point] = []
    var manifestMean: Double = 0

    private let directory: URL
    private let persists: Bool
    private let allowsHeavy: Bool
    private var bundled = ValueNet.zeros
    private var bundledID = "无"
    private var foreground = true
    private var chain = Task<Void, Never> {}
    private var labTask: Task<Void, Never>?
    private var examTask: Task<Void, Never>?
    private var duelTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(directory: URL, persists: Bool, allowsHeavy: Bool) {
        self.directory = directory
        self.persists = persists
        self.allowsHeavy = allowsHeavy
        campaign = Campaign(bundled: .zeros, bundledID: "无", baselineMean: 0)
        if let data = Self.manifestData() {
            manifestPoints = ManifestHistory.validation(from: data)
            manifestMean = ManifestHistory.networkMean(from: data) ?? 0
        }
        observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pauseIfUnsafe() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pauseIfUnsafe() }
        })
    }

    var learningEnabled: Bool {
        get { campaign.learningEnabled }
        set {
            campaign.learningEnabled = newValue
            if !newValue { campaign.breakChain() }
            persist()
        }
    }

    var studyID: String { "study-\(campaign.study.updates)" }
    var phaseText: String { campaign.learningEnabled ? "日常自动学习" : "学习已关闭" }
    var latestStandard: ExamPoint? { campaign.points.last(where: { $0.kind == "standard" }) }
    var curve: (samples: [CurvePoint], baseline: Double) {
        GrowthCurve.series(points: campaign.points, baseline: campaign.baselineMean)
    }

    func attach(bundled net: ValueNet, id: String, baseline: Double) {
        bundled = net
        bundledID = id
        campaign = Campaign(bundled: net, bundledID: id, baselineMean: baseline)
        guard persists else { return }
        let url = directory.appendingPathComponent("campaign.json")
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Campaign.self, from: data) {
            let checked = ArchiveCheck.campaign(saved, bundled: net, bundledID: id, baselineMean: baseline)
            campaign = checked.0
            if let text = checked.1 { notice = text }
        }
        let labURL = directory.appendingPathComponent("lab.json")
        if let data = try? Data(contentsOf: labURL), let saved = try? JSONDecoder().decode(LabArchive.self, from: data) {
            let checked = ArchiveCheck.lab(saved)
            lab = checked.0
            if let text = checked.1 { notice = text }
        }
        persist()
    }

    func modelForNewGame() -> (ValueNet, String)? {
        guard bundledID != "无" else { return nil }
        let chosen = campaign.modelForNewGame()
        persist()
        return chosen
    }

    func breakChain() {
        campaign.breakChain()
    }

    func noteEpisode(lines: Int) {
        campaign.noteEpisode(lines: lines)
        persist()
    }

    func noteLock(features: [Float], reward: Float, dead: Bool, eligible: Bool) {
        let previous = chain
        chain = Task { [weak self] in
            await previous.value
            guard let self else { return }
            await self.applyLock(features: features, reward: reward, dead: dead, eligible: eligible)
        }
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if !active { pauseHeavy(reason: "已进入后台，训练和考试已暂停") }
    }

    func pauseHeavy(reason: String) {
        labRunning = false
        labFast = false
        labTask?.cancel()
        examTask?.cancel()
        duelPaused = true
        duelTask?.cancel()
        if examRunning || lab.steps > 0 { notice = reason }
        examRunning = false
        persistLab()
        persist()
    }

    func startLab(fast: Bool) {
        guard allowsHeavy else { return }
        pauseIfUnsafe()
        guard foreground, !unsafe else {
            notice = "当前不能训练，已保持暂停"
            return
        }
        labRunning = true
        labFast = fast
        showLab = true
        labTask?.cancel()
        labTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.labRunning {
                if self.unsafe || !self.foreground {
                    self.pauseHeavy(reason: "设备状态不适合继续训练，已暂停")
                    return
                }
                let burst = self.labFast ? 24 : 1
                var next = self.lab
                do {
                    try await Task.detached(priority: .utility) {
                        for _ in 0..<burst { try next.step() }
                    }.value
                } catch {
                    self.notice = "实验训练停止：权重异常"
                    self.labRunning = false
                    return
                }
                self.lab = next
                self.persistLab()
                if !self.labFast { try? await Task.sleep(for: .milliseconds(80)) }
                else { await Task.yield() }
            }
        }
    }

    func pauseLab() {
        labRunning = false
        labFast = false
        labTask?.cancel()
        persistLab()
    }

    func resetLab() {
        pauseLab()
        lab = LabArchive()
        persistLab()
        notice = "实验已重置，正常游戏模型没有改动"
    }

    func saveLab() {
        persistLab()
        notice = "实验进度已保存"
    }

    func runStandardExam() {
        scheduleStandard(force: true)
    }

    func runAcceptance() {
        guard allowsHeavy, !examRunning else { return }
        examRunning = true
        examLabel = "独立验收"
        let study = campaign.study.online
        let baseline = campaign.best
        let step = campaign.qualifiedSteps
        examTask = Task { [weak self] in
            let point = await Self.playExam(kind: "acceptance", step: step, net: study, seeds: SeedBook.acceptance, cap: SeedBook.acceptanceCap, baseline: baseline) {
                await MainActor.run { self?.examShouldStop() ?? true }
            }
            guard let self, !Task.isCancelled else { return }
            self.campaign.acceptance = point
            self.campaign.points.append(point)
            if let low = point.intervalLow, let high = point.intervalHigh, low > 0 {
                self.campaign.notice = String(format: "独立验收配对差 %.2f，95%% 区间 %.2f 到 %.2f", point.pairedDelta, low, high)
            } else {
                self.campaign.notice = "独立验收尚未证明提升"
            }
            self.examRunning = false
            self.persist()
        }
    }

    func runLabExam() {
        guard allowsHeavy, !examRunning else { return }
        examRunning = true
        examLabel = "实验考试"
        let net = lab.study.online
        let step = lab.steps
        examTask = Task { [weak self] in
            let point = await Self.playExam(kind: "standard", step: step, net: net, seeds: SeedBook.standard, cap: SeedBook.standardCap, baseline: nil) {
                await MainActor.run { self?.examShouldStop() ?? true }
            }
            guard let self, !Task.isCancelled else { return }
            self.lab.record(point)
            self.examRunning = false
            self.persistLab()
        }
    }

    func prepareDuel() {
        guard let left = net(for: duelLeft), let right = net(for: duelRight) else {
            notice = "请选择两个可用模型"
            return
        }
        duel = DuelMatch(seed: duelSeed, leftNet: left, rightNet: right)
        duelFrame = duel?.frame
        duelPaused = true
        showDuel = true
    }

    func stepDuel() {
        guard var match = duel else { return }
        duelFrame = match.step()
        duel = match
    }

    func playDuel(fast: Bool) {
        duelPaused = false
        duelTask?.cancel()
        duelTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.duelPaused {
                self.stepDuel()
                if self.duelFrame?.finished == true {
                    self.duelPaused = true
                    return
                }
                try? await Task.sleep(for: .milliseconds(fast ? 20 : 180))
            }
        }
    }

    func pauseDuel() {
        duelPaused = true
        duelTask?.cancel()
    }

    func replayDuel() {
        pauseDuel()
        prepareDuel()
    }

    func net(for slot: ModelSlot) -> ValueNet? {
        switch slot {
        case .bundled: return campaign.bundled
        case .active: return campaign.active
        case .study: return campaign.study.online
        case .best: return campaign.best
        case .lab: return lab.steps > 0 || lab.study.updates > 0 ? lab.study.online : nil
        }
    }

    private var unsafe: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        return ProcessInfo.processInfo.isLowPowerModeEnabled || thermal == .serious || thermal == .critical
    }

    private func pauseIfUnsafe() {
        if unsafe { pauseHeavy(reason: "低电量或设备过热，训练和考试已暂停") }
    }

    private func examShouldStop() -> Bool {
        !allowsHeavy || !foreground || unsafe || Task.isCancelled
    }

    private func applyLock(features: [Float], reward: Float, dead: Bool, eligible: Bool) async {
        var next = campaign
        do {
            try await Task.detached(priority: .utility) {
                try next.observe(features: features, reward: reward, dead: dead, eligible: eligible)
            }.value
        } catch {
            next.study = StudyState(online: next.bundled, learningRate: StudyMath.dailyRate)
            next.notice = "学习更新失败，已回到内置模型"
        }
        campaign = next
        if let text = next.notice { notice = text }
        persist()
        if eligible, allowsHeavy, campaign.qualifiedSteps > 0, campaign.qualifiedSteps % 512 == 0 {
            scheduleQuick()
        }
        if eligible, allowsHeavy, campaign.qualifiedSteps > 0, campaign.qualifiedSteps % 5_000 == 0 {
            scheduleStandard(force: false)
        }
    }

    private func scheduleQuick() {
        guard !examRunning else { return }
        examRunning = true
        examLabel = "快速考试"
        let net = campaign.study.online
        let step = campaign.qualifiedSteps
        examTask = Task { [weak self] in
            let point = await Self.playExam(kind: "quick", step: step, net: net, seeds: SeedBook.quick, cap: SeedBook.quickCap, baseline: nil) {
                await MainActor.run { self?.examShouldStop() ?? true }
            }
            guard let self, !Task.isCancelled, point.lines.count == SeedBook.quickCount else {
                self?.examRunning = false
                return
            }
            _ = self.campaign.record(point, challenger: net, challengerID: self.studyID)
            self.examRunning = false
            self.persist()
        }
    }

    private func scheduleStandard(force: Bool) {
        guard allowsHeavy, !examRunning else { return }
        if !force, campaign.qualifiedSteps == 0 || campaign.qualifiedSteps % 5_000 != 0 { return }
        examRunning = true
        examLabel = "标准考试"
        let study = campaign.study.online
        let studyID = self.studyID
        let best = campaign.best
        let bestID = campaign.bestID
        let needsBar = campaign.bestMean == nil
        let step = campaign.qualifiedSteps
        examTask = Task { [weak self] in
            if needsBar {
                let bar = await Self.playExam(kind: "standard", step: step, net: best, seeds: SeedBook.standard, cap: SeedBook.standardCap, baseline: nil) {
                    await MainActor.run { self?.examShouldStop() ?? true }
                }
                guard let self, !Task.isCancelled, bar.lines.count == SeedBook.standardCount else {
                    self?.examRunning = false
                    return
                }
                _ = self.campaign.record(bar, challenger: best, challengerID: bestID)
            }
            let point = await Self.playExam(kind: "standard", step: step, net: study, seeds: SeedBook.standard, cap: SeedBook.standardCap, baseline: best) {
                await MainActor.run { self?.examShouldStop() ?? true }
            }
            guard let self, !Task.isCancelled, point.lines.count == SeedBook.standardCount else {
                self?.examRunning = false
                return
            }
            _ = self.campaign.record(point, challenger: study, challengerID: studyID)
            if let text = self.campaign.notice { self.notice = text }
            self.examRunning = false
            self.persist()
        }
    }

    private func persist() {
        guard persists else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(campaign) {
            try? data.write(to: directory.appendingPathComponent("campaign.json"), options: Data.WritingOptions.atomic)
        }
    }

    private func persistLab() {
        guard persists else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(lab) {
            try? data.write(to: directory.appendingPathComponent("lab.json"), options: Data.WritingOptions.atomic)
        }
    }

    private static func manifestData() -> Data? {
        guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json") else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func playExam(kind: String, step: Int, net: ValueNet, seeds: [UInt64], cap: Int, baseline: ValueNet?, stop: @escaping @Sendable () async -> Bool) async -> ExamPoint {
        await Task.detached(priority: .utility) {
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
                if await stop() { break }
                let own = ExamPlay.episode(seed: seed, net: net, maxPieces: cap)
                lines.append(own.lines)
                scores.append(own.score)
                pieces.append(own.pieces)
                illegal += own.illegal
                fallbacks += own.fallbacks
                if let baseline {
                    let other = ExamPlay.episode(seed: seed, net: baseline, maxPieces: cap)
                    let delta = Double(own.lines - other.lines)
                    deltas.append(delta)
                    if own.lines > other.lines { wins += 1 }
                    else if own.lines < other.lines { losses += 1 }
                    else { ties += 1 }
                    illegal += other.illegal
                    fallbacks += other.fallbacks
                }
            }
            let count = Double(max(lines.count, 1))
            let sorted = lines.sorted()
            let median: Double
            if sorted.isEmpty { median = 0 }
            else if sorted.count % 2 == 0 { median = Double(sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2 }
            else { median = Double(sorted[sorted.count / 2]) }
            let span = Pairing.interval(deltas)
            return ExamPoint(
                kind: kind, step: step,
                meanLines: lines.isEmpty ? 0 : Double(lines.reduce(0, +)) / count,
                medianLines: median,
                meanScore: scores.isEmpty ? 0 : Double(scores.reduce(0, +)) / count,
                meanPieces: pieces.isEmpty ? 0 : Double(pieces.reduce(0, +)) / count,
                wins: wins, ties: ties, losses: losses,
                pairedDelta: span?.mean ?? 0,
                illegal: illegal, fallbacks: fallbacks,
                intervalLow: span?.low, intervalHigh: span?.high,
                lines: lines
            )
        }.value
    }
}
