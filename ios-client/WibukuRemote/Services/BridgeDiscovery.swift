import Foundation
import Network
import Combine

enum ConnectionMode: String, CaseIterable, Identifiable {
    case autoScan = "Auto-Scan (Wi-Fi)"
    case tailscale = "Tailscale"
    case manual = "Manual"
    var id: String { rawValue }
}

final class BridgeDiscovery: ObservableObject {
    @Published var discoveredEndpoints: [String] = []
    @Published var isScanning = false
    private var browser: NWBrowser?

    func startScan() {
        stopScan()
        isScanning = true
        discoveredEndpoints.removeAll()

        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_wibuku-bridge._tcp", domain: nil), using: params)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async {
                self?.discoveredEndpoints = results.compactMap { result in
                    if case let .service(name, type, domain, _) = result.endpoint {
                        return "\(name).\(type)\(domain)"
                    }
                    return nil
                }
            }
        }

        browser.start(queue: .main)
        self.browser = browser
    }

    func stopScan() {
        browser?.cancel()
        browser = nil
        isScanning = false
    }
}
