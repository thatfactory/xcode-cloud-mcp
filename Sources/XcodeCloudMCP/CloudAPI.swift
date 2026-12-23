import Foundation
import HTTPTypes
import HTTPTypesFoundation

/// Owns authenticated JSON:API traffic and separate signed file downloads.
struct CloudAPI: Sendable {
    /// Carries included resources across pages and records truncation.
    struct Page {
        var data: [JSON] = []
        var included: [JSON] = []
        var hasMore = false
    }

    static let origin = "api.appstoreconnect.apple.com"
    let token: @Sendable () async throws -> String
    var send: Transport.Send = Transport.send

    /// Reads a single JSON:API document from the fixed API origin.
    func read(_ path: String, _ query: [String: String] = [:]) async throws -> JSON {
        try await request(url(path, query))
    }

    /// Issues one write and attaches reconciliation instructions to uncertain results.
    func mutate(_ method: HTTPRequest.Method, path: String, data: JSON) async throws -> JSON {
        do {
            return try await request(url(path, [:]), method: method, body: JSONEncoder().encode(["data": data]))
        } catch {
            Diagnostics.event("Mutation failed or response unavailable", failed: true)
            let prefix = (error as? Failure)?.message ?? "No confirmed response."
            let recovery =
                method == .post
                ? "Inspect list_build_runs before another start." : "Check get_workflow_details before another edit."
            throw Failure("\(prefix) \(recovery)")
        }
    }

    /// Follows same-origin links until a match, scan limit or terminal page.
    func list(_ path: String, _ query: [String: String] = [:], limit: Int? = nil, until: ((JSON) -> Bool)? = nil)
        async throws -> Page
    {
        var page = Page()
        var visited = Set<URL>()
        var next = try url(path, query)
        var budget = 32 * 1024 * 1024
        while true {
            guard visited.count < 200, visited.insert(next).inserted else {
                throw Failure("Unexpected pagination cycle or page count.")
            }
            let response = try await request(next)
            budget -= try JSONEncoder().encode(response).count
            guard budget >= 0 else { throw Failure("Too many results. Narrow the request.") }
            let records: [JSON]
            switch response["data"] {
            case .array(let array): records = array
            case .object: records = [response["data"]]
            default: throw Failure("Invalid list response.")
            }
            page.included += response["included"].items
            let link = response["links"]["next"].text
            for (index, record) in records.enumerated() {
                page.data.append(record)
                if page.data.count == limit || until?(record) == true {
                    page.hasMore = index + 1 < records.count || link != nil
                    return page
                }
            }
            guard let link else { return page }
            guard let target = URL(string: link), Self.isAPI(target) else {
                throw Failure("Unexpected pagination origin.")
            }
            next = target
        }
    }

    /// Fetches a bounded artifact without sending the API token to a storage host.
    func download(_ address: String, limit: Int) async throws -> Data {
        var current = URL(string: address)
        var remaining = limit
        for _ in 0...5 {
            try Task.checkCancellation()
            guard let target = current, target.scheme == "https", target.host != nil, target.user == nil,
                target.password == nil, remaining > 0
            else { throw Failure("Invalid artifact address.") }
            var request = HTTPRequest(method: .get, url: target)
            if Self.isAPI(target) { request.headerFields[.authorization] = "Bearer \(try await token())" }
            let (response, data) = try await send(request, nil, remaining)
            if response.status.kind == .successful { return data }
            guard
                [.movedPermanently, .found, .seeOther, .temporaryRedirect, .permanentRedirect].contains(
                    response.status),
                let location = response.headerFields[.location]
            else { throw Failure("Artifact download failed.") }
            // Recreate each GET so redirected signed storage requests inherit no access token.
            current = URL(string: location, relativeTo: target)?.absoluteURL
            remaining -= data.count
        }
        throw Failure("Too many artifact redirects.")
    }

    // MARK: - Private
    /// Restricts authenticated requests to the default HTTPS App Store Connect origin.
    private static func isAPI(_ target: URL) -> Bool {
        target.scheme == "https" && target.host?.lowercased() == origin && (target.port ?? 443) == 443
            && target.user == nil && target.password == nil
    }

    /// Escapes path and query items independently.
    private func url(_ path: String, _ query: [String: String]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.origin
        components.path = "/v1/" + path
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw Failure("Invalid request path.") }
        return url
    }

    /// Checks cancellation, origin, HTTP status and JSON media type before exposing provider data.
    private func request(_ target: URL, method: HTTPRequest.Method = .get, body: Data? = nil) async throws -> JSON {
        try Task.checkCancellation()
        guard Self.isAPI(target) else { throw Failure("Unexpected API origin.") }
        var request = HTTPRequest(method: method, url: target)
        request.headerFields[.authorization] = "Bearer \(try await token())"
        request.headerFields[.contentType] = "application/json"
        let (response, data) = try await send(request, body, 8 * 1024 * 1024)
        guard response.status.kind == .successful else { throw Failure("API Error (\(response.status.code)).") }
        guard response.headerFields[.contentType]?.lowercased().contains("application/json") == true,
            let document = try? JSONDecoder().decode(JSON.self, from: data), document["data"] != .null
        else {
            throw Failure("Unexpected response from App Store Connect.")
        }
        return document
    }
}
