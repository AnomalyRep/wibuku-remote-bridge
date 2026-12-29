import SwiftUI
import AVKit
import AVFoundation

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
                    Text("Menyiapkan stream direct...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Episode \(episode.number)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let raw = episode.streamURL, let url = URL(string: raw) {
                let headers = client.syncedSession?.headers ?? [:]
                let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                let item = AVPlayerItem(asset: asset)
                let avPlayer = AVPlayer(playerItem: item)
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
