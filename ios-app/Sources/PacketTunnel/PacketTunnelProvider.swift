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
    private let monitorQueue = DispatchQueue(label: "io.verge.kestrel.path-monitor", qos: .utility)

    private var pathMonitor: NWPathMonitor?
    private var hevThread: Thread?
    private let hevExitSemaphore = DispatchSemaphore(value: 0)
    private var hevRunning = false

    private var currentBindInterface: String = ""
    private var connectedSinceEpoch: Double = 0
    private var activeConfig: VergeTunnelConfig?
    private var networkMode: String = "auto"
    private var mobileWhitelistSni: String = "max.ru"
    private var detectedNetwork: String = "wifi"
    private var currentMobileBypassActive: Bool = false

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

        self.activeConfig = cfg
        self.networkMode = cfg.networkMode
        self.mobileWhitelistSni = cfg.mobileWhitelistSni

        // 1. Detect physical NIC (en0 / pdp_ip0) BEFORE starting Kestrel so Smart RU DIRECT never loops
        let initialIface = Self.detectPhysicalInterfaceViaGetIfAddrs()
        self.currentBindInterface = initialIface
        self.detectedNetwork = Self.classifyInterface(initialIface)
        if !initialIface.isEmpty {
            kestrel_ios_set_bind_if(initialIface)
            logger.notice("Bound initial physical interface: \(initialIface, privacy: .public) (\(self.detectedNetwork, privacy: .public))")
        }

        // 2. Start embedded Kestrel v6 C99 engine in-process (zero fork/exec)
        let adblockPath = Bundle.main.url(forResource: "adblock", withExtension: "list")?.path
        let rc = kestrel_ios_start(
            cfg.serverHost,
            UInt16(clamping: cfg.serverPort),
            cfg.sni,
            cfg.psk,
            cfg.srvPub,
            cfg.cliPriv,
            UInt16(clamping: cfg.socksPort),
            UInt16(clamping: cfg.httpPort),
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

        // Apply custom residential SOCKS5 chain + initial Mobile Whitelist Bypass state
        applyCustomProxyRuntime(cfg: cfg)
        let initialBypass = computeEffectiveMobileBypass()
        self.currentMobileBypassActive = initialBypass
        kestrel_ios_set_mobile_bypass(initialBypass ? 1 : 0, self.mobileWhitelistSni)

        // 3. Configure iOS utun network settings (direct clean DNS on Wi-Fi; in-tunnel mapdns on Mobile Whitelist Bypass)
        let settings = buildNetworkSettings(cfg: cfg, mobileBypass: initialBypass)
        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else { return }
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

            // 6. Monitor Wi-Fi <-> 5G/LTE transitions to flush pooled tunnels & update IP_BOUND_IF
            self.startPathMonitor()

            self.logger.notice("VergePacketTunnel active (tunFd=\(tunFd), iface=\(self.currentBindInterface, privacy: .public))")
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        logger.notice("VergePacketTunnel stopping (reason=\(reason.rawValue))")

        pathMonitor?.cancel()
        pathMonitor = nil

        stopBridgeIfNeeded()

        if hevRunning {
            hev_socks5_tunnel_quit()
            _ = hevExitSemaphore.wait(timeout: .now() + .seconds(2))
            hevRunning = false
        }

        kestrel_ios_stop()
        connectedSinceEpoch = 0
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        guard let req = try? JSONDecoder().decode(TunnelIPCRequest.self, from: messageData) else {
            completionHandler?(nil)
            return
        }

        switch req.action {
        case .getStats:
            var st = kestrel_ios_stats_t()
            kestrel_ios_get_stats(&st)
            let sniStr: String = withUnsafePointer(to: st.active_sni) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 64) { cstr in
                    String(cString: cstr)
                }
            }
            let resp = TunnelIPCStatsResponse(
                txBytes: st.tx_bytes,
                rxBytes: st.rx_bytes,
                vpnConns: st.vpn_conns,
                directConns: st.direct_conns,
                blockedAds: st.blocked_ads,
                activeConns: st.active_conns,
                connectedSince: connectedSinceEpoch,
                bindInterface: currentBindInterface,
                memoryFootprintBytes: Self.currentMemoryFootprintBytes(),
                mobileBypassActive: st.mobile_bypass_active != 0,
                activeSni: sniStr,
                detectedNetwork: detectedNetwork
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
            if let nm = req.networkMode {
                self.networkMode = nm
            }
            if let msni = req.mobileWhitelistSni, !msni.isEmpty {
                self.mobileWhitelistSni = msni
            }
            self.reconcileMobileBypassState(forceFlush: req.networkMode != nil)
            completionHandler?(Data("{\"ok\":true}".utf8))

        case .resetPool:
            kestrel_ios_reset_pool()
            completionHandler?(Data("{\"ok\":true}".utf8))
        }
    }

    override func sleep(completionHandler: @escaping () -> Void) {
        // Flush idle pre-warmed sockets before iOS suspends the radio
        kestrel_ios_reset_pool()
        completionHandler()
    }

    override func wake() {
        let iface = Self.detectPhysicalInterfaceViaGetIfAddrs()
        if !iface.isEmpty && iface != currentBindInterface {
            currentBindInterface = iface
            kestrel_ios_set_bind_if(iface)
        }
        kestrel_ios_reset_pool()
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

    private func computeEffectiveMobileBypass() -> Bool {
        switch networkMode {
        case "mobile": return true
        case "wifi":   return false
        default:       return detectedNetwork == "cellular"
        }
    }

    private func reconcileMobileBypassState(forceFlush: Bool = false) {
        let shouldBypass = computeEffectiveMobileBypass()
        let changed = (shouldBypass != currentMobileBypassActive)
        if changed || forceFlush {
            currentMobileBypassActive = shouldBypass
            kestrel_ios_set_mobile_bypass(shouldBypass ? 1 : 0, mobileWhitelistSni)
            if changed, let cfg = activeConfig {
                let newSettings = buildNetworkSettings(cfg: cfg, mobileBypass: shouldBypass)
                setTunnelNetworkSettings(newSettings) { _ in }
            }
            logger.notice("Mobile Whitelist Bypass -> \(shouldBypass ? "ON" : "OFF", privacy: .public) (mode=\(self.networkMode, privacy: .public), net=\(self.detectedNetwork, privacy: .public))")
        }
    }

    private func buildNetworkSettings(cfg: VergeTunnelConfig, mobileBypass: Bool) -> NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: cfg.serverHost)
        settings.mtu = NSNumber(value: max(1280, min(1500, cfg.mtu)))

        let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.254.0.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]

        var excluded: [NEIPv4Route] = [
            NEIPv4Route(destinationAddress: cfg.serverHost, subnetMask: "255.255.255.255"),
            NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "10.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "172.16.0.0", subnetMask: "255.240.0.0"),
            NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.0.0"),
            NEIPv4Route(destinationAddress: "169.254.0.0", subnetMask: "255.255.0.0")
        ]

        if mobileBypass {
            // Mobile Whitelist Bypass: keep ALL DNS inside utun via hev-socks5-tunnel mapdns (198.18.0.2)
            // so carrier UDP/53 blocks (Miranda / RF TSPU) can never break domain resolution!
            let dns = NEDNSSettings(servers: ["198.18.0.2"])
            dns.matchDomains = [""]
            settings.dnsSettings = dns
        } else {
            if cfg.cleanDns {
                excluded.append(NEIPv4Route(destinationAddress: "1.1.1.1", subnetMask: "255.255.255.255"))
                excluded.append(NEIPv4Route(destinationAddress: "1.0.0.1", subnetMask: "255.255.255.255"))
                excluded.append(NEIPv4Route(destinationAddress: "8.8.8.8", subnetMask: "255.255.255.255"))
                excluded.append(NEIPv4Route(destinationAddress: "8.8.4.4", subnetMask: "255.255.255.255"))
            }
            let dns = NEDNSSettings(servers: ["1.1.1.1", "8.8.8.8"])
            if cfg.cleanDns {
                dns.matchDomains = [""]
            }
            settings.dnsSettings = dns
        }

        ipv4.excludedRoutes = excluded
        settings.ipv4Settings = ipv4
        return settings
    }

    private func startHevTunnel(tunFd: Int32, socksPort: Int, mtu: Int) {
        let yaml = """
        tunnel:
          mtu: \(mtu)
          ipv4: 198.18.0.1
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

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let primaryIface = path.availableInterfaces.first { iface in
                iface.type == .wifi || iface.type == .cellular || iface.type == .wiredEthernet
            }
            let preferred = primaryIface?.name ?? Self.detectPhysicalInterfaceViaGetIfAddrs()
            let newNet: String = {
                if let t = primaryIface?.type {
                    if t == .cellular { return "cellular" }
                    if t == .wifi || t == .wiredEthernet { return "wifi" }
                }
                return Self.classifyInterface(preferred)
            }()

            let ifaceChanged = (!preferred.isEmpty && preferred != self.currentBindInterface)
            let netChanged = (newNet != self.detectedNetwork)
            if !preferred.isEmpty {
                self.currentBindInterface = preferred
            }
            self.detectedNetwork = newNet

            if ifaceChanged {
                kestrel_ios_set_bind_if(preferred)
            }
            if netChanged {
                self.reconcileMobileBypassState(forceFlush: true)
            } else if ifaceChanged || path.status == .satisfied {
                kestrel_ios_reset_pool()
            }
        }
        monitor.start(queue: monitorQueue)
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

        // Pump packetFlow -> fds[0] (hev reads from fds[1])
        pumpFromPacketFlow()

        // Pump fds[0] -> packetFlow (hev writes to fds[1])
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

    // MARK: - Physical NIC & Memory Telemetry

    private static func detectPhysicalInterfaceViaGetIfAddrs() -> String {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return "" }
        defer { freeifaddrs(ifaddrPtr) }

        var wifiCandidate = ""
        var cellCandidate = ""
        var otherCandidate = ""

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
            if family == UInt8(AF_INET) {
                var sin = sockaddr_in()
                memcpy(&sin, addr, MemoryLayout<sockaddr_in>.size)
                let ip = UInt32(bigEndian: sin.sin_addr.s_addr)
                // Skip link-local 169.254.0.0/16 and FakeIP 198.18.0.0/15
                let a = (ip >> 24) & 0xFF
                let b = (ip >> 16) & 0xFF
                if (a == 169 && b == 254) || (a == 198 && (b == 18 || b == 19)) { continue }
            }

            if name == "en0" {
                wifiCandidate = name
            } else if name.hasPrefix("pdp_ip") && cellCandidate.isEmpty {
                cellCandidate = name
            } else if name.hasPrefix("en") && otherCandidate.isEmpty {
                otherCandidate = name
            }
        }

        if !wifiCandidate.isEmpty { return wifiCandidate }
        if !cellCandidate.isEmpty { return cellCandidate }
        return otherCandidate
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
