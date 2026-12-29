import SwiftUI

struct ContentView: View {
    @AppStorage("connectionMode") private var mode: ConnectionMode = .autoScan
    @AppStorage("manualBridgeURL") private var manualURL = "http://192.168.1.100:8787"
    @AppStorage("tailscaleBridgeURL") private var tailscaleURL = "http://100.x.x.x:8787"
    @AppStorage("bridgeToken") private var bridgeToken = "wibuku-secret-token"

    @StateObject private var discovery = BridgeDiscovery()

    @State private var method = "GET"
    @State private var targetURL = "https://httpbin.org/get"
    @State private var requestBody = ""
    @State private var responseText = ""
    @State private var statusCodeText = "-"
    @State private var isLoading = false

    private var activeBridgeURL: String {
        switch mode {
        case .autoScan:
            return manualURL
        case .tailscale:
            return tailscaleURL
        case .manual:
            return manualURL
        }
    }

    var body: some View {
        NavigationView {
            Form {
                Section("Koneksi Bridge") {
                    Picker("Mode", selection: $mode) {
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
                }

                Section("Request ke Android (Wibuku)") {
                    Picker("Method", selection: $method) {
                        Text("GET").tag("GET")
                        Text("POST").tag("POST")
                    }
                    .pickerStyle(.segmented)

                    TextField("Target URL", text: $targetURL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    if method == "POST" {
                        TextEditor(text: $requestBody)
                            .frame(height: 80)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
                    }

                    Button {
                        Task { await send() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView()
                            } else {
                                Text("Kirim via Android")
                                    .bold()
                            }
                            Spacer()
                        }
                    }
                    .disabled(isLoading)
                }

                Section("Response (Status: \(statusCodeText))") {
                    ScrollView {
                        Text(responseText.isEmpty ? "Belum ada response" : responseText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 160)
                }
            }
            .navigationTitle("Wibuku Bridge")
        }
    }

    private func send() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let res = try await BridgeClient.shared.sendRequest(
                bridgeBaseURL: activeBridgeURL,
                token: bridgeToken,
                method: method,
                targetURL: targetURL,
                body: requestBody
            )
            statusCodeText = "\(res.statusCode)"
            if let err = res.error {
                responseText = "Error: \(err)"
            } else {
                responseText = res.body ?? "(empty body)"
            }
        } catch {
            statusCodeText = "ERR"
            responseText = error.localizedDescription
        }
    }
}
