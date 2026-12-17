import Foundation

public struct Box: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var minSide: Double { min(width, height) }

    public func intersects(_ other: Box) -> Bool {
        x < other.maxX && maxX > other.x && y < other.maxY && maxY > other.y
    }

    public func contains(_ other: Box) -> Bool {
        other.x >= x && other.y >= y && other.maxX <= maxX + 0.01 && other.maxY <= maxY + 0.01
    }
}

public struct ConsoleMetrics: Equatable, Sendable {
    public var shell: Box
    public var screen: Box
    public var board: Box
    public var cell: Double
    public var sidebar: Box
    public var message: Box
    public var autoKey: Box
    public var wishKey: Box
    public var padLeft: Box
    public var padRight: Box
    public var padSoft: Box
    public var padDrop: Box
    public var turnCW: Box
    public var turnCCW: Box
    public var start: Box

    public var hits: [Box] {
        [autoKey, wishKey, padLeft, padRight, padSoft, padDrop, turnCW, turnCCW, start]
    }
}

public enum ConsoleLayout {
    public static func measure(width: Double, height: Double, safeTop: Double, safeBottom: Double, scale: Double = 3) -> ConsoleMetrics {
        let contentWidth = min(width - 8, 460)
        let originX = (width - contentWidth) / 2
        let top = safeTop
        let bottom = height - safeBottom
        let available = bottom - top
        let compact = height < 740 || width < 380
        let control: Double = compact ? 236 : min(268, max(255, available * 0.34))
        let header = 32.0
        let shell = Box(x: originX, y: top, width: contentWidth, height: available)
        let screenHeight = max(120, available - control - header)
        let screen = Box(x: shell.x + 10, y: shell.y + header, width: shell.width - 20, height: screenHeight - 8)
        let innerWidth = screen.width - 16
        let sidebarWidth = max(78, innerWidth * 0.26)
        let boardWidth = innerWidth - sidebarWidth - 8
        let boardHeight = screen.height - 36
        var cell = min(floor(boardWidth / 9), floor(boardHeight / 16))
        cell = floor(cell * scale) / scale
        cell = max(cell, 8)
        let board = Box(
            x: screen.x + 8 + (boardWidth - cell * 9) / 2,
            y: screen.y + 8 + (boardHeight - cell * 16) / 2,
            width: cell * 9,
            height: cell * 16
        )
        let sidebar = Box(x: board.maxX + 8, y: screen.y + 8, width: screen.maxX - 8 - (board.maxX + 8), height: board.height)
        let message = Box(x: screen.x + 8, y: screen.maxY - 22, width: screen.width - 16, height: 16)
        let keyWidth = min(156, (shell.width - 36) / 2)
        let autoKey = Box(x: shell.x + 12, y: screen.maxY + 10, width: keyWidth, height: 44)
        let wishKey = Box(x: shell.maxX - 12 - keyWidth, y: autoKey.y, width: keyWidth, height: 44)
        let start = Box(x: shell.x + (shell.width - 104) / 2, y: shell.maxY - 50, width: 104, height: 44)
        let padTop = autoKey.maxY + 8
        let padHeight = max(96, start.y - 8 - padTop)
        let padLeft = Box(x: shell.x + 18, y: padTop + (padHeight - 48) / 2, width: 48, height: 48)
        let padDrop = Box(x: padLeft.maxX + 6, y: padTop, width: 48, height: 48)
        let padSoft = Box(x: padDrop.x, y: padTop + padHeight - 48, width: 48, height: 48)
        let padRight = Box(x: padDrop.maxX + 6, y: padLeft.y, width: 48, height: 48)
        let faceY = min(padTop + max(0, (padHeight - 66) / 2), start.y - 70)
        let turnCW = Box(x: shell.maxX - 16 - 66, y: faceY, width: 66, height: 66)
        let turnCCW = Box(x: turnCW.x - 74, y: faceY, width: 66, height: 66)
        return ConsoleMetrics(
            shell: shell, screen: screen, board: board, cell: cell, sidebar: sidebar, message: message,
            autoKey: autoKey, wishKey: wishKey, padLeft: padLeft, padRight: padRight, padSoft: padSoft,
            padDrop: padDrop, turnCW: turnCW, turnCCW: turnCCW, start: start
        )
    }
}
