import Foundation
import StarCore

public enum Move: String, Sendable, Equatable, Codable, CaseIterable {
    case left, right, cw, ccw

    public var command: Command {
        switch self {
        case .left: return .left
        case .right: return .right
        case .cw: return .cw
        case .ccw: return .ccw
        }
    }
}

public struct Placement: Sendable, Equatable {
    public var shape: Int
    public var orientation: Int
    public var x: Int
    public var y: Int
    public var moves: [Move]
    public var board: Board
    public var lines: Int
    public var dead: Bool
    public var holes: Int
    public var maxHeight: Int
    public var bumpiness: Int
    public var heightSum: Int
    public var reward: Float
    public var features: [Float]
    public var q: Float

    public init(shape: Int, orientation: Int, x: Int, y: Int, moves: [Move], board: Board, lines: Int, dead: Bool, holes: Int, maxHeight: Int, bumpiness: Int, heightSum: Int, reward: Float, features: [Float], q: Float) {
        self.shape = shape
        self.orientation = orientation
        self.x = x
        self.y = y
        self.moves = moves
        self.board = board
        self.lines = lines
        self.dead = dead
        self.holes = holes
        self.maxHeight = maxHeight
        self.bumpiness = bumpiness
        self.heightSum = heightSum
        self.reward = reward
        self.features = features
        self.q = q
    }

    public var shapeID: String { Catalog.shared.pieces[shape].name }
    public var shapeKey: String { Catalog.shared.pieces[shape].id }
}

public enum Search {
    public static func auto(board: Board, piece: Int, orientation: Int, x: Int, y: Int, preview: Int) -> [Placement] {
        nodes(board: board, piece: piece, orientation: orientation, x: x, y: y, preview: preview)
    }

    public static func wish(board: Board, preview: Int) -> [Placement] {
        var all: [Placement] = []
        for piece in 0..<Catalog.shared.pieces.count {
            let x = Kinematics.spawnX(piece: piece)
            guard Kinematics.fits(piece: piece, orientation: 0, x: x, y: 0, board: board) else { continue }
            all.append(contentsOf: nodes(board: board, piece: piece, orientation: 0, x: x, y: 0, preview: preview))
        }
        return all
    }

    private static func nodes(board: Board, piece: Int, orientation: Int, x: Int, y: Int, preview: Int) -> [Placement] {
        struct Node {
            var orientation: Int
            var x: Int
            var y: Int
            var moves: [Move]
        }
        var queue: [Node] = [Node(orientation: orientation, x: x, y: y, moves: [])]
        var seen = Set<Int>()
        seen.insert(key(x, y, orientation))
        var bestByLock: [String: Placement] = [:]
        var head = 0
        while head < queue.count && seen.count <= 36 {
            let node = queue[head]
            head += 1
            let dropped = Kinematics.dropY(piece: piece, orientation: node.orientation, x: node.x, y: node.y, board: board)
            let locked = Kinematics.lock(board: board, piece: piece, orientation: node.orientation, x: node.x, y: dropped)
            let placement = make(
                shape: piece,
                orientation: node.orientation,
                x: node.x,
                y: dropped,
                moves: node.moves,
                board: locked.board,
                lines: locked.lines,
                cells: locked.cells,
                preview: preview
            )
            let lockKey = locked.cells.map { "\($0.x),\($0.y)" }.sorted().joined(separator: ";")
            if let old = bestByLock[lockKey] {
                if betterPath(placement, old) { bestByLock[lockKey] = placement }
            } else {
                bestByLock[lockKey] = placement
            }
            if seen.count >= 36 { continue }
            for move in Move.allCases {
                let next: Node?
                switch move {
                case .left, .right:
                    let nx = node.x + (move == .left ? -1 : 1)
                    if Kinematics.fits(piece: piece, orientation: node.orientation, x: nx, y: node.y, board: board) {
                        next = Node(orientation: node.orientation, x: nx, y: node.y, moves: node.moves + [move])
                    } else {
                        next = nil
                    }
                case .cw, .ccw:
                    if let turned = Kinematics.rotate(
                        piece: piece,
                        orientation: node.orientation,
                        x: node.x,
                        y: node.y,
                        board: board,
                        clockwise: move == .cw
                    ) {
                        next = Node(orientation: turned.orientation, x: turned.x, y: turned.y, moves: node.moves + [move])
                    } else {
                        next = nil
                    }
                }
                guard let next else { continue }
                let id = key(next.x, next.y, next.orientation)
                if seen.contains(id) || seen.count >= 36 { continue }
                seen.insert(id)
                queue.append(next)
            }
        }
        return bestByLock.keys.sorted().compactMap { bestByLock[$0] }
    }

    private static func key(_ x: Int, _ y: Int, _ orientation: Int) -> Int {
        (orientation << 16) ^ ((y & 0xFF) << 8) ^ (x & 0xFF)
    }

    private static func betterPath(_ a: Placement, _ b: Placement) -> Bool {
        if a.moves.count != b.moves.count { return a.moves.count < b.moves.count }
        return lex(a.moves, b.moves)
    }

    private static func lex(_ a: [Move], _ b: [Move]) -> Bool {
        let order: [Move: Int] = [.left: 0, .right: 1, .cw: 2, .ccw: 3]
        for (lhs, rhs) in zip(a, b) {
            let d = order[lhs]! - order[rhs]!
            if d != 0 { return d < 0 }
        }
        return false
    }

    private static func make(
        shape: Int,
        orientation: Int,
        x: Int,
        y: Int,
        moves: [Move],
        board: Board,
        lines: Int,
        cells: [Cell],
        preview: Int
    ) -> Placement {
        _ = cells
        let dead = !Kinematics.canSpawn(piece: preview, board: board)
        let stats = BoardStats.measure(board)
        let lineReward = Float(lines * (lines + 1)) / 2
        let reward = lineReward - (dead ? 8 : 0)
        return Placement(
            shape: shape,
            orientation: orientation,
            x: x,
            y: y,
            moves: moves,
            board: board,
            lines: lines,
            dead: dead,
            holes: stats.holeCount,
            maxHeight: stats.maxHeight,
            bumpiness: stats.bumpiness,
            heightSum: stats.heightSum,
            reward: reward,
            features: Features.encode(board: board, preview: preview),
            q: reward
        )
    }
}

public enum Features {
    public static func encode(board: Board, preview: Int) -> [Float] {
        let stats = BoardStats.measure(board)
        var values = [Float](repeating: 0, count: Spec.features)
        for x in 0..<Spec.width {
            values[x] = Float(stats.heights[x]) / 16
            values[9 + x] = Float(stats.holes[x]) / 16
        }
        values[18] = Float(stats.maxHeight) / 16
        values[19] = Float(stats.bumpiness) / 128
        values[20] = Float(stats.filled) / 144
        values[21] = Float(stats.almost) / 16
        if (0..<Catalog.shared.pieces.count).contains(preview) { values[22 + preview] = 1 }
        return values
    }
}

public enum Decide {
    public static func scaled(_ value: Float) -> Int {
        Int((Double(value) * 10_000).rounded())
    }

    public static func heuristic(_ placement: Placement) -> Float {
        let lineReward = Float(placement.lines * (placement.lines + 1)) / 2
        return 4 * lineReward
            - 0.40 * Float(placement.heightSum)
            - 1.8 * Float(placement.holes)
            - 0.22 * Float(placement.bumpiness)
            - 0.35 * Float(placement.maxHeight)
            - (placement.dead ? 8 : 0)
    }

    public static func auto(_ placements: [Placement], score: (Placement) -> Float) -> Placement? {
        guard !placements.isEmpty else { return nil }
        let safe = placements.contains(where: { !$0.dead }) ? placements.filter { !$0.dead } : placements
        return safe.max { !autoBetter($0, $1, score: score) }
    }

    public static func wish(_ placements: [Placement], score: (Placement) -> Float) -> Placement? {
        placements.max { !wishBetter($0, $1, score: score) }
    }

    public static func autoBetter(_ a: Placement, _ b: Placement, score: (Placement) -> Float) -> Bool {
        compare(a, b, keys: [
            scaled(score(a)), scaled(score(b)),
        ], then: { lhs, rhs in
            if lhs.lines != rhs.lines { return lhs.lines > rhs.lines }
            if lhs.holes != rhs.holes { return lhs.holes < rhs.holes }
            if lhs.maxHeight != rhs.maxHeight { return lhs.maxHeight < rhs.maxHeight }
            if lhs.moves.count != rhs.moves.count { return lhs.moves.count < rhs.moves.count }
            if lhs.orientation != rhs.orientation { return lhs.orientation < rhs.orientation }
            if lhs.x != rhs.x { return lhs.x < rhs.x }
            return pathLess(lhs.moves, rhs.moves)
        })
    }

    public static func wishBetter(_ a: Placement, _ b: Placement, score: (Placement) -> Float) -> Bool {
        let liveA = a.dead ? 0 : 1
        let liveB = b.dead ? 0 : 1
        if liveA != liveB { return liveA > liveB }
        if a.lines != b.lines { return a.lines > b.lines }
        let qa = scaled(score(a))
        let qb = scaled(score(b))
        if qa != qb { return qa > qb }
        if a.shape != b.shape { return a.shape < b.shape }
        if a.holes != b.holes { return a.holes < b.holes }
        if a.maxHeight != b.maxHeight { return a.maxHeight < b.maxHeight }
        if a.moves.count != b.moves.count { return a.moves.count < b.moves.count }
        if a.orientation != b.orientation { return a.orientation < b.orientation }
        if a.x != b.x { return a.x < b.x }
        return pathLess(a.moves, b.moves)
    }

    private static func compare(_ a: Placement, _ b: Placement, keys: [Int], then: (Placement, Placement) -> Bool) -> Bool {
        if keys[0] != keys[1] { return keys[0] > keys[1] }
        return then(a, b)
    }

    public static func pathLess(_ a: [Move], _ b: [Move]) -> Bool {
        let order: [Move: Int] = [.left: 0, .right: 1, .cw: 2, .ccw: 3]
        for pair in zip(a, b) {
            let delta = order[pair.0]! - order[pair.1]!
            if delta != 0 { return delta < 0 }
        }
        return a.count < b.count
    }
}

public struct PlanToken: Sendable, Equatable, Codable {
    public var gameID: String
    public var pieceIndex: Int
    public var boardVersion: Int
    public var pose: String
    public var controlVersion: Int
    public var request: Int
}

public struct PlanGate: Sendable, Equatable {
    public private(set) var version = 0
    public private(set) var request = 0
    public init() {}

    public mutating func bump() -> Int {
        version += 1
        request += 1
        return version
    }

    public mutating func nextRequest() -> Int {
        request += 1
        return request
    }

    public func accepts(_ token: PlanToken) -> Bool {
        token.controlVersion == version
    }
}

public struct WishTransaction: Sendable, Equatable {
    public var pending = false
    public private(set) var committed = 0
    public init() {}

    public mutating func begin() { pending = true }
    public mutating func commit() {
        guard pending else { return }
        pending = false
        committed += 1
    }
    public mutating func rollback() { pending = false }
}
