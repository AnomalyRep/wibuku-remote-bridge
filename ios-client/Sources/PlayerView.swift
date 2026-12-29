import SwiftUI
import AVKit

struct PlayerView: View {
    @EnvironmentObject private var client: BridgeClient
    let episode: EpisodeItem

    @State private var player: AVPlayer?

    var body: some View {
        VStack {
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Menyiapkan stream melalui Android Bridge...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Episode \(episode.number)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let raw = episode.streamPathOrURL,
               let proxied = client.proxyMediaURL(for: raw) {
                let avPlayer = AVPlayer(url: proxied)
                player = avPlayer
                avPlayer.play()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}
