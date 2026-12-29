import Foundation

struct AnimeItem: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let posterURL: String
    let latestEpisode: String
    let rating: String
    let synopsis: String
    let genres: [String]
}

struct EpisodeItem: Identifiable, Codable, Hashable {
    let id: String
    let number: Int
    let title: String
    let streamURL: String
}

extension AnimeItem {
    static let sampleList: [AnimeItem] = [
        AnimeItem(
            id: "1",
            title: "Solo Leveling: Arise from the Shadow",
            posterURL: "https://cdn.myanimelist.net/images/anime/1926/140799.jpg",
            latestEpisode: "Ep 12",
            rating: "8.7",
            synopsis: "Sung Jinwoo melanjutkan perjalanannya sebagai Hunter terkuat.",
            genres: ["Action", "Fantasy"]
        ),
        AnimeItem(
            id: "2",
            title: "Sousou no Frieren",
            posterURL: "https://cdn.myanimelist.net/images/anime/1015/138006.jpg",
            latestEpisode: "Ep 28",
            rating: "9.3",
            synopsis: "Petualangan elf penyihir Frieren setelah mengalahkan Raja Iblis.",
            genres: ["Adventure", "Drama", "Fantasy"]
        ),
        AnimeItem(
            id: "3",
            title: "One Piece",
            posterURL: "https://cdn.myanimelist.net/images/anime/1244/138851.jpg",
            latestEpisode: "Ep 1122",
            rating: "8.7",
            synopsis: "Monkey D. Luffy dan kru Topi Jerami mencari harta karun One Piece.",
            genres: ["Action", "Adventure"]
        )
    ]
}
