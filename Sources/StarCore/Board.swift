import Foundation

public struct Board: Sendable, Equatable, Hashable, Codable {
    public var rows: [UInt16]

    public init(rows: [UInt16]? = nil) {
        if let rows {
            precondition(rows.count == Spec.height)
            self.rows = rows
        } else {
            self.rows = Array(repeating: 0, count: Spec.height)
        }
    }

    public func occupied(_ x: Int, _ y: Int) -> Bool {
        guard (0..<Spec.width).contains(x), (0..<Spec.height).contains(y) else { return true }
        return rows[y] & (UInt16(1) << x) != 0
    }

    public mutating func fill(_ x: Int, _ y: Int) {
        rows[y] |= UInt16(1) << x
    }

    public var filledCount: Int {
        rows.reduce(0) { $0 + $1.nonzeroBitCount }
    }

    public func rowText(_ y: Int) -> String {
        var text = ""
        for x in 0..<Spec.width {
            text.append(occupied(x, y) ? "#" : ".")
        }
        return text
    }

    public var checksum: String {
        rows.map { String(format: "%03x", $0) }.joined()
    }

    public var maxHeight: Int {
        for y in rows.indices where rows[y] != 0 {
            return Spec.height - y
        }
        return 0
    }
}

public enum Kinematics {
    public static func cells(piece: Int, orientation: Int, x: Int, y: Int, catalog: Catalog = .shared) -> [Cell] {
        catalog.pieces[piece].orientations[orientation].map { Cell(x: $0.x + x, y: $0.y + y) }
    }

    public static func fits(piece: Int, orientation: Int, x: Int, y: Int, board: Board, catalog: Catalog = .shared) -> Bool {
        for cell in cells(piece: piece, orientation: orientation, x: x, y: y, catalog: catalog) {
            if cell.x < 0 || cell.x >= Spec.width || cell.y < 0 || cell.y >= Spec.height { return false }
            if board.occupied(cell.x, cell.y) { return false }
        }
        return true
    }

    public static func spawnX(piece: Int, orientation: Int = 0, catalog: Catalog = .shared) -> Int {
        (Spec.width - catalog.pieces[piece].widths[orientation]) / 2
    }

    public static func canSpawn(piece: Int, board: Board, catalog: Catalog = .shared) -> Bool {
        fits(piece: piece, orientation: 0, x: spawnX(piece: piece, catalog: catalog), y: 0, board: board, catalog: catalog)
    }

    public static func rotate(piece: Int, orientation: Int, x: Int, y: Int, board: Board, clockwise: Bool, catalog: Catalog = .shared) -> (orientation: Int, x: Int, y: Int)? {
        let source = cells(piece: piece, orientation: orientation, x: x, y: y, catalog: catalog)
        let turned = clockwise ? rotateCW(source) : rotateCCW(source)
        guard let matched = match(absolute: turned, piece: piece, catalog: catalog) else { return nil }
        for kick in [0, -1, 1, -2, 2] {
            let nx = matched.x + kick
            if fits(piece: piece, orientation: matched.orientation, x: nx, y: matched.y, board: board, catalog: catalog) {
                return (matched.orientation, nx, matched.y)
            }
        }
        return nil
    }

    public static func dropY(piece: Int, orientation: Int, x: Int, y: Int, board: Board, catalog: Catalog = .shared) -> Int {
        var yy = y
        while fits(piece: piece, orientation: orientation, x: x, y: yy + 1, board: board, catalog: catalog) {
            yy += 1
        }
        return yy
    }

    public static func lock(board: Board, piece: Int, orientation: Int, x: Int, y: Int, catalog: Catalog = .shared) -> (board: Board, lines: Int, cells: [Cell]) {
        var next = board
        let placed = cells(piece: piece, orientation: orientation, x: x, y: y, catalog: catalog)
        for cell in placed { next.fill(cell.x, cell.y) }
        var kept: [UInt16] = []
        kept.reserveCapacity(Spec.height)
        var lines = 0
        for row in next.rows {
            if row == Spec.fullRow { lines += 1 } else { kept.append(row) }
        }
        var cleared = Board()
        let pad = Spec.height - kept.count
        for (offset, row) in kept.enumerated() { cleared.rows[pad + offset] = row }
        return (cleared, lines, placed)
    }

    static func rotateCW(_ cells: [Cell]) -> [Cell] {
        let u = cells.map(\.x).min()!
        let v = cells.map(\.y).min()!
        let h = cells.map(\.y).max()! - v + 1
        return cells.map { Cell(x: u + h - 1 - ($0.y - v), y: v + ($0.x - u)) }
    }

    static func rotateCCW(_ cells: [Cell]) -> [Cell] {
        let u = cells.map(\.x).min()!
        let v = cells.map(\.y).min()!
        let maxX = cells.map(\.x).max()!
        return cells.map { Cell(x: u + ($0.y - v), y: v + maxX - $0.x) }
    }

    static func match(absolute: [Cell], piece: Int, catalog: Catalog) -> (orientation: Int, x: Int, y: Int)? {
        guard let ax = absolute.map(\.x).min(), let ay = absolute.map(\.y).min() else { return nil }
        let norm = Set(absolute.map { Cell(x: $0.x - ax, y: $0.y - ay) })
        for (orientation, cells) in catalog.pieces[piece].orientations.enumerated() where Set(cells) == norm {
            return (orientation, ax, ay)
        }
        return nil
    }
}

public struct ColumnStats: Sendable, Equatable {
    public var heights: [Int]
    public var holes: [Int]
    public var maxHeight: Int
    public var bumpiness: Int
    public var filled: Int
    public var almost: Int

    public var holeCount: Int { holes.reduce(0, +) }
    public var heightSum: Int { heights.reduce(0, +) }
}

public enum BoardStats {
    public static func measure(_ board: Board) -> ColumnStats {
        var heights = Array(repeating: 0, count: Spec.width)
        var holes = Array(repeating: 0, count: Spec.width)
        var filled = 0
        for x in 0..<Spec.width {
            var seen = false
            for y in 0..<Spec.height {
                if board.occupied(x, y) {
                    if !seen {
                        heights[x] = Spec.height - y
                        seen = true
                    }
                    filled += 1
                } else if seen {
                    holes[x] += 1
                }
            }
        }
        var bump = 0
        for x in 0..<(Spec.width - 1) { bump += abs(heights[x] - heights[x + 1]) }
        let almost = board.rows.reduce(0) { $0 + ($1.nonzeroBitCount == 8 ? 1 : 0) }
        return ColumnStats(
            heights: heights,
            holes: holes,
            maxHeight: heights.max() ?? 0,
            bumpiness: bump,
            filled: filled,
            almost: almost
        )
    }
}
