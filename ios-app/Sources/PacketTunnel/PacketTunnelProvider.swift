import Foundation
import NetworkExtension
import Network
import Darwin
import os.log
import KestrelCore
import HevTunnel

private let SYSPROTO_CONTROL_VAL: Int32 = 2
private let UTUN_OPT_IFNAME_VAL: Int32 = 2

@objc(PacketTunnelProvider)
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let logger = Logger(subsystem: "io.verge.kestrel.packet-tunnel", category: "Tunnel")
    /// Single serial queue guarding all tunnel state, path transitions, IPC mutations, and watchdog ticks
    private let stateQueue = DispatchQueue(label: "io.verge.kestrel.tunnel-state", qos: .utility)

    private var pathMonitor: NWPathMonitor?
    private var watchdogTimer: DispatchSourceTimer?
    private var hevThread: Thread?
    private let hevExitSemaphore = DispatchSemaphore(value: 0)
    private var hevRunning = false

    private var currentBindInterface: String = ""
    private var currentLocalIPv4: String = ""
    private var connectedSinceEpoch: Double = 0
    private var activeConfig: VergeTunnelConfig?
    private var networkMode: String = "auto"
    private var mobileWhitelistSni: String = ""
    private var detectedNetwork: String = "wifi"
    private var currentMobileBypassActive: Bool = false
    private var lastPathSatisfied: Bool = true
    private var emptyPoolTicks: Int = 0
    private var lastWatchdogRx: UInt64 = 0
    private var lastWatchdogVPN: UInt64 = 0

    // Optional fallback bridge when utun fd cannot be extracted directly
    private var bridgeStopFlag = false
    private var bridgeAppFd: Int32 = -1
    private var bridgeTunFd: Int32 = -1
    private var bridgeReadThread: Thread?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        logger.notice("VergePacketTunnel starting...")

        guard let proto = self.protocolConfiguration as? NETunnelProviderProtocol,
              let cfg = VergeTunnelConfig.fromProviderConfiguration(proto.providerConfiguration) else {
            let err = NSError(domain: "io.verge.kestrel", code: 1001,
                              userInfo: [NSLocalizedDescriptionKey: "Missing Verge tunnel configuration"])
            completionHandler(err)
            return
        }

        stateQueue.async { [weak self] in
            guard let self else { return }
            self.activeConfig = cfg
            self.networkMode = cfg.networkMode
            self.mobileWhitelistSni = cfg.mobileWhitelistSni
            self.emptyPoolTicks = 0
            self.lastPathSatisfied = true

            // 1. Detect physical NIC (en0 / pdp_ip0) + local IPv4 BEFORE starting Kestrel so Smart RU DIRECT never loops
            let nic = Self.detectPhysicalInterfaceAndIPv4()
            self.currentBindInterface = nic.iface
            self.currentLocalIPv4 = nic.ipv4
            self.detectedNetwork = Self.classifyInterface(nic.iface)
            if !nic.iface.isEmpty {
                kestrel_ios_set_bind_if(nic.iface)
                self.logger.notice("Bound initial physical interface: \(nic.iface, privacy: .public) (\(self.detectedNetwork, privacy: .public))")
            }

            // 2. Start embedded Kestrel v6 C99 engine in-process (SOCKS5-only -> http_port=0 saves 1 thread + 96KB stack + idle wakeups)
            let adblockPath = Bundle.main.url(forResource: "adblock", withExtension: "list")?.path
            let rc = kestrel_ios_start(
                cfg.serverHost,
                UInt16(clamping: cfg.serverPort),
                cfg.sni,
                cfg.psk,
                cfg.srvPub,
                cfg.cliPriv,
                UInt16(clamping: cfg.socksPort),
                0,
                cfg.splitRu ? 1 : 0,
                cfg.adBlock ? 1 : 0,
                adblockPath,
                nil
            )
            guard rc == 0 else {
                let err = NSError(domain: "io.verge.kestrel", code: Int(rc),
                                  userInfo: [NSLocalizedDescriptionKey: "Failed to start Kestrel core (\(rc))"])
                completionHandler(err)
                return
            }

            // Apply custom residential SOCKS5 chain + Unified Kestrel v6 Transport (always ON across 5G/LTE & Wi-Fi)
            self.applyCustomProxyRuntime(cfg: cfg)
            self.currentMobileBypassActive = true
            // Auto mode already starts with the configured server. Avoid discarding its first handshake.
            if !self.mobileWhitelistSni.isEmpty {
                kestrel_ios_set_mobile_bypass(1, self.mobileWhitelistSni)
            }
            self.lastWatchdogRx = 0
            self.lastWatchdogVPN = 0

            // 3. Configure unified iOS utun network settings (in-tunnel mapdns + IPv6 leak protection on ALL networks)
            let settings = self.buildNetworkSettings(cfg: cfg)
            self.setTunnelNetworkSettings(settings) { [weak self] error in
                guard let self else { return }
                self.stateQueue.async {
                    if let error {
                        self.logger.error("setTunnelNetworkSettings failed: \(error.localizedDescription, privacy: .public)")
                        kestrel_ios_stop()
                        completionHandler(error)
                        return
                    }

                    // 4. Obtain utun file descriptor (KVC -> UTUN control socket scan -> socketpair fallback)
                    let tunFd = self.resolveTunnelFD()
                    guard tunFd >= 0 else {
                        kestrel_ios_stop()
                        let err = NSError(domain: "io.verge.kestrel", code: 1002,
                                          userInfo: [NSLocalizedDescriptionKey: "Unable to acquire utun file descriptor"])
                        completionHandler(err)
                        return
                    }

                    // 5. Launch libhev-socks5-tunnel in-process on dedicated thread (Jetsam-safe <= 18 MB config)
                    self.startHevTunnel(tunFd: tunFd, socksPort: cfg.socksPort, mtu: cfg.mtu)
                    self.connectedSinceEpoch = Date().timeIntervalSince1970

                    // 6. Monitor Wi-Fi <-> 5G/LTE transitions + lightweight watchdog for cell handoff / sleep recovery
                    self.startPathMonitorLocked()
                    self.startWatchdogLocked()

                    self.logger.notice("VergePacketTunnel active (tunFd=\(tunFd), iface=\(self.currentBindInterface, privacy: .public), bypass=\(self.currentMobileBypassActive))")
                    completionHandler(nil)
                }
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        logger.notice("VergePacketTunnel stopping (reason=\(reason.rawValue))")

        stateQueue.async { [weak self] in
            guard let self else { completionHandler(); return }
            self.stopWatchdogLocked()
            self.pathMonitor?.cancel()
            self.pathMonitor = nil

            self.stopBridgeIfNeeded()

            if self.hevRunning {
                hev_socks5_tunnel_quit()
                _ = self.hevExitSemaphore.wait(timeout: .now() + .seconds(2))
                self.hevRunning = false
            }

            kestrel_ios_stop()
            self.connectedSinceEpoch = 0
            self.activeConfig = nil
            completionHandler()
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let req = try? JSONDecoder().decode(TunnelIPCRequest.self, from: messageData) else {
            completionHandler?(nil)
            return
        }

        stateQueue.async { [weak self] in
            guard let self else { completionHandler?(nil); return }
            switch req.action {
            case .getStats:
                var st = kestrel_ios_stats_t()
                kestrel_ios_get_stats(&st)
                let sniStr: String = withUnsafePointer(to: st.active_sni) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: 64) { cstr in
                        String(cString: cstr)
                    }
                }
                let bypassOn = st.mobile_bypass_active != 0
                let resp = TunnelIPCStatsResponse(
                    txBytes: st.tx_bytes,
                    rxBytes: st.rx_bytes,
                    vpnConns: st.vpn_conns,
                    directConns: st.direct_conns,
                    blockedAds: st.blocked_ads,
                    activeConns: st.active_conns,
                    connectedSince: self.connectedSinceEpoch,
                    bindInterface: self.currentBindInterface,
                    memoryFootprintBytes: Self.currentMemoryFootprintBytes(),
                    mobileBypassActive: bypassOn,
                    activeSni: sniStr,
                    detectedNetwork: self.detectedNetwork,
                    poolReady: st.pool_ready,
                    dnsMode: "mapdns",
                    customProxyFail: st.custom_proxy_fail
                )
                completionHandler?(try? JSONEncoder().encode(resp))

            case .updateRuntime:
                let splitRu = (req.splitRu ?? true) ? Int32(1) : Int32(0)
                let adBlock = (req.adBlock ?? true) ? Int32(1) : Int32(0)
                let enabled = req.customProxyEnabled ?? false
                let modeInt: Int32 = {
                    guard enabled else { return 0 }
                    switch req.customProxyMode {
                    case "all": return 1
                    case "ai":  return 2
                    default:    return 0
                    }
                }()
                kestrel_ios_update_runtime(
                    splitRu,
                    adBlock,
                    modeInt,
                    req.customProxyHost ?? "",
                    UInt16(clamping: req.customProxyPort ?? 0),
                    req.customProxyUser ?? "",
                    req.customProxyPass ?? ""
                )
                var bypassNeedsReconcile = false
                if let nm = req.networkMode, nm != self.networkMode {
                    self.networkMode = nm
                    bypassNeedsReconcile = true
                }
                if let msni = req.mobileWhitelistSni, msni != self.mobileWhitelistSni {
                    // Empty string "" is valid and means Auto SNI cascade!
                    self.mobileWhitelistSni = msni
                    bypassNeedsReconcile = true
                }
                if bypassNeedsReconcile {
                    self.reconcileMobileBypassStateLocked(forceFlush: true)
                }
                completionHandler?(Data("{\"ok\":true}".utf8))

            case .resetPool:
                let nic = Self.detectPhysicalInterfaceAndIPv4()
                if !nic.iface.isEmpty {
                    self.currentBindInterface = nic.iface
                    self.currentLocalIPv4 = nic.ipv4
                    self.detectedNetwork = Self.classifyInterface(nic.iface)
                    kestrel_ios_set_bind_if(nic.iface)
                }
                self.emptyPoolTicks = 0
                self.reconcileMobileBypassStateLocked(forceFlush: true)
                completionHandler?(Data("{\"ok\":true}".utf8))
            }
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        stateQueue.async { [weak self] in
            self?.stopWatchdogLocked()
            kestrel_ios_reset_pool()
            completionHandler()
        }
    }

    override func wake() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            let nic = Self.detectPhysicalInterfaceAndIPv4()
            if !nic.iface.isEmpty {
                self.currentBindInterface = nic.iface
                self.currentLocalIPv4 = nic.ipv4
                self.detectedNetwork = Self.classifyInterface(nic.iface)
                kestrel_ios_set_bind_if(nic.iface)
            }
            self.emptyPoolTicks = 0
            self.reconcileMobileBypassStateLocked(forceFlush: true)
            self.startWatchdogLocked()
        }
    }

    // MARK: - Watchdog (recovers cell handoff / elevator / 8h sleep stalls with <0.05% idle CPU)

    private func startWatchdogLocked() {
        stopWatchdogLocked()
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + .seconds(10), repeating: .seconds(10), leeway: .seconds(3))
        timer.setEventHandler { [weak self] in
            self?.runWatchdogTickLocked()
        }
        timer.resume()
        self.watchdogTimer = timer
    }

    private func stopWatchdogLocked() {
        watchdogTimer?.cancel()
        watchdogTimer = nil
    }

    private func runWatchdogTickLocked() {
        guard activeConfig != nil, lastPathSatisfied else { return }

        let nic = Self.detectPhysicalInterfaceAndIPv4()
        let ifaceChanged = !nic.iface.isEmpty && nic.iface != currentBindInterface
        let ipChanged = !nic.ipv4.isEmpty && !currentLocalIPv4.isEmpty && nic.ipv4 != currentLocalIPv4
        let newNet = nic.iface.isEmpty ? detectedNetwork : Self.classifyInterface(nic.iface)
        let netChanged = (newNet != detectedNetwork)

        if ifaceChanged || ipChanged || netChanged {
            if !nic.iface.isEmpty {
                currentBindInterface = nic.iface
                kestrel_ios_set_bind_if(nic.iface)
            }
            if !nic.ipv4.isEmpty {
                currentLocalIPv4 = nic.ipv4
            }
            detectedNetwork = newNet
            emptyPoolTicks = 0
            logger.notice("Watchdog detected link/IP change (iface=\(self.currentBindInterface, privacy: .public), net=\(newNet, privacy: .public)) -> flushing pool")
            kestrel_ios_reset_pool()
            return
        }

        // Check pre-warmed pool liveness: if network is satisfied yet pool is empty,
        // reset DNS cache, unpin SNI, and rebind physical interface for rapid recovery.
        var st = kestrel_ios_stats_t()
        kestrel_ios_get_stats(&st)
        let progress = st.rx_bytes > lastWatchdogRx || st.vpn_conns > lastWatchdogVPN
        lastWatchdogRx = st.rx_bytes
        lastWatchdogVPN = st.vpn_conns
        if st.pool_ready == 0 && !progress {
            emptyPoolTicks += 1
            if emptyPoolTicks >= 2 {
                emptyPoolTicks = 0
                if !currentBindInterface.isEmpty {
                    kestrel_ios_set_bind_if(currentBindInterface)
                }
                logger.notice("Watchdog recovered stalled pool (iface=\(self.currentBindInterface, privacy: .public))")
                kestrel_ios_reset_pool()
            }
        } else {
            emptyPoolTicks = 0
        }
    }

    // MARK: - Helpers

    private func applyCustomProxyRuntime(cfg: VergeTunnelConfig) {
        let modeInt: Int32 = {
            guard cfg.customProxyEnabled && !cfg.customProxyHost.isEmpty && cfg.customProxyPort > 0 else { return 0 }
            switch cfg.customProxyMode {
            case "all": return 1
            case "ai":  return 2
            default:    return 0
            }
        }()
        kestrel_ios_update_runtime(
            cfg.splitRu ? 1 : 0,
            cfg.adBlock ? 1 : 0,
            modeInt,
            cfg.customProxyHost,
            UInt16(clamping: cfg.customProxyPort),
            cfg.customProxyUser,
            cfg.customProxyPass
        )
    }

    private static func classifyInterface(_ iface: String) -> String {
        if iface.hasPrefix("pdp_ip") { return "cellular" }
        if iface.hasPrefix("en") { return "wifi" }
        return "other"
    }

    private func computeEffectiveMobileBypassLocked() -> Bool {
        // Unified Kestrel v6 Transport: identical proven 3-segment SNI fragmentation + whitelist cascade
        // + in-tunnel mapdns runs across BOTH cellular (5G/LTE) and Wi-Fi networks!
        return true
    }

    private func reconcileMobileBypassStateLocked(forceFlush: Bool = false) {
        let shouldBypass = computeEffectiveMobileBypassLocked()
        let changed = (shouldBypass != currentMobileBypassActive)
        if changed || forceFlush {
            currentMobileBypassActive = shouldBypass
            kestrel_ios_set_mobile_bypass(shouldBypass ? 1 : 0, mobileWhitelistSni)
            logger.notice("Unified Kestrel v6 Transport refreshed (net=\(self.detectedNetwork, privacy: .public), prefSni=\(self.mobileWhitelistSni, privacy: .public))")
        }
    }

    private func buildNetworkSettings(cfg: VergeTunnelConfig) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: cfg.serverHost)
        settings.mtu = NSNumber(value: max(1280, min(1500, cfg.mtu)))

        // 1. IPv4 full tunnel with local LAN & VPN server exclusions
        let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.254.0.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]

        var excludedV4: [NEIPv4Route] = [
            NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
            NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
            NEIPv4Route(destinationAddress: "169.254.0.0", subnetMask: "255.255.0.0")
        ]
        var addr4 = in_addr()
        if inet_pton(AF_INET, cfg.serverHost, &addr4) == 1 {
            excludedV4.insert(NEIPv4Route(destinationAddress: cfg.serverHost, subnetMask: "255.255.255.255"), at: 0)
        }
        ipv4.excludedRoutes = excludedV4
        settings.ipv4Settings = ipv4

        // 2. IPv6 tunnel capture (closes home Wi-Fi IPv6 leaks that hang YouTube/Google/Discord/AI)
        let ipv6 = NEIPv6Settings(addresses: ["fc00::1"], networkPrefixLengths: [120])
        ipv6.includedRoutes = [NEIPv6Route.default()]
        var excludedV6: [NEIPv6Route] = [
            NEIPv6Route(destinationAddress: "::1", networkPrefixLength: 128),
            NEIPv6Route(destinationAddress: "fe80::", networkPrefixLength: 10)
        ]
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, cfg.serverHost, &addr6) == 1 {
            excludedV6.insert(NEIPv6Route(destinationAddress: cfg.serverHost, networkPrefixLength: 128), at: 0)
        }
        ipv6.excludedRoutes = excludedV6
        settings.ipv6Settings = ipv6

        // 3. Unified in-tunnel mapdns (198.18.0.2 -> 100.64.0.0/10) across BOTH Wi-Fi & 5G/LTE:
        //    Blocks ISP UDP/53 poisoning/throttling and supplies exact domain names to kestrel-proxy!
        let dns = NEDNSSettings(servers: ["198.18.0.2"])
        dns.matchDomains = [""]
        dns.matchDomainsNoSearch = true
        settings.dnsSettings = dns

        return settings
    }

    private func startHevTunnel(tunFd: Int32, socksPort: Int, mtu: Int) {
        let yaml = """
        tunnel:
          mtu: \(mtu)
          ipv4: 198.18.0.1
          ipv6: 'fc00::1'
          icmp: 'off'
        socks5:
          port: \(socksPort)
          address: 127.0.0.1
          udp: 'udp'
        mapdns:
          address: 198.18.0.2
          port: 53
          network: 100.64.0.0
          netmask: 255.192.0.0
          cache-size: 4096
        misc:
          task-stack-size: 24576
          tcp-buffer-size: 32768
          udp-recv-buffer-size: 65536
          udp-copy-buffer-nums: 4
          max-session-count: 112
          connect-timeout: 10000
          tcp-read-write-timeout: 180000
          udp-new-timeout: 5000
          udp-read-write-timeout: 15000
          log-file: null
          log-level: warn
        """

        hevRunning = true
        let thread = Thread { [weak self] in
            guard let self else { return }
            let bytes = Array(yaml.utf8)
            bytes.withUnsafeBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                _ = hev_socks5_tunnel_main_from_str(base, UInt32(bytes.count), tunFd)
            }
            self.hevExitSemaphore.signal()
        }
        thread.name = "io.verge.hev-socks5-tunnel"
        thread.qualityOfService = .userInitiated
        thread.stackSize = 256 * 1024
        self.hevThread = thread
        thread.start()
    }

    private func startPathMonitorLocked() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let satisfied = (path.status == .satisfied)
            let recoveredFromDrop = (!self.lastPathSatisfied && satisfied)
            self.lastPathSatisfied = satisfied

            guard satisfied else {
                kestrel_ios_reset_pool()
                return
            }

            let primaryIface = path.availableInterfaces.first { iface in
                path.usesInterfaceType(iface.type) &&
                    (iface.type == .wifi || iface.type == .cellular || iface.type == .wiredEthernet)
            }
            let nic = Self.detectPhysicalInterfaceAndIPv4()
            let preferred = primaryIface?.name ?? nic.iface
            let newNet: String = {
                if let t = primaryIface?.type {
                    if t == .cellular { return "cellular" }
                    if t == .wifi || t == .wiredEthernet { return "wifi" }
                }
                return Self.classifyInterface(preferred)
            }()

            let ifaceChanged = (!preferred.isEmpty && preferred != self.currentBindInterface)
            let ipChanged = (!nic.ipv4.isEmpty && !self.currentLocalIPv4.isEmpty && nic.ipv4 != self.currentLocalIPv4)
            let netChanged = (newNet != self.detectedNetwork)

            if !preferred.isEmpty {
                self.currentBindInterface = preferred
            }
            if !nic.ipv4.isEmpty {
                self.currentLocalIPv4 = nic.ipv4
            }
            self.detectedNetwork = newNet

            if ifaceChanged || recoveredFromDrop {
                if !preferred.isEmpty { kestrel_ios_set_bind_if(preferred) }
            }
            if netChanged || ipChanged || recoveredFromDrop {
                self.emptyPoolTicks = 0
                self.reconcileMobileBypassStateLocked(forceFlush: true)
            } else if ifaceChanged {
                self.emptyPoolTicks = 0
                kestrel_ios_reset_pool()
            }
        }
        monitor.start(queue: stateQueue)
        self.pathMonitor = monitor
    }

    // MARK: - utun File Descriptor Resolution (3-tier bulletproof strategy)

    private func resolveTunnelFD() -> Int32 {
        // Tier 1: Direct NEPacketTunnelFlow socket descriptor
        if let fd = self.packetFlow.value(forKeyPath: "socket.fileDescriptor") as? Int32, fd >= 0 {
            return fd
        }

        // Tier 2: Scan open descriptors for kernel utun control socket (zero KVC dependency)
        var nameBuf = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        for fd in Int32(0)..<Int32(1024) {
            var len = socklen_t(nameBuf.count)
            let res = getsockopt(fd, SYSPROTO_CONTROL_VAL, UTUN_OPT_IFNAME_VAL, &nameBuf, &len)
            if res == 0 {
                let ifname = String(cString: nameBuf)
                if ifname.hasPrefix("utun") {
                    logger.notice("Resolved utun fd via control socket scan: \(fd) (\(ifname, privacy: .public))")
                    return fd
                }
            }
        }

        // Tier 3: Future-proof fallback bridging packetFlow <-> AF_UNIX SOCK_DGRAM pair with 4-byte AF PI header
        logger.warning("Falling back to packetFlow <-> socketpair bridge")
        return startSocketPairBridge()
    }

    private func startSocketPairBridge() -> Int32 {
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &fds) == 0 else { return -1 }

        var sockBuf: Int32 = 256 * 1024
        setsockopt(fds[0], SOL_SOCKET, SO_RCVBUF, &sockBuf, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fds[0], SOL_SOCKET, SO_SNDBUF, &sockBuf, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fds[1], SOL_SOCKET, SO_RCVBUF, &sockBuf, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fds[1], SOL_SOCKET, SO_SNDBUF, &sockBuf, socklen_t(MemoryLayout<Int32>.size))

        bridgeAppFd = fds[0]
        bridgeTunFd = fds[1]
        bridgeStopFlag = false

        pumpFromPacketFlow()

        let appFd = fds[0]
        let rThread = Thread { [weak self] in
            var buf = [UInt8](repeating: 0, count: 4096)
            while let self, !self.bridgeStopFlag {
                let n = recv(appFd, &buf, buf.count, 0)
                if n <= 4 {
                    if n < 0 && errno == EINTR { continue }
                    break
                }
                let protoBE = (UInt32(buf[0]) << 24) | (UInt32(buf[1]) << 16) | (UInt32(buf[2]) << 8) | UInt32(buf[3])
                let payload = Data(buf[4..<n])
                self.packetFlow.writePackets([payload], withProtocols: [NSNumber(value: protoBE)])
            }
        }
        rThread.name = "io.verge.utun-bridge-rx"
        rThread.qualityOfService = .userInitiated
        rThread.stackSize = 96 * 1024
        bridgeReadThread = rThread
        rThread.start()

        return bridgeTunFd
    }

    private func pumpFromPacketFlow() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self, !self.bridgeStopFlag, self.bridgeAppFd >= 0 else { return }
            for (idx, pkt) in packets.enumerated() {
                let proto = idx < protocols.count ? protocols[idx].uint32Value : UInt32(AF_INET)
                var frame = Data(capacity: 4 + pkt.count)
                var be = proto.bigEndian
                withUnsafeBytes(of: &be) { frame.append(contentsOf: $0) }
                frame.append(pkt)
                frame.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    _ = send(self.bridgeAppFd, base, frame.count, 0)
                }
            }
            self.pumpFromPacketFlow()
        }
    }

    private func stopBridgeIfNeeded() {
        bridgeStopFlag = true
        if bridgeAppFd >= 0 {
            shutdown(bridgeAppFd, SHUT_RDWR)
            close(bridgeAppFd)
            bridgeAppFd = -1
        }
        if bridgeTunFd >= 0 {
            close(bridgeTunFd)
            bridgeTunFd = -1
        }
        bridgeReadThread = nil
    }

    // MARK: - Physical NIC, Local IPv4 & Memory Telemetry

    private static func detectPhysicalInterfaceAndIPv4() -> (iface: String, ipv4: String) {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return ("", "") }
        defer { freeifaddrs(ifaddrPtr) }

        var wifiIface = "", wifiIP = ""
        var cellIface = "", cellIP = ""
        var otherIface = "", otherIP = ""

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor?.pointee {
            defer { cursor = ifa.ifa_next }
            let flags = Int32(ifa.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = ifa.ifa_addr else { continue }
            let family = addr.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }

            let name = String(cString: ifa.ifa_name)
            if name.hasPrefix("utun") || name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("ipsec") || name.hasPrefix("anpi") {
                continue
            }

            var ipStr = ""
            if family == UInt8(AF_INET) {
                var sin = sockaddr_in()
                memcpy(&sin, addr, MemoryLayout<sockaddr_in>.size)
                let ip = UInt32(bigEndian: sin.sin_addr.s_addr)
                // Skip link-local 169.254.0.0/16 and FakeIP 198.18.0.0/15
                let a = (ip >> 24) & 0xFF
                let b = (ip >> 16) & 0xFF
                if (a == 169 && b == 254) || (a == 198 && (b == 18 || b == 19)) { continue }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var addrCopy = sin.sin_addr
                if inet_ntop(AF_INET, &addrCopy, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    ipStr = String(cString: buf)
                }
            }

            if name == "en0" {
                wifiIface = name
                if !ipStr.isEmpty { wifiIP = ipStr }
            } else if name.hasPrefix("pdp_ip") && (cellIface.isEmpty || (cellIP.isEmpty && !ipStr.isEmpty)) {
                cellIface = name
                if !ipStr.isEmpty { cellIP = ipStr }
            } else if name.hasPrefix("en") && (otherIface.isEmpty || (otherIP.isEmpty && !ipStr.isEmpty)) {
                otherIface = name
                if !ipStr.isEmpty { otherIP = ipStr }
            }
        }

        if !wifiIface.isEmpty { return (wifiIface, wifiIP) }
        if !cellIface.isEmpty { return (cellIface, cellIP) }
        return (otherIface, otherIP)
    }

    private static func currentMemoryFootprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        return kerr == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
