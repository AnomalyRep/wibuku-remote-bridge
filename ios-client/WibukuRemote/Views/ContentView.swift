import SwiftUI

struct ContentView: View {
    @AppStorage("connectionMode") private var mode: ConnectionMode = .autoScan
    @AppStorage("manualBridgeURL") private var manualURL = "http://192.168.1.100:8787"
    @AppStorage("tailscaleBridgeURL") private var tailscaleURL = "http://100.x.x.x:8787"
    @AppStorage("bridgeToken") private var bridgeToken = "wibuku-secret-token"
    @AppStorage("wibukuApiBaseURL") private var apiBaseURL = "https://api.wibuku.app/v1"

    @State private var animeList: [AnimeItem] = AnimeItem.sampleList
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var statusBanner: String?

    private var activeBridgeURL: String {
        switch mode {
        case .autoScan, .manual:
            return manualURL
        case .tailscale:
            return tailscaleURL
        }
    }

    private var filteredAnime: [AnimeItem] {
        if searchText.isEmpty { return animeList }
        return animeList.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        TabView {
            NavigationView {
                ScrollView {
                    if let banner = statusBanner {
                        Text(banner)
                            .font(.caption)
                            .padding(8)
                            .frame(maxWidth: .infinity)
                            .background(Color.orange.opacity(0.15))
                            .cornerRadius(8)
                            .padding(.horizontal)
                    }

                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(filteredAnime) { anime in
                            NavigationLink(
                                destination: AnimeDetailView(
                                    anime: anime,
                                    bridgeURL: activeBridgeURL,
                                    bridgeToken: bridgeToken,
                                    apiBaseURL: apiBaseURL
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topTrailing) {
                                        AsyncImage(url: URL(string: anime.posterURL)) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: {
                                            Color.gray.opacity(0.2)
                                        }
                                        .frame(height: 210)
                                        .frame(maxWidth: .infinity)
                                        .cornerRadius(10)
                                        .clipped()

                                        Text(anime.latestEpisode)
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(Color.orange)
                                            .foregroundColor(.white)
                                            .cornerRadius(6)
                                            .padding(6)
                                    }

                                    Text(anime.title)
                                        .font(.subheadline.bold())
                                        .lineLimit(2)
                                        .foregroundColor(.primary)

                                    Text("★ \(anime.rating)")
                                        .font(.caption)
                                        .foregroundColor(.orange)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
                .navigationTitle("Wibuku iOS")
                .searchable(text: $searchText, prompt: "Cari anime...")
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            Task { await fetchLatestAnime() }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                }
            }
            .tabItem {
                Label("Anime", systemImage: "play.tv")
            }

            SettingsView()
                .tabItem {
                    Label("Bridge", systemImage: "antenna.radiowaves.left.and.right")
                }
        }
        .accentColor(.orange)
    }

    private func fetchLatestAnime() async {
        isLoading = true
        defer { isLoading = false }
        let target = "\(apiBaseURL)/anime/latest"
        do {
            let res = try await BridgeClient.shared.sendRequest(
                bridgeBaseURL: activeBridgeURL,
                token: bridgeToken,
                method: "GET",
                targetURL: target
            )
            if let body = res.body, let data = body.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([AnimeItem].self, from: data) {
                animeList = decoded
                statusBanner = nil
                return
            }
            statusBanner = "Terhubung ke Android (Status \(res.statusCode)), menampilkan data sample."
        } catch {
            statusBanner = "Bridge belum terhubung — menampilkan katalog sample."
        }
    }
}
