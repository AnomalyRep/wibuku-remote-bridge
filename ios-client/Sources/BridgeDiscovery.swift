import Foundation
import Network
import Darwin

@MainActor
final class BridgeDiscovery: ObservableObject {
    @Published var mode: BridgeConnectionMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
        }
    }

    @Published var activeBridgeURL: String {
        didSet {
            let normalized = Self.normalizeURL(activeBridgeURL)
            if normalized != activeBridgeURL {
                activeBridgeURL = normalized
                return
            }
            UserDefaults.standard.set(normalized, forKey: Self.urlKey)
        }
    }

    @Published var discoveredBridges: [DiscoveredBridge] = []
    @Published var isScanning: Bool = false
    @Published var scanStatusText: String = "Belum memindai"
    @Published var lastHealth: BridgeHealth?
    @Published var lastError: String?

    private static let modeKey = "wibuku.bridge.mode"
    private static let urlKey = "wibuku.bridge.url"
    private static let bridgePort = 8787

    private var nwBrowser: NWBrowser?
    private var scanTask: Task<Void, Never>?

    init() {
        let savedModeRaw = UserDefaults.standard.string(forKey: Self.modeKey) ?? BridgeConnectionMode.autoScan.rawValue
        self.mode = BridgeConnectionMode(rawValue: savedModeRaw) ?? .autoScan
        let savedURL = UserDefaults.standard.string(forKey: Self.urlKey) ?? ""
        self.activeBridgeURL = Self.normalizeURL(savedURL)
    }

    static func normalizeURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://" + trimmed
        }

        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    func startAutoScan() {
        stopScan()
        discoveredBridges = []
        lastError = nil
        isScanning = true
        scanStatusText = "Memindai Bonjour & subnet Wi-Fi..."

        startBonjourBrowse()
        scanTask = Task { [weak self] in
            await self?.runSubnetScan()
            await MainActor.run {
                guard let self else { return }
                self.isScanning = false
                if self.discoveredBridges.isEmpty {
                    self.scanStatusText = "Tidak ada Android Bridge ditemukan di Wi-Fi"
                } else {
                    self.scanStatusText = "Ditemukan \(self.discoveredBridges.count) bridge"
                }
            }
        }
    }

    func stopScan() {
        nwBrowser?.cancel()
        nwBrowser = nil
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func selectBridge(_ bridge: DiscoveredBridge) async {
        activeBridgeURL = Self.normalizeURL(bridge.url)
        await checkHealth()
    }

    @discardableResult
    func checkHealth(customURL: String? = nil) async -> BridgeHealth? {
        let target = Self.normalizeURL(customURL ?? activeBridgeURL)
        guard !target.isEmpty, let url = URL(string: "\(target)/health") else {
            lastHealth = nil
            lastError = "URL Bridge belum diisi"
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 4.0

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                lastHealth = nil
                lastError = "Bridge merespons status non-200"
                return nil
            }
            let health = try JSONDecoder().decode(BridgeHealth.self, from: data)
            lastHealth = health
            lastError = nil
            return health
        } catch {
            lastHealth = nil
            lastError = "Gagal terhubung ke \(target): \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Bonjour (NWBrowser + NWConnection resolve)

    private func startBonjourBrowse() {
        let params = NWParameters.tcp
        let browser = NWBrowser(for: .bonjour(type: "_wibuku-bridge._tcp", domain: nil), using: params)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                if case let .service(name, _, _, _) = result.endpoint {
                    Task { @MainActor in
                        self?.resolveBonjourEndpoint(result.endpoint, displayName: name)
                    }
                }
            }
        }

        browser.stateUpdateHandler = { [weak self] state in
            if case let .failed(err) = state {
                Task { @MainActor in
                    self?.lastError = "Bonjour error: \(err.localizedDescription)"
                }
            }
        }

        browser.start(queue: .global(qos: .userInitiated))
        nwBrowser = browser
    }

    private func resolveBonjourEndpoint(_ endpoint: NWEndpoint, displayName: String) {
        let connection = NWConnection(to: endpoint, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let remote = connection.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remote {
                    let ip = Self.extractHostString(host)
                    let portNum = Int(port.rawValue)
                    let urlString = "http://\(ip):\(portNum)"
                    Task { @MainActor in
                        await self?.verifyAndAddBridge(name: displayName, urlString: urlString, source: "Bonjour")
                    }
                }
                connection.cancel()
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
    }

    nonisolated private static func extractHostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let addr):
            let raw = "\(addr)"
            return raw.split(separator: "%").first.map(String.init) ?? raw
        case .ipv6(let addr):
            let raw = "\(addr)"
            let clean = raw.split(separator: "%").first.map(String.init) ?? raw
            return "[\(clean)]"
        case .name(let name, _):
            return name
        @unknown default:
            return "\(host)"
        }
    }

    // MARK: - Active LAN Subnet Scan (<subnet>.1-254:8787/health)

    private func runSubnetScan() async {
        guard let subnetPrefix = Self.localWiFiSubnetPrefix() else {
            await MainActor.run {
                self.scanStatusText = "Wi-Fi IPv4 tidak terdeteksi (coba Bonjour / Manual)"
            }
            return
        }

        let hosts = (1...254).map { "\(subnetPrefix).\($0)" }
        let batchSize = 32

        for start in stride(from: 0, to: hosts.count, by: batchSize) {
            if Task.isCancelled { return }
            let end = min(start + batchSize, hosts.count)
            let slice = hosts[start..<end]

            await withTaskGroup(of: Void.self) { group in
                for ip in slice {
                    group.addTask { [weak self] in
                        await self?.probeHost(ip: ip)
                    }
                }
            }
        }
    }

    private func probeHost(ip: String) async {
        let baseUrl = "http://\(ip):\(Self.bridgePort)"
        guard let url = URL(string: "\(baseUrl)/health") else { return }

        var req = URLRequest(url: url)
        req.timeoutInterval = 1.1

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return }
            let health = try JSONDecoder().decode(BridgeHealth.self, from: data)
            if health.service == "wibuku-bridge" {
                await verifyAndAddBridge(name: "Android Bridge (\(ip))", urlString: baseUrl, source: "LAN Scan", preloadedHealth: health)
            }
        } catch {
            // Host not reachable on 8787
        }
    }

    private func verifyAndAddBridge(name: String, urlString: String, source: String, preloadedHealth: BridgeHealth? = nil) async {
        let normalized = Self.normalizeURL(urlString)
        let health: BridgeHealth?
        if let preloaded = preloadedHealth {
            health = preloaded
        } else {
            health = await checkHealthSilently(baseUrl: normalized)
        }

        guard let validHealth = health else { return }

        if let idx = discoveredBridges.firstIndex(where: { $0.url == normalized }) {
            let existing = discoveredBridges[idx]
            discoveredBridges[idx] = DiscoveredBridge(
                name: existing.name,
                url: normalized,
                source: existing.source.contains(source) ? existing.source : "\(existing.source) + \(source)",
                health: validHealth
            )
        } else {
            discoveredBridges.append(
                DiscoveredBridge(name: name, url: normalized, source: source, health: validHealth)
            )
        }
    }

    private func checkHealthSilently(baseUrl: String) async -> BridgeHealth? {
        guard let url = URL(string: "\(baseUrl)/health") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(BridgeHealth.self, from: data)
        } catch {
            return nil
        }
    }

    private static func localWiFiSubnetPrefix() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            if let ifaAddr = current.pointee.ifa_addr {
                let addr = ifaAddr.pointee

                if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
                   addr.sa_family == UInt8(AF_INET) {
                    let name = String(cString: current.pointee.ifa_name)
                    if name == "en0" || name.hasPrefix("en") {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        let result = getnameinfo(
                            ifaAddr,
                            socklen_t(addr.sa_len),
                            &hostname,
                            socklen_t(hostname.count),
                            nil,
                            0,
                            NI_NUMERICHOST
                        )
                        if result == 0 {
                            let ip = String(cString: hostname)
                            let parts = ip.split(separator: ".")
                            if parts.count == 4 {
                                return "\(parts[0]).\(parts[1]).\(parts[2])"
                            }
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return nil
    }
}
