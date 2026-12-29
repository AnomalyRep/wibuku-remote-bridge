import SwiftUI

struct AnimeDetailView: View {
    @EnvironmentObject private var client: BridgeClient
    let anime: AnimeItem

    @State private var episodes: [EpisodeItem] = []
    @State private var isLoading = false

    var body: some View {
        List {
            Section("Info") {
                Text(anime.title)
                    .font(.title3.bold())
                if let synopsis = anime.synopsis, !synopsis.isEmpty {
                    Text(synopsis)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }

            Section("Episode") {
                if isLoading {
                    ProgressView()
                } else if episodes.isEmpty {
                    Text("Daftar episode akan tersedia setelah pemetaan API Fase 2.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    ForEach(episodes) { ep in
                        NavigationLink(destination: PlayerView(episode: ep)) {
                            Text("Episode \(ep.number) — \(ep.title)")
                        }
                    }
                }
            }
        }
        .navigationTitle(anime.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            episodes = (try? await client.fetchEpisodes(animeId: anime.id)) ?? []
            isLoading = false
        }
    }
}
