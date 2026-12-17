import Foundation

public struct ReplayEvent: Sendable, Equatable, Codable {
    public var time: Int
    public var action: String
    public var wishID: String?
    public var auto: Bool
    public var board: String?

    public init(time: Int, action: String, wishID: String? = nil, auto: Bool, board: String? = nil) {
        self.time = time
        self.action = action
        self.wishID = wishID
        self.auto = auto
        self.board = board
    }
}

public struct ReplayOrigin: Sendable, Equatable, Codable {
    public var seed: UInt64
    public var gameID: String
    public var board: Board
    public var colors: [UInt8]
    public var shape: Int
    public var orientation: Int
    public var x: Int
    public var y: Int
    public var preview: Int
    public var rngState: UInt64
    public var score: Int
    public var lines: Int
    public var pieces: Int
    public var phase: Phase
    public var alive: Bool
    public var clock: Int
    public var wishAvailable: Bool
    public var wishes: Int
    public var wished: Bool
    public var gravityLeft: Int
    public var lockLeft: Int?
    public var savedLock: Int?
    public var grounded: Bool
    public var lockResets: Int
    public var rngDraws: Int
    public var manualMoves: Int
    public var autoLocks: Int
    public var policyChanges: Int

    public init(_ game: Game) {
        seed = game.seed
        gameID = game.gameID
        board = game.board
        colors = game.colors
        shape = game.shape
        orientation = game.orientation
        x = game.x
        y = game.y
        preview = game.preview
        rngState = game.rng.state
        score = game.score
        lines = game.lines
        pieces = game.pieces
        phase = game.phase
        alive = game.alive
        clock = game.clock
        wishAvailable = game.wishAvailable
        wishes = game.wishes
        wished = game.wished
        gravityLeft = game.gravityLeft
        lockLeft = game.lockLeft
        savedLock = game.savedLock
        grounded = game.grounded
        lockResets = game.lockResets
        rngDraws = game.rngDraws
        manualMoves = game.manualMoves
        autoLocks = game.autoLocks
        policyChanges = game.policyChanges
    }

    public func restore() -> Game {
        var game = Game.empty(seed: seed, rng: SplitMix64(state: rngState), shape: shape, preview: preview, id: gameID)
        game.board = board
        game.colors = colors
        game.orientation = orientation
        game.x = x
        game.y = y
        game.score = score
        game.lines = lines
        game.pieces = pieces
        game.phase = phase
        game.alive = alive
        game.clock = clock
        game.wishAvailable = wishAvailable
        game.wishes = wishes
        game.wished = wished
        game.gravityLeft = gravityLeft
        game.lockLeft = lockLeft
        game.savedLock = savedLock
        game.grounded = grounded
        game.lockResets = lockResets
        game.rngDraws = rngDraws
        game.manualMoves = manualMoves
        game.autoLocks = autoLocks
        game.policyChanges = policyChanges
        return game
    }
}

public struct ReplayTape: Sendable, Equatable, Codable {
    public var seed: UInt64
    public var fragment: Bool
    public var origin: ReplayOrigin
    public var events: [ReplayEvent]

    public init(game: Game) {
        seed = game.seed
        fragment = false
        origin = ReplayOrigin(game)
        events = []
    }

    public mutating func accept(clock: Int, action: String, wishID: String?, auto: Bool, board: String?, pieces: Int, game: Game) {
        events.append(ReplayEvent(time: clock, action: action, wishID: wishID, auto: auto, board: board))
        if pieces > 0, pieces % 2000 == 0, board != nil {
            fragment = true
            origin = ReplayOrigin(game)
            events = []
        }
    }

    /// Replays accepted events from the stored snapshot. Does not call a model or write records.
    public func playback() -> Game {
        var game = origin.restore()
        for event in events {
            if event.time > game.clock {
                game.advance(milliseconds: event.time - game.clock)
            }
            if let wishID = event.wishID, let index = Catalog.shared.index(wishID) {
                _ = game.replaceActive(shape: index)
            }
            if let command = Command(rawValue: event.action) {
                _ = game.apply(command, manual: !event.auto)
            }
        }
        return game
    }
}
