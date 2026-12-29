import Foundation

enum BridgeClientError: LocalizedError {
    case bridgeNotConfigured
    case invalidURL
    case httpError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .bridgeNotConfigured:
            return "Android Bridge belum dikonfigurasi. Buka tab Settings untuk scan atau isi IP Android."
        case .invalidURL:
            return "URL Android Bridge tidak valid."
        case .httpError(let code, let message):
            return "HTTP \(code): \(message)"
        case .decodingError(let msg):
            return "Gagal parsing data: \(msg)"
        }
    }
}

@MainActor
final class BridgeClient: ObservableObject {
    private static let authToken = "wibuku-secret-token"
    private let discovery: BridgeDiscovery

    init(discovery: BridgeDiscovery) {
        self.discovery = discovery
    }

    private var baseBridgeURL: String? {
        let normalized = BridgeDiscovery.normalizeURL(discovery.activeBridgeURL)
        return normalized.isEmpty ? nil : normalized
    }

    // MARK: - Bridge Diagnostics (/health, /logs, /session)

    func fetchHealth() async throws -> BridgeHealth {
        guard let base = baseBridgeURL else { throw BridgeClientError.bridgeNotConfigured }
        guard let url = URL(string: "\(base)/health") else { throw BridgeClientError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try validateHTTP(response, data: data)
        return try JSONDecoder().decode(BridgeHealth.self, from: data)
    }

    func fetchLogs() async throws -> BridgeLogsResponse {
        guard let base = baseBridgeURL else { throw BridgeClientError.bridgeNotConfigured }
        guard let url = URL(string: "\(base)/logs") else { throw BridgeClientError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try validateHTTP(response, data: data)
        return try JSONDecoder().decode(BridgeLogsResponse.self, from: data)
    }

    func fetchSession() async throws -> BridgeSessionResponse {
        guard let base = baseBridgeURL else { throw BridgeClientError.bridgeNotConfigured }
        guard let url = URL(string: "\(base)/session") else { throw BridgeClientError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try validateHTTP(response, data: data)
        return try JSONDecoder().decode(BridgeSessionResponse.self, from: data)
    }

    // MARK: - Proxied API Execution (POST /api/request)

    func executeRequest(
        method: String = "GET",
        path: String? = nil,
        fullURL: String? = nil,
        headers: [String: String]? = nil,
        body: String? = nil
    ) async throws -> BridgeProxyResponse {
        guard let base = baseBridgeURL else { throw BridgeClientError.bridgeNotConfigured }
        guard let endpoint = URL(string: "\(base)/api/request") else { throw BridgeClientError.invalidURL }

        let payload = BridgeProxyRequest(
            method: method,
            url: fullURL,
            path: path,
            headers: headers,
            body: body
        )

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(Self.authToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response, data: data)
        return try JSONDecoder().decode(BridgeProxyResponse.self, from: data)
    }

    func proxyMediaURL(for targetURL: String) -> URL? {
        guard let base = baseBridgeURL,
              let encoded = targetURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "\(base)/proxy?url=\(encoded)")
    }

    // MARK: - Fase 1 Endpoints (akan dipetakan 1:1 ke endpoint asli Wibuku di Fase 2)

    func fetchCatalog() async throws -> [AnimeItem] {
        // Di Fase 2, path ini akan diganti dengan endpoint katalog asli dari /logs Android
        _ = try await fetchHealth()
        return []
    }

    func searchAnime(query: String) async throws -> [AnimeItem] {
        // Di Fase 2, path ini akan memanggil executeRequest(method: "GET", path: "...")
        _ = query
        _ = try await fetchHealth()
        return []
    }

    func fetchEpisodes(animeId: String) async throws -> [EpisodeItem] {
        _ = animeId
        _ = try await fetchHealth()
        return []
    }

    private func validateHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw BridgeClientError.httpError(-1, "Respons bukan HTTP")
        }
        guard (200...299).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw BridgeClientError.httpError(http.statusCode, text)
        }
    }
}
