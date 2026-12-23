import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Testing

@testable import XcodeCloudMCP

/// Replays synthetic JSON:API documents, recording only paths, query items, methods and JSON bodies.
actor Provider {
    var resources: JSON
    private(set) var calls: [JSON] = []
    private(set) var authorized: [Bool] = []
    init(_ resources: JSON = [:]) { self.resources = resources }
    nonisolated var api: CloudAPI {
        CloudAPI(token: { "fixture" }, send: { request, body, limit in try await self.respond(request, body, limit) })
    }

    /// Loads the synthetic responses and recorded 0.8.0 contract from the test bundle.
    static func fixture() throws -> JSON {
        let path = try #require(
            Bundle.module.url(forResource: "Contracts", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(JSON.self, from: Data(contentsOf: path))
    }

    /// Returns fixture bytes or a simulated connection loss for an unmapped endpoint.
    private func respond(_ request: HTTPRequest, _ body: Data?, _ limit: Int) throws -> (HTTPResponse, Data) {
        let url = try #require(URLRequest(httpRequest: request)?.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        var query: JSON = [:]
        for item in components.queryItems ?? [] { query[item.name] = .string(item.value ?? "") }
        let payload = try body.map { try JSONDecoder().decode(JSON.self, from: $0) } ?? .null
        calls.append([
            "path": .string(url.path), "query": query, "body": payload, "method": .string(request.method.rawValue),
        ])
        authorized.append(request.headerFields[.authorization] == "Bearer fixture")
        if url.host == "files.invalid" { return (HTTPResponse(status: .ok), Data("error: test".utf8)) }
        let key = String(url.path.dropFirst(4))
        let resource = resources[key]
        guard resource != .null else { throw URLError(.networkConnectionLost) }
        let bytes = try JSONEncoder().encode(resource)
        #expect(bytes.count <= limit)
        return (HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), bytes)
    }
}
