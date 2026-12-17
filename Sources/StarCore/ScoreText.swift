import Foundation

public enum ScoreText {
    public static func sidebar(_ score: Int) -> String {
        let value = max(score, 0)
        if value < 100_000_000 {
            return String(format: "%08d", value)
        }
        let millions = Double(value) / 1_000_000
        if millions < 1000 {
            return String(format: "%.2fM", millions)
        }
        return String(format: "%.2fB", Double(value) / 1_000_000_000)
    }

    public static func full(_ score: Int) -> String {
        String(score)
    }
}
