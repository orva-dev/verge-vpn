@main
struct TestTunnelHealth {
    static func main() {
        var h = TunnelHealth()
        func sample(_ pool: Int = 0, _ bytes: UInt64 = 0, fresh: Bool = true,
                    tun: Bool = true, new: Bool = false, running: Bool = true) -> Bool {
            h.needsRecovery(running: running, tunOK: tun, fresh: fresh, ready: pool,
                            received: bytes, newTunnels: new)
        }
        for _ in 0..<100 { precondition(!sample(0, 1) && !sample(new: true)) }
        for _ in 0..<19 { precondition(!sample()) }
        precondition(!sample(1))
        for _ in 0..<19 { precondition(!sample()) }
        precondition(sample())
        for _ in 0..<9 { precondition(!sample(5, fresh: false)) }
        precondition(sample(5, fresh: false))
        precondition(!sample(5) && !sample(5, tun: false) && !sample(5, tun: false))
        precondition(sample(5, tun: false))
        precondition(!sample(5) && sample(5, running: false))
        precondition(!h.warnAboutProxy(total: 2, second: 1))
        precondition(!h.warnAboutProxy(total: 3, second: 31))
        precondition(h.warnAboutProxy(total: 5, second: 32))
        precondition(!h.warnAboutProxy(total: 100, second: 50))
        precondition(!h.warnAboutProxy(total: 101, second: 92))
        precondition(h.warnAboutProxy(total: 103, second: 93))
        precondition((0...6).map(TunnelHealth.delay) == [0, 1, 2, 4, 8, 15, 15])
        print("PASS: busy pool, stall, stale stats, lost TUN, dead engine, proxy alerts, retry delay")
    }
}
