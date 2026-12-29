import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var client: BridgeClient

    @State private var query = ""
    @State private var results: [AnimeItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            List {
                if isSearching {
                    ProgressView("Mencari melalui Android Bridge...")
                } else if let errorMessage {
                    Text(errorMessage)
                        .foregroundColor(.red)
                        .font(.caption)
                } else if results.isEmpty {
                    Text(query.isEmpty ? "Ketik judul anime untuk mencari." : "Belum ada hasil (endpoint pencarian akan dipetakan di Fase 2).")
                        .foregroundColor(.secondary)
                        .font(.subheadline)
                } else {
                    ForEach(results) { item in
                        NavigationLink(destination: AnimeDetailView(anime: item)) {
                            Text(item.title)
                        }
                    }
                }
            }
            .navigationTitle("Cari Anime")
            .searchable(text: $query, prompt: "Judul anime...")
            .onSubmit(of: .search) {
                Task { await performSearch() }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func performSearch() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isSearching = true
        errorMessage = nil
        do {
            results = try await client.searchAnime(query: query)
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}
