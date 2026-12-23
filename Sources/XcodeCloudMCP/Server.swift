import Foundation
import MCP

/// Connects the native executable to MCP over standard input and output.
@main
enum Server {
    /// Loads credentials before serving and reports startup failures only to stderr.
    static func main() async {
        do {
            let tokens = TokenProvider(try Credentials.load())
            let api = CloudAPI(token: { try await tokens.token() })
            let server = try await makeServer(service: CloudService(api: api))
            try await server.start(transport: StdioTransport())
            Diagnostics.event("Server started")
            try await server.waitUntilFinished()
            Diagnostics.event("Server stopped")
        } catch {
            Diagnostics.event("Server unavailable", failed: true)
            let message = (error as? Failure)?.message ?? "Xcode Cloud MCP could not start or read stdio."
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }

    /// Loads the tool schemas from the executable's packaged resource bundle.
    static func catalog() throws -> [Tool] {
        guard let url = Bundle.module.url(forResource: "Tools", withExtension: "json") else {
            throw Failure("Tool catalog missing. Reinstall the native package.")
        }
        return try JSONDecoder().decode([Tool].self, from: Data(contentsOf: url))
    }

    /// Registers the catalog with injected services for both stdio and in-process tests.
    static func makeServer(service: CloudService) async throws -> MCP.Server {
        let server = MCP.Server(name: "Xcode Cloud MCP", version: "0.9.0")
        for tool in try catalog() {
            let schema = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(tool.inputSchema))
            await server.addTool(tool) { arguments, _ in
                do {
                    let raw = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(arguments))
                    let input = try ToolInput(schema: schema).checked(raw)
                    let result = try await service.call(tool.name, input)
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                    let text = String(decoding: try encoder.encode(result), as: UTF8.self)
                    Diagnostics.event("Tool completed")
                    if tool.outputSchema != nil { return try .init(content: [.text(text)], structuredContent: result) }
                    return .text(text)
                } catch is CancellationError {
                    Diagnostics.event("Tool cancelled")
                    throw CancellationError()
                } catch {
                    Diagnostics.event("Tool failed", failed: true)
                    return .error(
                        "Error: " + ((error as? Failure)?.message ?? "Request failed. Check connectivity and access."))
                }
            }
        }
        return server
    }
}
