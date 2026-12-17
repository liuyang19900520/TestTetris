import Foundation

public enum PadDirection: String, Sendable, Equatable {
    case left, right, up, down

    public var command: Command {
        switch self {
        case .left: return .left
        case .right: return .right
        case .up: return .hardDrop
        case .down: return .down
        }
    }

    public init?(_ command: Command) {
        switch command {
        case .left: self = .left
        case .right: self = .right
        case .hardDrop: self = .up
        case .down: self = .down
        case .cw, .ccw, .pause, .resume: return nil
        }
    }
}

public enum PadSteer {
    /// Dead zone is a 9 pt radius. The larger axis wins. Equal axes keep the previous direction, and the first equal sample does not fire.
    public static func resolve(dx: Double, dy: Double, previous: PadDirection?, deadRadius: Double = 9) -> PadDirection? {
        if dx * dx + dy * dy < deadRadius * deadRadius { return nil }
        if abs(dx) == abs(dy) { return previous }
        if abs(dx) > abs(dy) { return dx < 0 ? .left : .right }
        return dy < 0 ? .up : .down
    }
}
