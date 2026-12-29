import Foundation

// MARK: - Bridge Protocol Models

struct BridgeHealth: Codable, Equatable {
    let status: String
    let service: String
    let port: Int
    let nsdRegistered: Bool?
    let capturedHeadersCount: Int
    let detectedBaseUrl: String?
    let logsCount: Int
}

struct BridgeLogEntry: Codable, Identifiable, Hashable {
    var id: String { "\(timestamp)-\(method)-\(url)" }
    let timestamp: String
    let method: String
    let url: String
    let statusCode: Int
}

struct BridgeLogsResponse: Codable {
    let count: Int
    let logs: [BridgeLogEntry]
}

struct BridgeSessionResponse: Codable {
    let detectedBaseUrl: String?
    let capturedHeadersCount: Int
    let capturedHeaders: [String: String]
}

struct BridgeProxyRequest: Codable {
    let method: String
    let url: String?
    let path: String?
    let headers: [String: String]?
    let body: String?
}

struct BridgeProxyResponse: Codable {
    let statusCode: Int
    let url: String
    let contentType: String?
    let body: String
}

// MARK: - Discovery Models

enum BridgeConnectionMode: String, CaseIterable, Identifiable {
    case autoScan = "Auto-Scan (Wi-Fi)"
    case tailscale = "Tailscale"
    case manual = "Manual"

    var id: String { rawValue }
}

struct DiscoveredBridge: Identifiable, Hashable {
    var id: String { url }
    let name: String
    let url: String
    let source: String
    let health: BridgeHealth?
}

// MARK: - Fase 1 Placeholder Domain Models (akan disesuaikan 1:1 di Fase 2)

struct AnimeItem: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let posterURL: String?
    let rating: String?
    let latestEpisode: String?
    let synopsis: String?
}

struct EpisodeItem: Identifiable, Hashable, Codable {
    let id: String
    let number: String
    let title: String
    let streamPathOrURL: String?
}
