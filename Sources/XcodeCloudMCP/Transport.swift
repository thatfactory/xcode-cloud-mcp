import Foundation
import HTTPTypes
import HTTPTypesFoundation

/// The URLSession bridge is needed for streaming a bounded response to a request with an HTTP body.
final class Transport: NSObject, URLSessionTaskDelegate {
    typealias Send = @Sendable (HTTPRequest, Data?, Int) async throws -> (HTTPResponse, Data)

    /// Streams a typed HTTP response into memory only within the requested byte budget.
    static func send(_ request: HTTPRequest, body: Data?, limit: Int) async throws -> (HTTPResponse, Data) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let bytes: URLSession.AsyncBytes
        let response: HTTPResponse
        if let body {
            guard var native = URLRequest(httpRequest: request) else { throw Failure("Invalid request.") }
            native.httpBody = body
            let (stream, raw) = try await session.bytes(for: native, delegate: Transport())
            guard let converted = (raw as? HTTPURLResponse)?.httpResponse else {
                throw Failure("Invalid HTTP response.")
            }
            bytes = stream
            response = converted
        } else {
            (bytes, response) = try await session.bytes(for: request, delegate: Transport())
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw Failure("Response exceeds the size limit.") }
            result.append(byte)
        }
        return (response, result)
    }

    /// Declines automatic redirects to avoid credential forwarding or duplicate writes.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never repeat a mutation or forward credentials to a redirect target.
        completionHandler(nil)
    }
}
