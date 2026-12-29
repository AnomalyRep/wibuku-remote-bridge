import SwiftUI
import AVKit

struct PlayerView: View {
    let episode: EpisodeItem
    let animeTitle: String
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            if let player = player {
                VideoPlayer(player: player)
                    .aspectRatio(16/9, contentMode: .fit)
                    .background(Color.black)
            } else {
                ZStack {
                    Color.black
                    ProgressView("Memuat video...")
                        .foregroundColor(.white)
                }
                .aspectRatio(16/9, contentMode: .fit)
            }

            List {
                Section("Sedang Diputar") {
                    Text(animeTitle)
                        .font(.headline)
                    Text("Episode \(episode.number): \(episode.title)")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                Section("Stream URL (via Android Bridge)") {
                    Text(episode.streamURL)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Episode \(episode.number)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let url = URL(string: episode.streamURL) {
                let avPlayer = AVPlayer(url: url)
                self.player = avPlayer
                avPlayer.play()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
