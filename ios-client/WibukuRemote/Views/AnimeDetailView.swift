import SwiftUI

struct AnimeDetailView: View {
    let anime: AnimeItem
    let bridgeURL: String
    let bridgeToken: String
    let apiBaseURL: String

    @State private var episodes: [EpisodeItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    AsyncImage(url: URL(string: anime.posterURL)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.gray.opacity(0.2)
                    }
                    .frame(width: 110, height: 155)
                    .cornerRadius(10)
                    .clipped()

                    VStack(alignment: .leading, spacing: 8) {
                        Text(anime.title)
                            .font(.title3.bold())
                        Text("Rating: \(anime.rating) • \(anime.latestEpisode)")
                            .font(.subheadline)
                            .foregroundColor(.orange)
                        Text(anime.genres.joined(separator: ", "))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Text(anime.synopsis)
                    .font(.body)
                    .foregroundColor(.secondary)

                Divider()

                Text("Daftar Episode")
                    .font(.headline)

                if isLoading {
                    ProgressView("Mengambil episode via Android...")
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    ForEach(episodes) { ep in
                        NavigationLink(destination: PlayerView(episode: ep, animeTitle: anime.title)) {
                            HStack {
                                Image(systemName: "play.circle.fill")
                                    .foregroundColor(.orange)
                                    .font(.title2)
                                VStack(alignment: .leading) {
                                    Text("Episode \(ep.number)")
                                        .font(.subheadline.bold())
                                    Text(ep.title)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
            .padding()
        }
        .navigationTitle("Detail Anime")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadEpisodes()
        }
    }

    private func loadEpisodes() async {
        isLoading = true
        defer { isLoading = false }
        let target = "\(apiBaseURL)/anime/\(anime.id)/episodes"
        do {
            let res = try await BridgeClient.shared.sendRequest(
                bridgeBaseURL: bridgeURL,
                token: bridgeToken,
                method: "GET",
                targetURL: target
            )
            if let body = res.body, let data = body.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([EpisodeItem].self, from: data) {
                episodes = decoded
                return
            }
        } catch {
            errorMessage = "Mode offline/sample (Bridge: \(error.localizedDescription))"
        }

        // Fallback sample episodes if bridge is not connected yet
        if episodes.isEmpty {
            episodes = (1...5).map { num in
                EpisodeItem(
                    id: "\(anime.id)-\(num)",
                    number: num,
                    title: "Episode \(num)",
                    streamURL: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4"
                )
            }
        }
    }
}
