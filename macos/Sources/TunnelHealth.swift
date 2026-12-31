import Foundation

/// Samples arrive once a second. Never treat a single empty pool or a busy link as a failure.
struct TunnelHealth {
    private var staleSamples = 0
    private var stalledSamples = 0
    private var missingTun = 0
    private var failures: [Int] = []
    private var previousTotal: UInt64 = 0
    private var lastWarning: Int?

    mutating func needsRecovery(running: Bool, tunOK: Bool, fresh: Bool, ready: Int,
                                received: UInt64, newTunnels: Bool) -> Bool {
        missingTun = tunOK ? 0 : missingTun + 1
        staleSamples = fresh ? 0 : staleSamples + 1
        stalledSamples = fresh && ready == 0 && received == 0 && !newTunnels ? stalledSamples + 1 : 0
        return !running || missingTun >= 3 || staleSamples >= 10 || stalledSamples >= 20
    }

    /// No response may also mean the app cancelled. Require a recent cluster and rate-limit alerts.
    mutating func warnAboutProxy(total: UInt64, second: Int) -> Bool {
        defer { previousTotal = total }
        if total < previousTotal { failures.removeAll() }
        failures.removeAll { second - $0 >= 30 }
        let delta = total >= previousTotal ? total - previousTotal : total
        failures += Array(repeating: second, count: Int(min(delta, 3)))
        guard failures.count >= 3, second - (lastWarning ?? -60) >= 60 else { return false }
        failures.removeAll()
        lastWarning = second
        return true
    }

    static func delay(attempt: Int) -> Int {
        [0, 1, 2, 4, 8, 15][min(max(attempt, 0), 5)]
    }
}
