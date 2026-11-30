import Foundation
import UIKit

enum APIError: LocalizedError {
    case badURL
    case badResponse
    case unauthorized
    case server(String)
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .badURL: return "Adresse invalide."
        case .badResponse: return "Réponse inattendue du PC."
        case .unauthorized: return "Code PIN incorrect."
        case .server(let message): return message
        case .http(let code): return "Erreur du serveur (\(code))."
        }
    }
}

struct APIClient {
    let host: String
    let port: Int
    let pin: String

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private func makeURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        comps.port = port
        comps.path = path
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url, !(comps.host ?? "").isEmpty else { throw APIError.badURL }
        return url
    }

    private func perform(_ path: String,
                         query: [URLQueryItem] = [],
                         method: String = "GET",
                         body: [String: Any]? = nil,
                         timeout: TimeInterval = 4) async throws -> Data {
        var request = URLRequest(url: try makeURL(path, query: query), timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(pin, forHTTPHeaderField: "X-Pin")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? JSONDecoder().decode(ErrorBody.self, from: data) {
                throw APIError.server(err.error)
            }
            throw APIError.http(http.statusCode)
        }
        return data
    }

    func info(timeout: TimeInterval = 4) async throws -> ServerInfo {
        let data = try await perform("/api/info", timeout: timeout)
        let info = try JSONDecoder().decode(ServerInfo.self, from: data)
        guard info.app == "SlideRemote" else { throw APIError.badResponse }
        return info
    }

    func state() async throws -> ServerState {
        let data = try await perform("/api/state", timeout: 3)
        return try JSONDecoder().decode(ServerState.self, from: data)
    }

    func slides() async throws -> SlidesResponse {
        let data = try await perform("/api/slides", timeout: 20)
        return try JSONDecoder().decode(SlidesResponse.self, from: data)
    }

    @discardableResult
    func command(_ action: String, slide: Int? = nil) async throws -> ServerState {
        var body: [String: Any] = ["action": action]
        if let slide { body["slide"] = slide }
        let data = try await perform("/api/command", method: "POST", body: body, timeout: 8)
        return try JSONDecoder().decode(ServerState.self, from: data)
    }

    func image(slideId: Int, width: Int) async throws -> UIImage {
        let data = try await perform("/api/slide-image",
                                     query: [URLQueryItem(name: "id", value: String(slideId)),
                                             URLQueryItem(name: "w", value: String(width))],
                                     timeout: 15)
        guard let image = UIImage(data: data) else { throw APIError.badResponse }
        return image
    }
}
