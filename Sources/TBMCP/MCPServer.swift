import Foundation
import TBCore

// The Model Context Protocol server for TB Tool. One line of JSON-RPC 2.0 comes in, one line
// goes out (or nothing, for a notification). Everything here is transport-free, so the tests
// drive it with strings; `tbmcp` wraps it in stdin and stdout.
//
// Two eras of the protocol are served side by side, as the specification allows:
//
// - Revision 2026-07-28 and later ("modern"): no handshake. Every request carries its protocol
//   version and the client's capabilities in `params._meta`, results carry `resultType`, and
//   `server/discover` says what the server is.
// - Revision 2025-11-25 and earlier ("legacy"): the client opens with `initialize`, then sends
//   `notifications/initialized`, and results have no `resultType`.
//
// Which era a request belongs to is read from the request itself: one that carries the modern
// `_meta` fields is served as modern, any other as legacy.

public final class MCPServer {
    public static let serverName = "tb-tool"
    public static let serverTitle = "TB Tool"
    public static let serverVersion = "2.1.2"

    /// Revisions served without a handshake.
    public static let modernVersions = ["2026-07-28"]
    /// Revisions served after `initialize`, most recent first.
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    public static var supportedVersions: [String] { modernVersions + legacyVersions }

    static let versionKey = "io.modelcontextprotocol/protocolVersion"
    static let capabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
    static let serverInfoKey = "io.modelcontextprotocol/serverInfo"

    /// What the server is given from outside: who it acts for, where it may work, and where the
    /// Mac's own settings are read from. Tests replace every one of these.
    public struct Options {
        /// Goes on every change-log line and sign-off the server makes.
        public var actor: Actor
        /// When not empty, every path a tool is given must be inside one of these folders.
        public var roots: [URL] = []
        /// Where trashed items go in place of the Mac's Trash (test runs, or a volume with no Trash).
        public var trashFolder: URL?
        /// Column layouts remembered from earlier imports in the app.
        public var importProfiles: () -> [ImportProfile] = { ImportProfiles.load() }
        /// The folders a new binder starts with.
        public var binderLayouts: () -> BinderLayouts = { BinderLayouts.load() }
        /// The standard grouping lists kept on this Mac, the built-in one first.
        public var groupingLists: () -> [GroupingList] = { GroupingLibrary.all() }

        public init(actor: Actor = MCPServer.currentActor()) {
            self.actor = actor
        }
    }

    public let options: Options
    /// Trial balance files already copied to TB Backups since the server started.
    var backedUp = Set<String>()
    private(set) lazy var tools: [Tool] = allTools()
    private lazy var toolsByName: [String: Tool] = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

    public init(options: Options = Options()) {
        self.options = options
    }

    /// The person at this Mac, marked as acting through Claude: the same login, Mac and hardware
    /// identifier the app records, under a name that says the change came from the MCP server.
    public static func currentActor() -> Actor {
        var actor = Actor.current()
        actor.name = "Claude (MCP) for \(actor.display)"
        return actor
    }

    public var toolNames: [String] { tools.map(\.name) }

    // MARK: One message

    /// Answers one line. Nil when the line needs no answer: a notification, a blank line, or a
    /// response the client had no business sending.
    public func handle(line: String) -> String? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let data = text.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return render(failure(id: NSNull(), code: -32700, message: "Parse error: the line is not valid JSON."))
        }
        guard let message = any as? [String: Any] else {
            return render(failure(id: NSNull(), code: -32600, message: "Invalid request: send one JSON-RPC object per line. Batches are not supported."))
        }
        return handle(message: message).map(render)
    }

    func handle(message: [String: Any]) -> [String: Any]? {
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // A response has no method. The server never asks the client anything, so there is nothing to match it to.
            if message["result"] != nil || message["error"] != nil { return nil }
            return failure(id: id ?? NSNull(), code: -32600, message: "Invalid request: no method.")
        }
        // No id: a notification, which is never answered.
        guard let id else { return nil }
        guard MCPServer.isRequestID(id), message["jsonrpc"] as? String == "2.0" else {
            return failure(id: NSNull(), code: -32600, message: "Invalid request: it needs \"jsonrpc\": \"2.0\" and an id that is a string or a whole number.")
        }
        if message["params"] != nil, !(message["params"] is [String: Any]) {
            return failure(id: id, code: -32602, message: "Invalid params: params must be an object.")
        }
        let params = message["params"] as? [String: Any] ?? [:]
        let meta = params["_meta"] as? [String: Any] ?? [:]

        // The modern per-request fields decide the era.
        var modern = false
        if let requested = meta[MCPServer.versionKey] {
            guard let version = requested as? String, MCPServer.supportedVersions.contains(version) else {
                return failure(id: id, code: -32022, message: "Unsupported protocol version",
                               data: ["supported": MCPServer.supportedVersions, "requested": (requested as? String) ?? String(describing: requested)])
            }
            if MCPServer.modernVersions.contains(version) {
                guard meta[MCPServer.capabilitiesKey] is [String: Any] else {
                    return failure(id: id, code: -32602, message: "Invalid params: _meta needs \"\(MCPServer.capabilitiesKey)\" (an object) on every request.")
                }
                modern = true
            }
        }

        switch method {
        case "initialize":
            // The legacy handshake. The client's version is used if it is one of ours; if not,
            // the latest handshake revision is offered and the client decides.
            let requested = params["protocolVersion"] as? String ?? ""
            let version = MCPServer.legacyVersions.contains(requested) ? requested : MCPServer.legacyVersions[0]
            return success(id: id, [
                "protocolVersion": version,
                "capabilities": MCPServer.capabilities,
                "serverInfo": MCPServer.serverInfo,
                "instructions": MCPServer.instructions,
            ], modern: false)
        case "server/discover":
            guard modern else {
                return failure(id: id, code: -32602, message: "Invalid params: server/discover needs _meta with \"\(MCPServer.versionKey)\" (one of \(MCPServer.modernVersions.joined(separator: ", "))) and \"\(MCPServer.capabilitiesKey)\".")
            }
            return success(id: id, [
                "supportedVersions": MCPServer.supportedVersions,
                "capabilities": MCPServer.capabilities,
                "instructions": MCPServer.instructions,
                "ttlMs": 3_600_000,
                "cacheScope": "public",
            ], modern: true)
        case "ping":
            return success(id: id, [:], modern: modern)
        case "tools/list":
            var result: [String: Any] = ["tools": tools.map(\.json)]
            if modern {
                result["ttlMs"] = 3_600_000
                result["cacheScope"] = "public"
            }
            return success(id: id, result, modern: modern)
        case "tools/call":
            guard let name = params["name"] as? String else {
                return failure(id: id, code: -32602, message: "Invalid params: tools/call needs the tool's name.")
            }
            guard let tool = toolsByName[name] else {
                return failure(id: id, code: -32602, message: "Unknown tool: \(name)")
            }
            if params["arguments"] != nil, !(params["arguments"] is [String: Any]) {
                return failure(id: id, code: -32602, message: "Invalid params: arguments must be an object.")
            }
            return success(id: id, call(tool, arguments: params["arguments"] as? [String: Any] ?? [:]), modern: modern)
        default:
            return failure(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    /// Runs a tool. Whatever goes wrong inside it comes back as a result the model can read and
    /// act on (`isError`), never as a protocol error.
    func call(_ tool: Tool, arguments: [String: Any]) -> [String: Any] {
        let problems = SchemaCheck.validate(arguments, against: tool.inputSchema, at: "")
        if !problems.isEmpty {
            return MCPServer.toolResult("\(tool.name): the arguments don't fit the tool's input schema.\n" + problems.prefix(12).joined(separator: "\n"), isError: true)
        }
        do {
            return MCPServer.toolResult(Text.bounded(try tool.run(self, Args(arguments))), isError: false)
        } catch {
            return MCPServer.toolResult(error.localizedDescription, isError: true)
        }
    }

    /// Runs a tool by name: what the tests use. Throws for a tool that doesn't exist.
    public func callTool(_ name: String, _ arguments: [String: Any] = [:]) throws -> (text: String, isError: Bool) {
        guard let tool = toolsByName[name] else { throw TBError("Unknown tool: \(name)") }
        let result = call(tool, arguments: arguments)
        let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        return (text, result["isError"] as? Bool ?? false)
    }

    // MARK: Building answers

    static let capabilities: [String: Any] = ["tools": ["listChanged": false]]
    static let serverInfo: [String: Any] = ["name": serverName, "title": serverTitle, "version": serverVersion]

    static func toolResult(_ text: String, isError: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    static func isRequestID(_ id: Any) -> Bool {
        if id is String { return true }
        guard let n = id as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return false }
        return n.doubleValue == n.doubleValue.rounded()
    }

    private func success(id: Any, _ result: [String: Any], modern: Bool) -> [String: Any] {
        var out = result
        if modern {
            out["resultType"] = "complete"
            out["_meta"] = [MCPServer.serverInfoKey: MCPServer.serverInfo]
        }
        return ["jsonrpc": "2.0", "id": id, "result": out]
    }

    private func failure(id: Any, code: Int, message: String, data: [String: Any]? = nil) -> [String: Any] {
        var error: [String: Any] = ["code": code, "message": message]
        if let data { error["data"] = data }
        return ["jsonrpc": "2.0", "id": id, "error": error]
    }

    /// One line of JSON, with no line break inside it: the stdio transport's framing.
    private func render(_ message: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error: the answer could not be written as JSON."}}"#
        }
        return text
    }
}
