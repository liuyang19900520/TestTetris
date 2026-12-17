import CryptoKit
import Foundation

public enum Spec {
    public static let width = 9
    public static let height = 16
    public static let gamma: Float = 0.97
    public static let features = 29
    public static let hidden = 32
    public static let fullRow: UInt16 = 0x1FF
    public static let schema = 1
}

public struct PieceKind: Sendable, Equatable {
    public var id: String
    public var name: String
    public var index: Int
    public var orientations: [[Cell]]
    public var widths: [Int]
    public var heights: [Int]

    public var cellCount: Int { orientations[0].count }
}

public struct Cell: Sendable, Equatable, Hashable, Codable {
    public var x: Int
    public var y: Int
    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

public struct Catalog: Sendable {
    public var pieces: [PieceKind]
    public var rulesSHA256: String
    public var gamma: Float
    public var version: Int

    public static let shared: Catalog = {
        let url = Bundle.module.url(forResource: "rules-v1", withExtension: "json")!
        let data = try! Data(contentsOf: url)
        return try! Catalog.load(data)
    }()

    public func piece(_ id: String) -> PieceKind? {
        pieces.first { $0.id == id }
    }

    public func index(_ id: String) -> Int? {
        pieces.firstIndex { $0.id == id }
    }

    public static func load(_ data: Data) throws -> Catalog {
        let file = try JSONDecoder().decode(RulesFile.self, from: data)
        precondition(file.width == Spec.width && file.height == Spec.height)
        precondition(file.shapes.count == 7)
        precondition(file.features == Spec.features && file.hidden == Spec.hidden)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let pieces = file.shapes.enumerated().map { index, shape in
            let base = normalize(cells(from: shape.rows))
            var oris: [[Cell]] = []
            var cursor = base
            for _ in 0..<4 {
                if !oris.contains(where: { same($0, cursor) }) {
                    oris.append(cursor.sorted { $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y })
                }
                cursor = rotateCW(cursor)
            }
            let widths = oris.map { ($0.map(\.x).max() ?? 0) + 1 }
            let heights = oris.map { ($0.map(\.y).max() ?? 0) + 1 }
            return PieceKind(id: shape.id, name: shape.name, index: index, orientations: oris, widths: widths, heights: heights)
        }
        return Catalog(pieces: pieces, rulesSHA256: digest, gamma: Float(file.gamma), version: file.version)
    }

    static func cells(from rows: [String]) -> [Cell] {
        var out: [Cell] = []
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch == "#" {
                out.append(Cell(x: x, y: y))
            }
        }
        return out
    }

    static func normalize(_ cells: [Cell]) -> [Cell] {
        guard let minX = cells.map(\.x).min(), let minY = cells.map(\.y).min() else { return [] }
        return cells.map { Cell(x: $0.x - minX, y: $0.y - minY) }
    }

    static func rotateCW(_ cells: [Cell]) -> [Cell] {
        let norm = normalize(cells)
        let h = (norm.map(\.y).max() ?? 0) + 1
        return normalize(norm.map { Cell(x: h - 1 - $0.y, y: $0.x) })
    }

    static func same(_ a: [Cell], _ b: [Cell]) -> Bool {
        Set(a) == Set(b)
    }
}

private struct RulesFile: Codable {
    var version: Int
    var width: Int
    var height: Int
    var shapes: [ShapeFile]
    var gamma: Double
    var features: Int
    var hidden: Int
}

private struct ShapeFile: Codable {
    var id: String
    var name: String
    var rows: [String]
}

public struct SplitMix64: Sendable, Equatable, Codable {
    public var state: UInt64
    public init(state: UInt64) { self.state = state }

    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Highest 3 bits are uniform on 0...7. Values at or above the piece count are discarded, so seven classic pieces stay uniform.
    public mutating func nextShape() -> Int {
        let count = Catalog.shared.pieces.count
        while true {
            let bucket = Int(next() >> 61)
            if bucket < count { return bucket }
        }
    }

    /// Uniform in [0, 1).
    public mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}

public enum Hex {
    public static func encode(_ value: UInt64) -> String {
        String(format: "%016llx", value)
    }

    public static func decode(_ text: String) -> UInt64? {
        UInt64(text, radix: 16)
    }
}
