import Foundation

public enum Command: String, Sendable, Equatable, Codable, CaseIterable {
    case left, right, down, cw, ccw, hardDrop, pause, resume
}

public enum Phase: String, Sendable, Equatable, Codable {
    case ready, playing, paused, ended
}

public struct StepEffect: Sendable, Equatable {
    public var locked = false
    public var lines = 0
    public var invalid = false
    public var gameOver = false
}

public struct LockMark: Sendable, Equatable, Codable {
    public var time: Int
    public var preview: Int
    public var score: Int
    public var lines: Int
    public var board: String
}

public struct Game: Sendable, Equatable, Codable {
    public var board: Board
    public var colors: [UInt8]
    public var shape: Int
    public var orientation: Int
    public var x: Int
    public var y: Int
    public var preview: Int
    public var rng: SplitMix64
    public var seed: UInt64
    public var score: Int
    public var lines: Int
    public var pieces: Int
    public var lockResets: Int
    public var gravityLeft: Int
    public var lockLeft: Int?
    public var savedLock: Int?
    public var grounded: Bool
    public var wishAvailable: Bool
    public var wishes: Int
    public var phase: Phase
    public var alive: Bool
    public var rngDraws: Int
    public var clock: Int
    public var locks: [LockMark]
    public var gameID: String
    public var manualMoves: Int
    public var autoLocks: Int
    public var policyChanges: Int
    public var wished: Bool
    public var lastClearedRows: [Int]

    public static func new(seed: UInt64, id: String = UUID().uuidString) -> Game {
        var rng = SplitMix64(state: seed)
        let current = rng.nextShape()
        let preview = rng.nextShape()
        var game = Game.empty(seed: seed, rng: rng, shape: current, preview: preview, id: id)
        game.rngDraws = 0
        game.finishSpawn(resetWish: true)
        return game
    }

    public static func fixture(piece: String, preview: String, rows: [String: String], id: String = "fixture") -> Game {
        let catalog = Catalog.shared
        let shape = catalog.index(piece)!
        let next = catalog.index(preview)!
        var board = Board()
        var colors = [UInt8](repeating: 0, count: Spec.width * Spec.height)
        for (key, text) in rows {
            let y = Int(key)!
            for (x, ch) in text.enumerated() where ch == "#" {
                board.fill(x, y)
                colors[y * Spec.width + x] = 1
            }
        }
        var game = Game.empty(seed: 0, rng: SplitMix64(state: 0), shape: shape, preview: next, id: id)
        game.board = board
        game.colors = colors
        game.phase = .playing
        game.finishSpawn(resetWish: true)
        return game
    }

    static func empty(seed: UInt64, rng: SplitMix64, shape: Int, preview: Int, id: String) -> Game {
        let x = Kinematics.spawnX(piece: shape)
        return Game(
            board: Board(),
            colors: [UInt8](repeating: 0, count: Spec.width * Spec.height),
            shape: shape,
            orientation: 0,
            x: x,
            y: 0,
            preview: preview,
            rng: rng,
            seed: seed,
            score: 0,
            lines: 0,
            pieces: 0,
            lockResets: 0,
            gravityLeft: gravityInterval(lines: 0),
            lockLeft: nil,
            savedLock: nil,
            grounded: false,
            wishAvailable: true,
            wishes: 0,
            phase: .ready,
            alive: true,
            rngDraws: 0,
            clock: 0,
            locks: [],
            gameID: id,
            manualMoves: 0,
            autoLocks: 0,
            policyChanges: 0,
            wished: false,
            lastClearedRows: []
        )
    }

    public var spokenSummary: String {
        let current = Catalog.shared.pieces[shape].name
        let next = Catalog.shared.pieces[preview].name
        return "高度 \(board.maxHeight)，当前 \(current)，预告 \(next)，分数 \(score)"
    }

    public var level: Int { 1 + lines / 8 }
    public var gravityInterval: Int { Game.gravityInterval(lines: lines) }
    public var shapeID: String { Catalog.shared.pieces[shape].id }
    public var previewID: String { Catalog.shared.pieces[preview].id }
    public var occupied: Int { board.filledCount }

    public static func gravityInterval(lines: Int) -> Int {
        let level = 1 + lines / 8
        return max(140, 780 - 55 * (level - 1))
    }

    public func currentCells() -> [Cell] {
        Kinematics.cells(piece: shape, orientation: orientation, x: x, y: y)
    }

    public func legal(piece: Int, orientation: Int, x: Int, y: Int) -> Bool {
        Kinematics.fits(piece: piece, orientation: orientation, x: x, y: y, board: board)
    }

    public var canDrop: Bool {
        Kinematics.fits(piece: shape, orientation: orientation, x: x, y: y + 1, board: board)
    }

    public func ghostY() -> Int {
        Kinematics.dropY(piece: shape, orientation: orientation, x: x, y: y, board: board)
    }

    @discardableResult
    public mutating func apply(_ command: Command, manual: Bool = true) -> StepEffect {
        if command == .pause {
            guard phase == .playing || phase == .ready else { return StepEffect(invalid: true) }
            phase = .paused
            return StepEffect()
        }
        if command == .resume {
            guard phase == .paused else { return StepEffect(invalid: true) }
            phase = alive ? .playing : .ended
            return StepEffect()
        }
        if phase == .ended || !alive { return StepEffect(invalid: true, gameOver: true) }
        if phase == .paused { return StepEffect(invalid: true) }
        if phase == .ready { phase = .playing }
        switch command {
        case .left: return shift(-1, manual: manual)
        case .right: return shift(1, manual: manual)
        case .down: return softDrop(manual: manual)
        case .cw: return turn(clockwise: true, manual: manual)
        case .ccw: return turn(clockwise: false, manual: manual)
        case .hardDrop: return hardDrop(manual: manual)
        case .pause, .resume: return StepEffect()
        }
    }

    /// Replaces the active piece at its spawn. Returns false when that spawn is blocked.
    @discardableResult
    public mutating func replaceActive(shape newShape: Int) -> Bool {
        guard wishAvailable, alive, phase == .playing || phase == .ready else { return false }
        let sx = Kinematics.spawnX(piece: newShape)
        guard Kinematics.fits(piece: newShape, orientation: 0, x: sx, y: 0, board: board) else { return false }
        if phase == .ready { phase = .playing }
        shape = newShape
        orientation = 0
        x = sx
        y = 0
        wishAvailable = false
        wishes += 1
        wished = true
        lockResets = 0
        savedLock = nil
        lockLeft = nil
        gravityLeft = gravityInterval
        grounded = !canDrop
        if grounded { lockLeft = 360 }
        return true
    }

    public mutating func advance(milliseconds: Int) {
        guard phase == .playing, alive else { return }
        var left = min(max(milliseconds, 0), 100)
        while left > 0 && phase == .playing && alive {
            if grounded {
                let remain = lockLeft ?? 360
                if left >= remain {
                    left -= remain
                    clock += remain
                    lockActive(byAuto: false)
                } else {
                    lockLeft = remain - left
                    clock += left
                    left = 0
                }
            } else {
                if left >= gravityLeft {
                    left -= gravityLeft
                    clock += gravityLeft
                    gravityLeft = gravityInterval
                    if canDrop {
                        y += 1
                        if !canDrop { land(fresh: savedLock == nil && lockLeft == nil) }
                    } else {
                        land(fresh: true)
                    }
                } else {
                    gravityLeft -= left
                    clock += left
                    left = 0
                }
            }
        }
    }

    public mutating func simulate(totalMs: Int, slice: Int, inputs: [(time: Int, seq: Int, command: Command)]) {
        let sorted = inputs.enumerated().sorted { lhs, rhs in
            if lhs.element.time != rhs.element.time { return lhs.element.time < rhs.element.time }
            if lhs.element.seq != rhs.element.seq { return lhs.element.seq < rhs.element.seq }
            return lhs.offset < rhs.offset
        }.map(\.element)
        var now = 0
        var index = 0
        while now < totalMs {
            let boundary = min(now + max(slice, 1), totalMs)
            while index < sorted.count && sorted[index].time <= boundary {
                let stamp = sorted[index].time
                let dt = stamp - now
                if dt > 0 { advance(milliseconds: dt) }
                now = stamp
                let effect = apply(sorted[index].command)
                index += 1
                if effect.locked {
                    while index < sorted.count && sorted[index].time == stamp { index += 1 }
                }
            }
            if now < boundary {
                advance(milliseconds: boundary - now)
                now = boundary
            }
        }
    }

    public func invariantError() -> String? {
        if board.rows.contains(where: { $0 > Spec.fullRow || $0 == Spec.fullRow }) {
            return "locked row full or dirty"
        }
        let active = currentCells()
        if alive && phase != .ended {
            for cell in active {
                if cell.x < 0 || cell.x >= Spec.width || cell.y < 0 || cell.y >= Spec.height { return "active outside" }
                if board.occupied(cell.x, cell.y) { return "active overlap" }
            }
        }
        if colors.count != Spec.width * Spec.height { return "color size" }
        return nil
    }

    private mutating func shift(_ dx: Int, manual: Bool) -> StepEffect {
        guard legal(piece: shape, orientation: orientation, x: x + dx, y: y) else { return StepEffect(invalid: true) }
        let was = grounded
        x += dx
        if manual { manualMoves += 1 }
        settle(wasGrounded: was, refreshes: true)
        return StepEffect()
    }

    private mutating func softDrop(manual: Bool) -> StepEffect {
        guard canDrop else { return StepEffect(invalid: true) }
        let was = grounded
        y += 1
        gravityLeft = gravityInterval
        if manual { manualMoves += 1 }
        settle(wasGrounded: was, refreshes: false)
        return StepEffect()
    }

    private mutating func turn(clockwise: Bool, manual: Bool) -> StepEffect {
        guard let turned = Kinematics.rotate(
            piece: shape, orientation: orientation, x: x, y: y, board: board, clockwise: clockwise
        ) else { return StepEffect(invalid: true) }
        let was = grounded
        orientation = turned.orientation
        x = turned.x
        y = turned.y
        if manual { manualMoves += 1 }
        settle(wasGrounded: was, refreshes: true)
        return StepEffect()
    }

    private mutating func hardDrop(manual: Bool) -> StepEffect {
        y = Kinematics.dropY(piece: shape, orientation: orientation, x: x, y: y, board: board)
        if manual { manualMoves += 1 }
        let lines = lockActive(byAuto: !manual)
        return StepEffect(locked: true, lines: lines, gameOver: !alive)
    }

    @discardableResult
    private mutating func lockActive(byAuto: Bool) -> Int {
        let placed = currentCells()
        for cell in placed {
            board.fill(cell.x, cell.y)
            colors[cell.y * Spec.width + cell.x] = UInt8(shape + 1)
        }
        var keptRows: [UInt16] = []
        var keptColors: [[UInt8]] = []
        var cleared = 0
        var clearedRows: [Int] = []
        for y in 0..<Spec.height {
            if board.rows[y] == Spec.fullRow {
                cleared += 1
                clearedRows.append(y)
            } else {
                keptRows.append(board.rows[y])
                keptColors.append(Array(colors[(y * Spec.width)..<((y + 1) * Spec.width)]))
            }
        }
        var next = Board()
        var nextColors = [UInt8](repeating: 0, count: Spec.width * Spec.height)
        let pad = Spec.height - keptRows.count
        for (offset, row) in keptRows.enumerated() {
            next.rows[pad + offset] = row
            for x in 0..<Spec.width {
                nextColors[(pad + offset) * Spec.width + x] = keptColors[offset][x]
            }
        }
        board = next
        colors = nextColors
        lastClearedRows = clearedRows
        score += 50 * cleared * (cleared + 1)
        lines += cleared
        pieces += 1
        if byAuto { autoLocks += 1 }
        spawnNext()
        locks.append(LockMark(time: clock, preview: preview, score: score, lines: lines, board: board.checksum))
        return cleared
    }

    private mutating func spawnNext() {
        shape = preview
        orientation = 0
        x = Kinematics.spawnX(piece: shape)
        y = 0
        wishAvailable = true
        lockResets = 0
        savedLock = nil
        lockLeft = nil
        grounded = false
        if !Kinematics.fits(piece: shape, orientation: 0, x: x, y: 0, board: board) {
            alive = false
            phase = .ended
            return
        }
        preview = rng.nextShape()
        rngDraws += 1
        gravityLeft = gravityInterval
        finishGroundCheck()
    }

    private mutating func finishSpawn(resetWish: Bool) {
        x = Kinematics.spawnX(piece: shape)
        y = 0
        orientation = 0
        if resetWish { wishAvailable = true }
        if !Kinematics.fits(piece: shape, orientation: 0, x: x, y: 0, board: board) {
            alive = false
            phase = .ended
            return
        }
        gravityLeft = gravityInterval
        finishGroundCheck()
    }

    private mutating func finishGroundCheck() {
        grounded = !canDrop
        lockLeft = grounded ? 360 : nil
        savedLock = nil
        lockResets = 0
    }

    private mutating func land(fresh: Bool) {
        grounded = true
        if let saved = savedLock {
            lockLeft = saved
            savedLock = nil
        } else if fresh || lockLeft == nil {
            lockLeft = 360
        }
    }

    private mutating func settle(wasGrounded: Bool, refreshes: Bool) {
        let nowGrounded = !canDrop
        if nowGrounded {
            if !wasGrounded {
                if let saved = savedLock {
                    lockLeft = saved
                    savedLock = nil
                } else {
                    lockLeft = 360
                }
            } else if refreshes && lockResets < 6 {
                lockLeft = 360
                lockResets += 1
            }
            grounded = true
        } else {
            if wasGrounded {
                savedLock = lockLeft
                lockLeft = nil
            }
            grounded = false
        }
    }
}

public enum RunCategory: String, Sendable, Codable {
    case manual, auto, wish, mixed

    public static func classify(wishes: Int, autoLocks: Int, manualMoves: Int, policyChanges: Int) -> RunCategory {
        if wishes > 0 { return .wish }
        if autoLocks > 0 && manualMoves == 0 && policyChanges == 0 { return .auto }
        if autoLocks == 0 && wishes == 0 { return .manual }
        return .mixed
    }
}

public struct RunSummary: Sendable, Codable, Equatable {
    public var id: String
    public var score: Int
    public var lines: Int
    public var pieces: Int
    public var wishes: Int
    public var autoLocks: Int
    public var category: RunCategory
    public var policy: String
    public var seed: String

    public init(game: Game, policy: String) {
        id = game.gameID
        score = game.score
        lines = game.lines
        pieces = game.pieces
        wishes = game.wishes
        autoLocks = game.autoLocks
        category = RunCategory.classify(
            wishes: game.wishes,
            autoLocks: game.autoLocks,
            manualMoves: game.manualMoves,
            policyChanges: game.policyChanges
        )
        self.policy = policy
        seed = Hex.encode(game.seed)
    }
}

public struct RecordBook: Sendable, Codable, Equatable {
    public var recent: [RunSummary]
    public var best: [String: RunSummary]

    public init(recent: [RunSummary] = [], best: [String: RunSummary] = [:]) {
        self.recent = recent
        self.best = best
    }

    public mutating func record(_ summary: RunSummary) {
        if let index = recent.firstIndex(where: { $0.id == summary.id }) {
            recent[index] = summary
        } else {
            recent.append(summary)
        }
        if recent.count > 50 { recent.removeFirst(recent.count - 50) }
        let key = summary.category.rawValue
        if let old = best[key] {
            if summary.score > old.score { best[key] = summary }
        } else {
            best[key] = summary
        }
    }
}

public struct SavedGame: Sendable, Codable, Equatable {
    public var schema: Int
    public var rulesVersion: Int
    public var game: Game
    public var modelID: String

    public init(game: Game, modelID: String) {
        schema = Spec.schema
        rulesVersion = Catalog.shared.version
        self.game = game
        self.modelID = modelID
    }

    public static func decode(_ data: Data) throws -> SavedGame {
        let saved = try JSONDecoder().decode(SavedGame.self, from: data)
        guard saved.schema == Spec.schema, saved.rulesVersion == Catalog.shared.version else {
            throw SaveError.unsupported
        }
        guard saved.game.board.rows.count == Spec.height else { throw SaveError.corrupt }
        guard saved.game.colors.count == Spec.width * Spec.height else { throw SaveError.corrupt }
        let pieceCount = Catalog.shared.pieces.count
        guard (0..<pieceCount).contains(saved.game.shape), (0..<pieceCount).contains(saved.game.preview) else { throw SaveError.corrupt }
        return saved
    }
}

public enum SaveError: Error {
    case corrupt, unsupported
}
