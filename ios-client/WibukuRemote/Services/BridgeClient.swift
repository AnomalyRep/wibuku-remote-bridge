import Foundation

struct BridgeRequestBody: Codable {
    let method: String
    let url: String
    let headers: [String: String]
    let body: String?
}

struct BridgeResponse: Codable {
    let requestId: String?
    let statusCode: Int
    let headers: [String: String]?
    let body: String?
    let error: String?
}

final class BridgeClient {
    static let shared = BridgeClient()
    private init() {}

    func sendRequest(
        bridgeBaseURL: String,
        token: String,
        method: String,
        targetURL: String,
        headers: [String: String] = [:],
        body: String? = nil
    ) async throws -> BridgeResponse {
        let cleanBase = bridgeBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)/api/request") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 25

        let payload = BridgeRequestBody(
            method: method,
            url: targetURL,
            headers: headers,
            body: body?.isEmpty == true ? nil : body
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(BridgeResponse.self, from: data)
    }
}
