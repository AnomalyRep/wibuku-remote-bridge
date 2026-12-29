import Foundation

enum BridgeClientError: LocalizedError {
    case bridgeNotConfigured
    case sessionNotSynced
    case invalidURL
    case httpError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .bridgeNotConfigured:
            return "Android Bridge belum dikonfigurasi. Buka tab Bridge untuk scan atau isi IP Android."
        case .sessionNotSynced:
            return "Session Wibuku belum disinkronkan dari Android (/session)."
        case .invalidURL:
            return "URL tidak valid."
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
    private static let sessionStorageKey = "wibuku.hybrid.syncedSession"

    @Published private(set) var syncedSession: SyncedSession?

    private let discovery: BridgeDiscovery

    init(discovery: BridgeDiscovery) {
        self.discovery = discovery
        if let data = UserDefaults.standard.data(forKey: Self.sessionStorageKey),
           let decoded = try? JSONDecoder().decode(SyncedSession.self, from: data) {
            self.syncedSession = decoded
        }
    }

    private var baseBridgeURL: String? {
        let normalized = BridgeDiscovery.normalizeURL(discovery.activeBridgeURL)
        return normalized.isEmpty ? nil : normalized
    }

    // MARK: - Android Bridge Endpoints (/health, /logs, /session)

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

    @discardableResult
    func syncSession() async throws -> SyncedSession {
        guard let base = baseBridgeURL else { throw BridgeClientError.bridgeNotConfigured }
        guard let url = URL(string: "\(base)/session") else { throw BridgeClientError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        try validateHTTP(response, data: data)

        let sessionResp = try JSONDecoder().decode(BridgeSessionResponse.self, from: data)
        guard let apiBase = sessionResp.baseApiUrl, !apiBase.isEmpty else {
            throw BridgeClientError.sessionNotSynced
        }

        let synced = SyncedSession(
            baseApiUrl: BridgeDiscovery.normalizeURL(apiBase),
            headers: sessionResp.headers,
            syncedAt: Date()
        )
        if let encoded = try? JSONEncoder().encode(synced) {
            UserDefaults.standard.set(encoded, forKey: Self.sessionStorageKey)
        }
        self.syncedSession = synced
        return synced
    }

    func clearSyncedSession() {
        UserDefaults.standard.removeObject(forKey: Self.sessionStorageKey)
        syncedSession = nil
    }

    // MARK: - Hybrid Direct Request (iOS -> Wibuku Server, auto-refresh / fallback on 401/403)

    func requestDirect(
        method: String = "GET",
        path: String? = nil,
        fullURL: String? = nil,
        extraHeaders: [String: String]? = nil,
        body: Data? = nil,
        allowFallbackProxy: Bool = true
    ) async throws -> Data {
        var session = syncedSession
        if session == nil {
            session = try await syncSession()
        }
        guard let activeSession = session else {
            throw BridgeClientError.sessionNotSynced
        }

        let targetURLString = try resolveTargetURL(baseApiUrl: activeSession.baseApiUrl, path: path, fullURL: fullURL)
        let (status, data) = try await performDirectHTTP(
            method: method,
            urlString: targetURLString,
            sessionHeaders: activeSession.headers,
            extraHeaders: extraHeaders,
            body: body
        )

        if (200...299).contains(status) {
            return data
        }

        // Session expired (401/403): refresh /session from Android and retry direct once
        if status == 401 || status == 403 {
            if let refreshed = try? await syncSession() {
                let retryURL = try resolveTargetURL(baseApiUrl: refreshed.baseApiUrl, path: path, fullURL: fullURL)
                let (retryStatus, retryData) = try await performDirectHTTP(
                    method: method,
                    urlString: retryURL,
                    sessionHeaders: refreshed.headers,
                    extraHeaders: extraHeaders,
                    body: body
                )
                if (200...299).contains(retryStatus) {
                    return retryData
                }
            }

            // Fallback to Android POST /api/request if still blocked
            if allowFallbackProxy, baseBridgeURL != nil {
                let bodyText = body.flatMap { String(data: $0, encoding: .utf8) }
                let proxyResp = try await executeFallbackProxy(
                    method: method,
                    path: path,
                    fullURL: fullURL,
                    headers: extraHeaders,
                    body: bodyText
                )
                if (200...299).contains(proxyResp.statusCode) {
                    return Data(proxyResp.body.utf8)
                }
                throw BridgeClientError.httpError(proxyResp.statusCode, proxyResp.body)
            }
        }

        let message = String(data: data, encoding: .utf8) ?? "HTTP Error"
        throw BridgeClientError.httpError(status, message)
    }

    func executeFallbackProxy(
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

    // MARK: - Fase 1 Placeholder Endpoints (akan dipetakan 1:1 di Fase 2)

    func fetchCatalog() async throws -> [AnimeItem] {
        // Di Fase 2, memanggil requestDirect(method: "GET", path: "...")
        if syncedSession == nil && baseBridgeURL != nil {
            _ = try? await syncSession()
        }
        return []
    }

    func searchAnime(query: String) async throws -> [AnimeItem] {
        _ = query
        if syncedSession == nil && baseBridgeURL != nil {
            _ = try? await syncSession()
        }
        return []
    }

    func fetchEpisodes(animeId: String) async throws -> [EpisodeItem] {
        _ = animeId
        return []
    }

    // MARK: - Helpers

    private func resolveTargetURL(baseApiUrl: String, path: String?, fullURL: String?) throws -> String {
        if let full = fullURL, !full.isEmpty {
            return full
        }
        guard let path, !path.isEmpty else {
            throw BridgeClientError.invalidURL
        }
        let cleanBase = baseApiUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        return "\(cleanBase)\(cleanPath)"
    }

    private func performDirectHTTP(
        method: String,
        urlString: String,
        sessionHeaders: [String: String],
        extraHeaders: [String: String]?,
        body: Data?
    ) async throws -> (Int, Data) {
        guard let url = URL(string: urlString) else {
            throw BridgeClientError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20.0
        for (k, v) in sessionHeaders {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let extraHeaders {
            for (k, v) in extraHeaders {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BridgeClientError.httpError(-1, "Respons bukan HTTP")
        }
        return (http.statusCode, data)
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
