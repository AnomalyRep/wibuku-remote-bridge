import SwiftUI

struct SettingsView: View {
    @AppStorage("connectionMode") private var mode: ConnectionMode = .autoScan
    @AppStorage("manualBridgeURL") private var manualURL = "http://192.168.1.100:8787"
    @AppStorage("tailscaleBridgeURL") private var tailscaleURL = "http://100.x.x.x:8787"
    @AppStorage("bridgeToken") private var bridgeToken = "wibuku-secret-token"
    @AppStorage("wibukuApiBaseURL") private var apiBaseURL = "https://api.wibuku.app/v1"

    @StateObject private var discovery = BridgeDiscovery()
    @State private var healthStatus = "Belum dicek"

    var activeBridgeURL: String {
        switch mode {
        case .autoScan, .manual:
            return manualURL
        case .tailscale:
            return tailscaleURL
        }
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Koneksi ke HP Android (LSPosed)") {
                    Picker("Mode Jaringan", selection: $mode) {
                        ForEach(ConnectionMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }

                    if mode == .autoScan {
                        Button(discovery.isScanning ? "Scanning..." : "Scan Wi-Fi (mDNS)") {
                            discovery.startScan()
                        }
                        ForEach(discovery.discoveredEndpoints, id: \.self) { ep in
                            Text(ep).font(.caption).foregroundColor(.secondary)
                        }
                    } else if mode == .tailscale {
                        TextField("Tailscale URL (http://100.x.x.x:8787)", text: $tailscaleURL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    } else {
                        TextField("Manual URL (http://192.168.x.x:8787)", text: $manualURL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                    }

                    SecureField("Bridge Token", text: $bridgeToken)

                    Button("Cek Koneksi Android") {
                        Task { await checkHealth() }
                    }
                    Text("Status: \(healthStatus)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Section("API Wibuku") {
                    TextField("Base API URL", text: $apiBaseURL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                }
            }
            .navigationTitle("Pengaturan Bridge")
        }
    }

    private func checkHealth() async {
        guard let url = URL(string: "\(activeBridgeURL)/health") else {
            healthStatus = "URL tidak valid"
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            healthStatus = String(data: data, encoding: .utf8) ?? "OK"
        } catch {
            healthStatus = "Gagal: \(error.localizedDescription)"
        }
    }
}
