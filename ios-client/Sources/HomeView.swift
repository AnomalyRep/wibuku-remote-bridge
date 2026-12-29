import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var discovery: BridgeDiscovery
    @EnvironmentObject private var client: BridgeClient

    @State private var items: [AnimeItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            Group {
                if discovery.activeBridgeURL.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("Android Bridge Belum Terhubung")
                            .font(.headline)
                        Text("Buka tab Bridge untuk Auto-Scan Wi-Fi atau masukkan IP Android:8787.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                } else if isLoading {
                    ProgressView("Memuat katalog via Android Bridge...")
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                        Button("Coba Lagi") {
                            Task { await loadCatalog() }
                        }
                    }
                    .padding()
                } else if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tv")
                            .font(.system(size: 44))
                            .foregroundColor(.accentColor)
                        Text("Fase 1 Bridge Siap")
                            .font(.headline)
                        Text("Bridge terhubung ke \(discovery.activeBridgeURL).\nKatalog & UI 1:1 akan dipetakan setelah Fase 2 (/logs & JSON Wibuku).")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                } else {
                    List(items) { item in
                        NavigationLink(destination: AnimeDetailView(anime: item)) {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.secondary.opacity(0.2))
                                    .frame(width: 56, height: 80)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.headline)
                                    if let ep = item.latestEpisode {
                                        Text(ep)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Wibuku")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await loadCatalog() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(discovery.activeBridgeURL.isEmpty || isLoading)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func loadCatalog() async {
        isLoading = true
        errorMessage = nil
        do {
            items = try await client.fetchCatalog()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
