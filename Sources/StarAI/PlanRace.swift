import Foundation

public struct PlanOutcome<T: Sendable>: Sendable {
    public var value: T?
    public var usedBackup: Bool
    public var gaveUp: Bool

    public init(value: T?, usedBackup: Bool, gaveUp: Bool) {
        self.value = value
        self.usedBackup = usedBackup
        self.gaveUp = gaveUp
    }
}

public enum PlanRace {
    /// Runs `primary` until `primaryLimit`. On timeout, abandons it and runs `backup` until `backupLimit`. The caller is not blocked on the abandoned task.
    public static func run<T: Sendable>(
        primary: @escaping @Sendable () -> T?,
        backup: @escaping @Sendable () -> T?,
        primaryLimit: Duration,
        backupLimit: Duration
    ) async -> PlanOutcome<T> {
        if case .value(let value) = await finish(primary, limit: primaryLimit) {
            return PlanOutcome(value: value, usedBackup: false, gaveUp: false)
        }
        if case .value(let value) = await finish(backup, limit: backupLimit) {
            return PlanOutcome(value: value, usedBackup: true, gaveUp: value == nil)
        }
        return PlanOutcome(value: nil, usedBackup: true, gaveUp: true)
    }

    private enum Step<T: Sendable>: Sendable {
        case value(T?)
        case timeout
    }

    private static func finish<T: Sendable>(_ work: @escaping @Sendable () -> T?, limit: Duration) async -> Step<T> {
        await withCheckedContinuation { continuation in
            let once = Once()
            // Blocking search must not occupy the cooperative pool, or the timeout cannot fire.
            DispatchQueue.global(qos: .userInitiated).async {
                let value = work()
                if once.claim() { continuation.resume(returning: .value(value)) }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds(limit)) {
                if once.claim() { continuation.resume(returning: .timeout) }
            }
        }
    }

    private static func seconds(_ limit: Duration) -> TimeInterval {
        let parts = limit.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}
