import AVFoundation
import Foundation
import Observation
import StarAI
import StarCore
import StarLearning
import UIKit

@MainActor
@Observable
final class GameStore {
    var game: Game
    var message = "按方向键开始 · 或试试自动玩"
    var autoOn = false
    var speed = 1.0
    var continuous = false
    var soundOn = true
    var hapticsOn = true
    var policyName = "规则助手"
    var modelID = "无"
    var fallbackReason: String?
    var suggestion: Placement?
    var observation: Readout?
    var showPause = false
    var showObserve = false
    var confirmRestart = false
    var ended = false
    var result: RunSummary?
    var animations = true
    var reduceMotion = false
    var burstRows: [Int] = []
    var tape = ReplayTape(game: Game.new(seed: 1, id: "pending"))
    private var net: ValueNet?
    private var policy = Policy.heuristic
    private var gate = PlanGate()
    private var autoTask: Task<Void, Never>?
    private var repeatTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var lastTick = ContinuousClock.now
    private var foreground = true
    private var steerDirection: PadDirection?
    private var networkStrikes = 0
    private var networkMuted = false
    private var uiPace = false
    let directory: URL
    var learning: LearningBridge
    private let isolated: Bool
    private let restores: Bool

    init(isolated: Bool = false, directory override: URL? = nil) {
        self.isolated = isolated
        restores = override != nil || !isolated
        if let override {
            directory = override
        } else if isolated {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("starwell-\(UUID().uuidString)", isDirectory: true)
        } else {
            directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Starwell", isDirectory: true)
        }
        learning = LearningBridge(directory: directory, persists: restores, allowsHeavy: !isolated)
        game = Game.new(seed: UInt64(Date().timeIntervalSince1970 * 1000), id: UUID().uuidString)
        tape = ReplayTape(game: game)
        guard restores else {
            policyName = "规则助手"
            return
        }
        loadSettings()
        loadModel()
        var reset = false
        #if DEBUG
        reset = applyLaunch()
        #endif
        if !reset, let saved = loadSave() {
            game = saved.game
            modelID = saved.modelID
            showPause = true
            message = "已暂停 · 按 START 继续"
            if game.phase == .playing || game.phase == .ready { game.phase = .paused }
            tape = ReplayTape(game: game)
            loadReplay()
        }
        guard !isolated else { return }
        ticker = Task { await tick() }
    }

    var modeText: String {
        if ended || game.phase == .ended { return "结束" }
        if showPause || game.phase == .paused { return "已暂停" }
        if autoOn { return "AI 自动" }
        if game.phase == .ready { return "准备" }
        return "手动操作"
    }

    var wishText: String { game.wishAvailable ? "心想事成" : "下一块可用" }
    var level: Int { 1 + game.lines / 8 }

    func press(_ command: Command) {
        guard foreground, !ended else { return }
        if autoOn { stopAuto(message: "已切回手动") }
        learning.breakChain()
        suggestion = nil
        if game.phase == .paused { return }
        let clock = game.clock
        let effect = game.apply(command, manual: true)
        if !effect.invalid {
            note(clock: clock, action: command.rawValue, auto: false, locked: effect.locked)
        }
        if effect.locked {
            lockedFeedback(effect.lines)
            persist(immediate: true)
        } else if command == .left || command == .right || command == .cw || command == .ccw || command == .down {
            Haptics.tap(.light, enabled: hapticsOn)
            persist(immediate: false)
        }
        if !game.alive { finish() }
        else if game.phase == .playing { message = command == .hardDrop ? "快速下降" : "手动操作" }
    }

    func beginRepeat(_ command: Command) {
        press(command)
        steerDirection = PadDirection(command)
        guard command == .left || command == .right || command == .down else { return }
        let initial = command == .down ? 0 : 180
        let interval = command == .down ? 45 : 65
        repeatTask?.cancel()
        repeatTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(initial))
            while !Task.isCancelled {
                guard let self else { return }
                if self.game.phase != .playing || self.autoOn { return }
                self.press(command)
                try? await Task.sleep(for: .milliseconds(interval))
            }
        }
    }

    func endRepeat() {
        repeatTask?.cancel()
        steerDirection = nil
    }

    func steer(dx: Double, dy: Double) {
        guard foreground, !ended, !showPause, game.phase != .paused else { return }
        let next = PadSteer.resolve(dx: dx, dy: dy, previous: steerDirection)
        guard let next, next != steerDirection else { return }
        repeatTask?.cancel()
        steerDirection = next
        beginRepeat(next.command)
    }

    func toggleAuto() {
        if autoOn {
            stopAuto(message: "已切回手动")
            return
        }
        guard game.alive, !showPause, game.phase != .ended else { return }
        autoOn = true
        networkStrikes = 0
        if game.phase == .ready { game.phase = .playing }
        message = "本地模型接管 · 再按交还控制"
        let version = gate.bump()
        autoTask = Task { await runAuto(version: version) }
    }

    func wish() {
        guard game.alive, !showPause, !ended else { return }
        guard game.wishAvailable else {
            message = "下一块可用"
            return
        }
        let version = gate.bump()
        autoTask?.cancel()
        learning.breakChain()
        let snapshot = game
        let chosenPolicy = wishPolicy
        let network = net
        let resumeAuto = autoOn
        Task {
            let outcome = await planWish(snapshot: snapshot, policy: chosenPolicy, network: network)
            guard gate.version == version else { return }
            if outcome.gaveUp || outcome.value == nil {
                message = outcome.gaveUp ? "换块超时，已保持原块" : "没有可换的块"
                if resumeAuto, autoOn, game.alive {
                    autoTask = Task { await runAuto(version: version) }
                }
                return
            }
            let choice = outcome.value!
            let same = choice.0.shape == snapshot.shape
            guard game.replaceActive(shape: choice.0.shape) else {
                message = "没有可换的块"
                return
            }
            learning.breakChain()
            note(clock: game.clock, action: "wish", wishID: choice.0.shapeID, auto: false, locked: false)
            observation = choice.1
            let name = Catalog.shared.pieces[choice.0.shape].name
            message = same ? "这块已最合适" : "换成\(name) · 可消 \(choice.0.lines) 行"
            Tone.play(.wish, enabled: soundOn)
            Haptics.tap(.medium, enabled: hapticsOn)
            persist(immediate: true)
            if resumeAuto {
                await play(choice.0, version: version, learnable: false)
                guard gate.version == version, autoOn, game.alive else { return }
                autoTask = Task { await runAuto(version: version) }
            } else {
                suggestion = choice.0
                try? await Task.sleep(for: .milliseconds(animations ? 1200 : 40))
                if gate.version == version { suggestion = nil }
            }
        }
    }

    func pressStart() {
        if ended || game.phase == .ended { return }
        if showPause || game.phase == .paused {
            resume()
        } else {
            autoTask?.cancel()
            _ = gate.bump()
            if game.phase == .ready { game.phase = .playing }
            game.phase = .paused
            showPause = true
            confirmRestart = false
            message = "已暂停 · 再按 START 继续"
            note(clock: game.clock, action: Command.pause.rawValue, auto: false, locked: false)
            persist(immediate: true)
        }
    }

    func resume() {
        guard game.alive else { return }
        showPause = false
        showObserve = false
        confirmRestart = false
        game.phase = .playing
        foreground = true
        learning.setForeground(true)
        lastTick = ContinuousClock.now
        note(clock: game.clock, action: Command.resume.rawValue, auto: false, locked: false)
        if autoOn {
            message = "本地模型接管 · 再按交还控制"
            let version = gate.bump()
            autoTask = Task { await runAuto(version: version) }
        } else {
            message = "继续游戏"
        }
    }

    func askRestart() {
        if confirmRestart { restart(sameSeed: false) }
        else { confirmRestart = true }
    }

    func restart(sameSeed: Bool) {
        stopAuto(message: "按方向键开始 · 或试试自动玩")
        let seed = sameSeed ? game.seed : UInt64(Date().timeIntervalSince1970 * 1000)
        begin(seed: seed)
    }

    func enterBackground() {
        foreground = false
        learning.setForeground(false)
        lastTick = ContinuousClock.now
        autoOn = false
        autoTask?.cancel()
        _ = gate.bump()
        if game.alive, game.phase == .playing || game.phase == .ready {
            if game.phase == .ready { game.phase = .playing }
            game.phase = .paused
            showPause = true
            message = "已暂停"
        }
        persist(immediate: true)
    }

    func setSpeed(_ next: Double) {
        speed = next
        saveSettings()
    }

    private func begin(seed: UInt64) {
        game = Game.new(seed: seed, id: UUID().uuidString)
        ended = false
        result = nil
        showPause = false
        showObserve = false
        confirmRestart = false
        suggestion = nil
        autoOn = false
        networkStrikes = 0
        networkMuted = false
        if let chosen = learning.modelForNewGame() {
            net = chosen.0
            modelID = chosen.1
            if policy == .network { policyName = Policy.network.label }
        } else if policy == .network, net != nil {
            policyName = Policy.network.label
        }
        learning.breakChain()
        tape = ReplayTape(game: game)
        foreground = true
        learning.setForeground(true)
        removeSave()
        message = "按方向键开始 · 或试试自动玩"
        lastTick = ContinuousClock.now
        foreground = true
    }

    private func stopAuto(message text: String) {
        autoOn = false
        _ = gate.bump()
        autoTask?.cancel()
        learning.breakChain()
        message = text
    }

    private func runAuto(version: Int) async {
        while !Task.isCancelled && autoOn && gate.version == version && game.alive && foreground && !showPause {
            let snapshot = game
            let chosen = activePolicy
            let network = net
            let outcome = await planAuto(snapshot: snapshot, policy: chosen, network: network)
            guard gate.version == version, autoOn, game.alive, !showPause else { return }
            if outcome.gaveUp {
                stopAuto(message: "规划超时，已交还控制")
                return
            }
            guard let choice = outcome.value else {
                stopAuto(message: "没有可执行的落点")
                return
            }
            observation = choice.1
            if let reason = choice.1.fallback { fallbackReason = reason }
            if outcome.usedBackup, !networkMuted {
                fallbackReason = "推理超时，已改用规则助手"
            }
            let learnable = LearnGate.eligible(
                learning: learning.learningEnabled,
                auto: true,
                wish: false,
                fallback: outcome.usedBackup || choice.1.fallback != nil || networkMuted || policy != .network,
                exam: learning.examRunning,
                replay: false
            )
            await play(choice.0, version: version, learnable: learnable)
            if !game.alive {
                finish()
                return
            }
        }
    }

    private func play(_ placement: Placement, version: Int, learnable: Bool) async {
        let commands = placement.moves.map(\.command) + [Command.hardDrop]
        let pace = uiPace ? 0.45 : (animations ? 0.48 : 0.02)
        let scale = pace / max(speed, 0.25)
        let gaps = max(commands.count - 1, 1)
        for (index, command) in commands.enumerated() {
            let pause = index == commands.count - 1 ? scale * 0.25 : (index == 0 ? 0 : scale * 0.75 / Double(gaps))
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard gate.version == version, game.alive, foreground, !showPause else { return }
            let clock = game.clock
            let effect = game.apply(command, manual: false)
            if !effect.invalid {
                note(clock: clock, action: command.rawValue, auto: true, locked: effect.locked)
            }
            if effect.locked {
                lockedFeedback(effect.lines)
                persist(immediate: true)
                if command == .hardDrop {
                    learning.noteLock(
                        features: placement.features,
                        reward: placement.reward,
                        dead: placement.dead || !game.alive,
                        eligible: learnable
                    )
                }
            }
        }
        if !learnable { learning.breakChain() }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        autoOn = false
        showPause = false
        game.phase = .ended
        let summary = RunSummary(game: game, policy: policyName)
        result = summary
        var book = loadBook()
        book.record(summary)
        saveBook(book)
        removeSave()
        learning.noteEpisode(lines: game.lines)
        message = "本局结束"
        Tone.play(.clear, enabled: soundOn)
        guard continuous, foreground else { return }
        Task {
            try? await Task.sleep(for: .seconds(animations ? 2 : 0.05))
            guard continuous, foreground, ended else { return }
            begin(seed: UInt64(Date().timeIntervalSince1970 * 1000))
            autoOn = true
            message = "本地模型接管 · 再按交还控制"
            let version = gate.bump()
            autoTask = Task { await runAuto(version: version) }
        }
    }

    private func lockedFeedback(_ lines: Int) {
        Tone.play(lines > 0 ? .clear : .lock, enabled: soundOn)
        Haptics.tap(lines > 0 ? .heavy : .medium, enabled: hapticsOn)
        guard lines > 0, animations, !reduceMotion else {
            burstRows = []
            return
        }
        burstRows = game.lastClearedRows
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            self?.burstRows = []
        }
    }

    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(16))
            let now = ContinuousClock.now
            let elapsed = now - lastTick
            lastTick = now
            guard foreground, !autoOn, !showPause, game.phase == .playing else { continue }
            let ms = Int(elapsed.components.seconds) * 1000 + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            let before = game.pieces
            if ms > 0 { game.advance(milliseconds: ms) }
            if game.pieces > before {
                learning.breakChain()
                note(clock: game.clock, action: "lock", auto: false, locked: true)
                if !game.lastClearedRows.isEmpty { lockedFeedback(game.lastClearedRows.count) }
                persist(immediate: true)
            }
            if !game.alive { finish() }
        }
    }

    private func loadModel() {
        guard let url = Bundle.main.url(forResource: "value-v1", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? WeightStore.load(data) else {
            fallbackReason = "缺少权重"
            policy = .heuristic
            policyName = "规则助手"
            return
        }
        net = file.net
        modelID = file.modelID
        let baseline = learning.manifestMean
        learning.attach(bundled: file.net, id: file.modelID, baseline: baseline)
        if manifestEligible() {
            policy = .network
            policyName = "价值网络"
            fallbackReason = nil
            net = learning.campaign.active
            modelID = learning.campaign.activeID
        } else {
            policy = .heuristic
            policyName = "规则助手"
            fallbackReason = "模型未达发布门槛"
        }
    }

    private func manifestEligible() -> Bool {
        guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["eligible"] as? Bool ?? false
    }

    private var activePolicy: Policy {
        if networkMuted { return policy == .random ? .random : .heuristic }
        return policy
    }

    private var wishPolicy: Policy {
        let chosen = activePolicy
        return chosen == .random ? .heuristic : chosen
    }

    private func planAuto(snapshot: Game, policy chosen: Policy, network: ValueNet?) async -> PlanOutcome<(Placement, Readout)> {
        if chosen != .network || network == nil {
            return PlanOutcome(value: Actor.chooseAuto(from: snapshot, policy: chosen, net: network), usedBackup: false, gaveUp: false)
        }
        let outcome = await PlanRace.run(
            primary: { Actor.chooseAuto(from: snapshot, policy: .network, net: network) },
            backup: { Actor.chooseAuto(from: snapshot, policy: .heuristic, net: nil) },
            primaryLimit: .milliseconds(100),
            backupLimit: .milliseconds(100)
        )
        if outcome.usedBackup || outcome.gaveUp { noteTimeout(forced: false) }
        return outcome
    }

    private func planWish(snapshot: Game, policy chosen: Policy, network: ValueNet?) async -> PlanOutcome<(Placement, Readout)> {
        if chosen != .network || network == nil {
            return PlanOutcome(value: Actor.chooseWish(from: snapshot, policy: chosen, net: network), usedBackup: false, gaveUp: false)
        }
        let outcome = await PlanRace.run(
            primary: { Actor.chooseWish(from: snapshot, policy: .network, net: network) },
            backup: { Actor.chooseWish(from: snapshot, policy: .heuristic, net: nil) },
            primaryLimit: .milliseconds(180),
            backupLimit: .milliseconds(100)
        )
        if outcome.usedBackup || outcome.gaveUp { noteTimeout(forced: true) }
        return outcome
    }

    private func noteTimeout(forced: Bool) {
        guard policy == .network, !networkMuted else { return }
        networkStrikes += 1
        if networkStrikes >= 3 {
            networkMuted = true
            policyName = "规则助手"
            fallbackReason = "连续超时，本局改用规则助手"
        } else if forced {
            fallbackReason = "推理超时，已改用规则助手"
        }
    }

    private func note(clock: Int, action: String, wishID: String? = nil, auto: Bool, locked: Bool) {
        tape.accept(
            clock: clock,
            action: action,
            wishID: wishID,
            auto: auto,
            board: locked ? game.board.checksum : nil,
            pieces: game.pieces,
            game: game
        )
        writeReplay()
    }

    func reloadSave() {
        guard let saved = loadSave() else { return }
        game = saved.game
        modelID = saved.modelID
        showPause = true
        message = "已暂停 · 按 START 继续"
        if game.phase == .playing || game.phase == .ready { game.phase = .paused }
        tape = ReplayTape(game: game)
        loadReplay()
    }

    func writeSave() {
        guard restores, game.alive, !ended else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try? JSONEncoder().encode(SavedGame(game: game, modelID: modelID))
        try? data?.write(to: directory.appendingPathComponent("save.json"), options: Data.WritingOptions.atomic)
    }

    func loadBook() -> RecordBook {
        let url = directory.appendingPathComponent("records.json")
        guard let data = try? Data(contentsOf: url) else { return RecordBook() }
        return (try? JSONDecoder().decode(RecordBook.self, from: data)) ?? RecordBook()
    }

    #if DEBUG
    func selectPolicy(_ next: Policy) {
        if policy != next { game.policyChanges += 1 }
        networkStrikes = 0
        networkMuted = false
        if next == .network, net == nil {
            policy = .heuristic
            policyName = "规则助手"
            fallbackReason = "缺少权重"
            return
        }
        policy = next
        policyName = next.label
        fallbackReason = nil
    }
    #endif

    private func persist(immediate: Bool) {
        guard restores else { return }
        saveTask?.cancel()
        if immediate {
            writeSave()
            return
        }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled else { return }
            self.writeSave()
        }
    }

    private func writeReplay() {
        guard restores else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(tape).write(to: directory.appendingPathComponent("replay.json"), options: Data.WritingOptions.atomic)
    }

    private func loadReplay() {
        let url = directory.appendingPathComponent("replay.json")
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(ReplayTape.self, from: data),
              saved.seed == game.seed else { return }
        tape = saved
    }

    private func loadSave() -> SavedGame? {
        let url = directory.appendingPathComponent("save.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        do { return try SavedGame.decode(data) }
        catch {
            let bad = directory.appendingPathComponent("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: bad)
            message = "存档已隔离，请重开"
            return nil
        }
    }

    private func removeSave() {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("save.json"))
    }

    private func saveBook(_ book: RecordBook) {
        guard restores else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(book).write(to: directory.appendingPathComponent("records.json"), options: Data.WritingOptions.atomic)
    }

    private func loadSettings() {
        let url = directory.appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONDecoder().decode(Settings.self, from: data) else { return }
        soundOn = object.sound
        hapticsOn = object.haptics
        speed = object.speed
        continuous = object.continuous
    }

    func saveSettings() {
        guard restores else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = Settings(sound: soundOn, haptics: hapticsOn, speed: speed, continuous: continuous)
        try? JSONEncoder().encode(settings).write(to: directory.appendingPathComponent("settings.json"), options: Data.WritingOptions.atomic)
    }

    #if DEBUG
    @discardableResult
    private func applyLaunch() -> Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--disable-animations") { animations = false }
        if args.contains("--ui-pace") { uiPace = true }
        if args.contains("--reset-save") {
            try? FileManager.default.removeItem(at: directory)
        }
        if let index = args.firstIndex(of: "--model-mode"), index + 1 < args.count {
            switch args[index + 1] {
            case "network":
                if net != nil {
                    policy = .network
                    policyName = "价值网络"
                } else {
                    policy = .heuristic
                    policyName = "规则助手"
                    fallbackReason = fallbackReason ?? "缺少权重"
                }
            case "random":
                policy = .random
                policyName = "随机"
            case "missing":
                net = nil
                policy = .heuristic
                policyName = "规则助手"
                fallbackReason = "缺少权重"
            case "corrupt":
                net = nil
                policy = .heuristic
                policyName = "规则助手"
                fallbackReason = "权重损坏"
            default:
                policy = .heuristic
                policyName = "规则助手"
            }
        }
        if let index = args.firstIndex(of: "--seed"), index + 1 < args.count, let seed = UInt64(args[index + 1]) {
            begin(seed: seed)
        }
        if let index = args.firstIndex(of: "--fixture"), index + 1 < args.count, args[index + 1] == "ended" {
            game.phase = .ended
            game.alive = false
            ended = true
            result = RunSummary(game: game, policy: policyName)
            message = "本局结束"
        }
        return args.contains("--reset-save")
    }
    #endif
}

private struct Settings: Codable {
    var sound: Bool
    var haptics: Bool
    var speed: Double
    var continuous: Bool

    enum CodingKeys: String, CodingKey {
        case sound, haptics, speed, continuous
    }

    init(sound: Bool, haptics: Bool, speed: Double, continuous: Bool) {
        self.sound = sound
        self.haptics = haptics
        self.speed = speed
        self.continuous = continuous
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        sound = try box.decode(Bool.self, forKey: .sound)
        haptics = try box.decode(Bool.self, forKey: .haptics)
        speed = try box.decode(Double.self, forKey: .speed)
        continuous = try box.decodeIfPresent(Bool.self, forKey: .continuous) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(sound, forKey: .sound)
        try box.encode(haptics, forKey: .haptics)
        try box.encode(speed, forKey: .speed)
        try box.encode(continuous, forKey: .continuous)
    }
}

enum Tone {
    enum Kind { case lock, clear, wish }
    private static var live: [AVAudioPlayer] = []

    static func play(_ kind: Kind, enabled: Bool) {
        guard enabled else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        let notes: [(Double, Double)]
        switch kind {
        case .lock: notes = [(494, 0.045)]
        case .clear: notes = [(784, 0.05), (988, 0.07)]
        case .wish: notes = [(659, 0.06), (880, 0.08)]
        }
        guard let player = try? AVAudioPlayer(data: wav(notes)) else { return }
        player.volume = 0.4
        player.prepareToPlay()
        player.play()
        live.removeAll { !$0.isPlaying }
        live.append(player)
    }

    private static func wav(_ notes: [(Double, Double)]) -> Data {
        let rate = 22_050
        var samples: [Int16] = []
        for (frequency, seconds) in notes {
            let count = Int(Double(rate) * seconds)
            for index in 0..<count {
                let attack = min(1, Double(index) / 80)
                let release = min(1, Double(count - index) / 500)
                let value = sin(2 * Double.pi * frequency * Double(index) / Double(rate)) * attack * release
                samples.append(Int16(max(-1, min(1, value)) * 12_000))
            }
        }
        var data = Data()
        let pcm = samples.count * 2
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
        data.append(uint32(UInt32(36 + pcm)))
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45, 0x66, 0x6D, 0x74, 0x20])
        data.append(uint32(16))
        data.append(uint16(1))
        data.append(uint16(1))
        data.append(uint32(UInt32(rate)))
        data.append(uint32(UInt32(rate * 2)))
        data.append(uint16(2))
        data.append(uint16(16))
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
        data.append(uint32(UInt32(pcm)))
        for sample in samples { data.append(uint16(UInt16(bitPattern: sample))) }
        return data
    }

    private static func uint16(_ value: UInt16) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 2)
    }

    private static func uint32(_ value: UInt32) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 4)
    }
}

enum Haptics {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle, enabled: Bool) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
