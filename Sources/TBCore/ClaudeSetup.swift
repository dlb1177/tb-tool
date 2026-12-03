import Foundation

/// Connecting TB Tool's MCP server (`tbmcp`) and its skill to Claude on this Mac: reading and
/// changing Claude Desktop's list of servers, the command that adds it to Claude Code, and
/// installing the skill. Every function takes the home folder, so tests never touch the real one.
public enum ClaudeSetup {
    public static let serverName = "tb-tool"
    public static let skillName = "tb-tool"

    /// How the server is started: the program, and the folder it is confined to (if any).
    public struct Server: Equatable, Sendable {
        public var command: String
        public var root: String?

        public init(command: String, root: String? = nil) {
            self.command = command
            self.root = root?.isEmpty == true ? nil : root
        }

        public var arguments: [String] { root.map { ["--root", $0] } ?? [] }
    }

    // MARK: Claude Desktop

    public static func desktopFolder(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    }

    public static func desktopConfig(home: URL) -> URL {
        desktopFolder(home: home).appendingPathComponent("claude_desktop_config.json")
    }

    public enum DesktopState: Equatable, Sendable {
        /// Claude Desktop has never been opened on this Mac (it has no settings folder).
        case notInstalled
        case notConnected
        /// Connected, starting the server the same way.
        case connected
        /// Connected, but to a different copy of the server or a different folder.
        case different(command: String, arguments: [String])
        /// The settings file is there but can't be read as JSON; it is left alone.
        case unreadable
    }

    private static func readConfig(_ url: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data), let config = object as? [String: Any] else {
            throw TBError("Claude's settings file (\(url.lastPathComponent)) isn't valid JSON, so it was left as it is. Fix it in Claude ▸ Settings ▸ Developer ▸ Edit Config, then try again.")
        }
        return config
    }

    public static func desktopState(home: URL, server: Server) -> DesktopState {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: desktopFolder(home: home).path, isDirectory: &isFolder), isFolder.boolValue else { return .notInstalled }
        guard let config = try? readConfig(desktopConfig(home: home)) else { return .unreadable }
        guard let entry = (config["mcpServers"] as? [String: Any])?[serverName] as? [String: Any] else { return .notConnected }
        let command = entry["command"] as? String ?? ""
        let arguments = entry["args"] as? [String] ?? []
        return command == server.command && arguments == server.arguments ? .connected : .different(command: command, arguments: arguments)
    }

    /// Adds (or updates) the server in Claude Desktop's settings, keeping everything else in the
    /// file. The file as it was is copied beside it first. Returns the backup, if one was made.
    @discardableResult
    public static func connectDesktop(home: URL, server: Server) throws -> URL? {
        let fm = FileManager.default
        let url = desktopConfig(home: home)
        guard fm.fileExists(atPath: desktopFolder(home: home).path) else {
            throw TBError("Claude's settings folder wasn't found. Open the Claude app once, then try again.")
        }
        var config = try readConfig(url)
        var servers = config["mcpServers"] as? [String: Any] ?? [:]
        var entry: [String: Any] = ["command": server.command]
        if !server.arguments.isEmpty { entry["args"] = server.arguments }
        servers[serverName] = entry
        config["mcpServers"] = servers
        let backup = try backUp(url)
        try write(config, to: url)
        return backup
    }

    /// Takes the server out of Claude Desktop's settings. Returns false if it wasn't there.
    @discardableResult
    public static func disconnectDesktop(home: URL) throws -> Bool {
        let url = desktopConfig(home: home)
        var config = try readConfig(url)
        guard var servers = config["mcpServers"] as? [String: Any], servers[serverName] != nil else { return false }
        servers[serverName] = nil
        config["mcpServers"] = servers
        try backUp(url)
        try write(config, to: url)
        return true
    }

    @discardableResult
    private static func backUp(_ url: URL) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let backup = url.deletingLastPathComponent().appendingPathComponent("claude_desktop_config before TB Tool.json")
        try? fm.removeItem(at: backup)
        try fm.copyItem(at: url, to: backup)
        return backup
    }

    private static func write(_ config: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: url, options: .atomic)
    }

    // MARK: Claude Code

    /// The Terminal command that adds the server to Claude Code, for every project.
    public static func codeCommand(server: Server) -> String {
        (["claude", "mcp", "add", "--transport", "stdio", "--scope", "user", serverName, "--", quoted(server.command)] + server.arguments.enumerated().map { $0.offset % 2 == 0 ? $0.element : quoted($0.element) })
            .joined(separator: " ")
    }

    /// The same server as a `.mcp.json`, for a project folder.
    public static func projectJSON(server: Server) -> String {
        var entry: [String: Any] = ["command": server.command]
        if !server.arguments.isEmpty { entry["args"] = server.arguments }
        let data = (try? JSONSerialization.data(withJSONObject: ["mcpServers": [serverName: entry]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$").replacingOccurrences(of: "`", with: "\\`") + "\""
    }

    // MARK: The skill

    public static func skillFile(home: URL) -> URL {
        home.appendingPathComponent(".claude/skills/\(skillName)/SKILL.md")
    }

    public enum SkillState: Equatable, Sendable {
        case notInstalled
        case installed
        /// Installed, but not the version that comes with this copy of the app.
        case outOfDate
    }

    public static func skillState(home: URL, source: URL) -> SkillState {
        guard let installed = try? Data(contentsOf: skillFile(home: home)) else { return .notInstalled }
        guard let ours = try? Data(contentsOf: source) else { return .installed }
        return installed == ours ? .installed : .outOfDate
    }

    /// Copies the skill to where Claude Code looks for it (`~/.claude/skills/tb-tool/SKILL.md`).
    public static func installSkill(home: URL, source: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw TBError("The skill that comes with TB Tool wasn't found in this copy of the app.") }
        let destination = skillFile(home: home)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Data(contentsOf: source)
        try data.write(to: destination, options: .atomic)
    }
}
