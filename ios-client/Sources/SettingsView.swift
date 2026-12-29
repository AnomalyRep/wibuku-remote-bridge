import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var discovery: BridgeDiscovery
    @EnvironmentObject private var client: BridgeClient

    @State private var manualInput: String = ""
    @State private var isCheckingHealth = false
    @State private var isSyncingSession = false
    @State private var logsPreview: [BridgeLogEntry] = []
    @State private var diagnosticError: String?

    var body: some View {
        NavigationView {
            Form {
                Section("Mode Koneksi Android Bridge") {
                    Picker("Mode", selection: $discovery.mode) {
                        ForEach(BridgeConnectionMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if discovery.mode == .autoScan {
                        HStack {
                            Button {
                                discovery.startAutoScan()
                            } label: {
                                Label(
                                    discovery.isScanning ? "Memindai..." : "Scan Wi-Fi Sekarang",
                                    systemImage: "dot.radiowaves.left.and.right"
                                )
                            }
                            .disabled(discovery.isScanning)

                            Spacer()

                            if discovery.isScanning {
                                ProgressView()
                            }
                        }

                        Text(discovery.scanStatusText)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        TextField(
                            discovery.mode == .tailscale ? "100.x.y.z:8787" : "192.168.1.10:8787",
                            text: $manualInput
                        )
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                        Button("Simpan & Cek /health") {
                            discovery.activeBridgeURL = manualInput
                            manualInput = discovery.activeBridgeURL
                            Task { await runHealthCheck() }
                        }
                    }
                }

                if !discovery.discoveredBridges.isEmpty {
                    Section("Hasil Scan (Ketuk untuk Pilih)") {
                        ForEach(discovery.discoveredBridges) { bridge in
                            Button {
                                Task {
                                    await discovery.selectBridge(bridge)
                                    manualInput = discovery.activeBridgeURL
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(bridge.name)
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                        Text(bridge.url)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Text("Sumber: \(bridge.source)")
                                            .font(.caption2)
                                            .foregroundColor(.accentColor)
                                    }
                                    Spacer()
                                    if discovery.activeBridgeURL == bridge.url {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.green)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Bridge Aktif & Sinkronisasi Session") {
                    HStack {
                        Text("URL Bridge")
                        Spacer()
                        Text(discovery.activeBridgeURL.isEmpty ? "-" : discovery.activeBridgeURL)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.trailing)
                    }

                    Button {
                        Task { await runHealthCheck() }
                    } label: {
                        HStack {
                            Text("Cek Status /health")
                            Spacer()
                            if isCheckingHealth { ProgressView() }
                        }
                    }
                    .disabled(discovery.activeBridgeURL.isEmpty || isCheckingHealth)

                    Button {
                        Task { await runSessionSync() }
                    } label: {
                        HStack {
                            Text("Sinkronkan Session (/session)")
                            Spacer()
                            if isSyncingSession { ProgressView() }
                        }
                    }
                    .disabled(discovery.activeBridgeURL.isEmpty || isSyncingSession)

                    if let health = discovery.lastHealth {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Bridge Terhubung (\(health.status))", systemImage: "checkmark.shield.fill")
                                .foregroundColor(.green)
                            Text("Headers tertangkap: \(health.capturedHeadersCount) | Log API: \(health.logsCount)")
                                .font(.caption)
                            Text("Detected Base URL: \(health.baseApiUrl ?? "Belum terdeteksi")")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else if let err = discovery.lastError {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    if let synced = client.syncedSession {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Session Tersimpan di iOS (Mode Direct Aktif)", systemImage: "bolt.fill")
                                .font(.caption.bold())
                                .foregroundColor(.accentColor)
                            Text("Base API: \(synced.baseApiUrl)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Text("Headers tersinkron: \(synced.headers.count)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section("Diagnostik Fase 2 (/logs)") {
                    Button("Muat /logs (50 URL terakhir)") {
                        Task { await loadLogs() }
                    }
                    .disabled(discovery.activeBridgeURL.isEmpty)

                    if let diagnosticError {
                        Text(diagnosticError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    ForEach(logsPreview.prefix(15)) { log in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(log.method) [\(log.statusCode)]")
                                .font(.caption2.bold())
                                .foregroundColor(.accentColor)
                            Text(log.url)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .navigationTitle("Android Bridge")
            .onAppear {
                manualInput = discovery.activeBridgeURL
            }
        }
        .navigationViewStyle(.stack)
    }

    private func runHealthCheck() async {
        isCheckingHealth = true
        await discovery.checkHealth()
        isCheckingHealth = false
    }

    private func runSessionSync() async {
        isSyncingSession = true
        diagnosticError = nil
        do {
            _ = try await client.syncSession()
        } catch {
            diagnosticError = error.localizedDescription
        }
        isSyncingSession = false
    }

    private func loadLogs() async {
        diagnosticError = nil
        do {
            let res = try await client.fetchLogs()
            logsPreview = res.logs
        } catch {
            diagnosticError = error.localizedDescription
        }
    }
}
