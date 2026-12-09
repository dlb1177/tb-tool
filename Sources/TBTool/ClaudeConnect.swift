import AppKit
import SwiftUI
import TBCore
import UniformTypeIdentifiers

/// Where the pieces Claude needs are on this Mac.
enum ClaudeConnect {
    /// The home folder Claude's settings are looked for in. Pictures for the manual and tests
    /// point this somewhere else, so they never read or change the real ones.
    static var home = FileManager.default.homeDirectoryForCurrentUser

    /// A path with the home folder written as "~".
    static func tilde(_ path: String) -> String {
        let home = ClaudeConnect.home.path
        return path == home ? "~" : (path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)
    }

    /// Pictures for the manual show the server where the released app has it.
    static var serverShown: URL?

    /// The MCP server that comes with this copy of the app: in the app's Helpers folder, or
    /// beside the program in a development build. It is kept out of Contents/MacOS because the
    /// Mac takes a program there for the app itself: each time Claude started the server, TB Tool
    /// bounced in the Dock as if it were opening.
    static var server: URL? {
        if let shown = serverShown { return shown }
        guard let folder = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let places = [
            folder.deletingLastPathComponent().appendingPathComponent("Helpers").appendingPathComponent("tbmcp"),
            folder.appendingPathComponent("tbmcp"),
        ]
        return places.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The skill's folder (`tb-tool`, holding SKILL.md): in the app's Resources, or beside a
    /// development build.
    static var skillFolder: URL? {
        var places: [URL] = []
        if let resources = Bundle.main.resourceURL { places.append(resources.appendingPathComponent("claude/tb-tool")) }
        if let program = Bundle.main.executableURL {
            places.append(program.deletingLastPathComponent().appendingPathComponent("../../claude/tb-tool").standardizedFileURL)
        }
        return places.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path) }
    }

    /// The skill as a ZIP with its folder at the top, which is how the Claude app takes one.
    static func zipSkill(to destination: URL) throws {
        guard let folder = skillFolder else { throw TBError("The skill that comes with TB Tool wasn't found in this copy of the app.") }
        try? FileManager.default.removeItem(at: destination)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        task.arguments = ["-c", "-k", "--keepParent", folder.path, destination.path]
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw TBError("The ZIP couldn't be made.") }
    }
}

/// Tools ▸ Claude, working on the whole client: connects the MCP server to Claude Desktop and
/// Claude Code, and installs the skill. Nothing is changed until a button is pressed.
struct ClaudeConnectPanel: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("claude.root") private var root = ""
    @State private var desktop = ClaudeSetup.DesktopState.notInstalled
    @State private var skill = ClaudeSetup.SkillState.notInstalled
    @State private var message = ""
    @State private var problem = ""

    private var server: ClaudeSetup.Server? {
        ClaudeConnect.server.map { ClaudeSetup.Server(command: $0.path, root: root) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let server {
                folderRow
                desktopRow(server)
                codeRow(server)
                skillRow
                if !message.isEmpty {
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !problem.isEmpty {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Claude works through TB Tool's own engine, so the same rules apply: an entry that doesn't balance is refused. Everything it changes is written to the change log under “Claude (MCP) for \(model.actor.display)”, and each file is copied to TB Backups before Claude's first change. TB Tool shows Claude's changes when you come back to it. Claude sees whatever it reads through this connection, under your Claude account's terms.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("This copy of TB Tool doesn't have the connection program (tbmcp) beside it. It comes with the app built by build_app.sh and with the released app.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() {
        guard let server else { return }
        desktop = ClaudeSetup.desktopState(home: ClaudeConnect.home, server: server)
        skill = ClaudeConnect.skillFolder.map {
            ClaudeSetup.skillState(home: ClaudeConnect.home, source: $0.appendingPathComponent("SKILL.md"))
        } ?? .notInstalled
    }

    private func attempt(_ done: String, _ work: () throws -> Void) {
        message = ""
        problem = ""
        do {
            try work()
            message = done
        } catch {
            problem = error.localizedDescription
        }
        look()
    }

    // MARK: Rows

    private var folderRow: some View {
        row(icon: "folder", title: "Where Claude may work",
            text: root.isEmpty ? "Any folder on this Mac that you point it to. Choosing the folder your clients' folders are in keeps it there."
                               : "Only inside \(ClaudeConnect.tilde(root)).",
            status: nil) {
            Button(root.isEmpty ? "Choose Folder…" : "Change…") { chooseRoot() }
            if !root.isEmpty { Button("Any Folder") { root = ""; message = ""; look() } }
        }
    }

    private func desktopRow(_ server: ClaudeSetup.Server) -> some View {
        let status: (String, Bool)
        switch desktop {
        case .notInstalled: status = ("The Claude app hasn't been opened on this Mac yet.", false)
        case .notConnected: status = ("Not connected.", false)
        case .connected: status = ("Connected. New chats in Claude have TB Tool's tools.", true)
        case .different: status = ("Connected to a different copy of TB Tool, or a different folder. Update to use this one.", false)
        case .unreadable: status = ("Claude's settings file can't be read, so it has been left alone.", false)
        }
        return row(icon: "bubble.left.and.text.bubble.right", title: "Claude (the desktop app)",
                   text: "Adds TB Tool to the Claude app's list of local servers. Quit Claude and open it again afterwards.", status: status) {
            switch desktop {
            case .connected:
                Button("Disconnect") { attempt("Taken out of the Claude app's settings. Quit Claude and open it again.") { try ClaudeSetup.disconnectDesktop(home: ClaudeConnect.home) } }
            case .different:
                Button("Update") { attempt("Updated. Quit Claude and open it again.") { try ClaudeSetup.connectDesktop(home: ClaudeConnect.home, server: server) } }
                Button("Disconnect") { attempt("Taken out of the Claude app's settings. Quit Claude and open it again.") { try ClaudeSetup.disconnectDesktop(home: ClaudeConnect.home) } }
            default:
                Button("Connect") {
                    attempt("Connected. Quit Claude and open it again; the tools named tb_… are then in every new chat.") {
                        try ClaudeSetup.connectDesktop(home: ClaudeConnect.home, server: server)
                    }
                }
                .disabled(desktop == .notInstalled || desktop == .unreadable)
            }
        }
    }

    private func codeRow(_ server: ClaudeSetup.Server) -> some View {
        let command = ClaudeSetup.codeCommand(server: server)
        return row(icon: "terminal", title: "Claude Code",
                   text: "Run this once in Terminal. It adds TB Tool to Claude Code for every project.", status: nil, extra: {
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
        }) {
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                problem = ""
                message = "Copied. Paste it into Terminal."
            }
        }
    }

    private var skillRow: some View {
        let status: (String, Bool)?
        switch skill {
        case .notInstalled: status = ("Not installed for Claude Code.", false)
        case .installed: status = ("Installed for Claude Code.", true)
        case .outOfDate: status = ("Installed for Claude Code, but not this version's. Update it.", false)
        }
        return row(icon: "book.closed", title: "The TB Tool skill",
                   text: "Teaches Claude how the files are laid out, the order of work, and the house rules. Claude Code reads it from your skills folder; the Claude app takes it as a ZIP (Customize ▸ Skills ▸ upload).",
                   status: ClaudeConnect.skillFolder == nil ? ("The skill wasn't found in this copy of TB Tool.", false) : status) {
            Button(skill == .notInstalled ? "Install for Claude Code" : (skill == .outOfDate ? "Update" : "Install Again")) {
                attempt("The skill is in \(ClaudeConnect.tilde(ClaudeSetup.skillFile(home: ClaudeConnect.home).deletingLastPathComponent().path)).") {
                    guard let folder = ClaudeConnect.skillFolder else { throw TBError("The skill wasn't found in this copy of TB Tool.") }
                    try ClaudeSetup.installSkill(home: ClaudeConnect.home, source: folder.appendingPathComponent("SKILL.md"))
                }
            }
            .disabled(ClaudeConnect.skillFolder == nil)
            Button("Save as ZIP…") { saveZip() }
                .disabled(ClaudeConnect.skillFolder == nil)
        }
    }

    private func row<Buttons: View>(icon: String, title: String, text: String, status: (String, Bool)?,
                                    @ViewBuilder buttons: () -> Buttons) -> some View {
        row(icon: icon, title: title, text: text, status: status, extra: { EmptyView() }, buttons: buttons)
    }

    private func row<Extra: View, Buttons: View>(icon: String, title: String, text: String, status: (String, Bool)?,
                                                 @ViewBuilder extra: () -> Extra, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Color.accentColor).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).fixedSize(horizontal: false, vertical: true)
                extra()
                if let status {
                    Label(status.0, systemImage: status.1 ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.callout)
                        .foregroundStyle(status.1 ? Color.green : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) { buttons() }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.08)))
    }

    // MARK: Panels

    private func chooseRoot() {
        guard !model.quiet else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder your clients' folders are in. Claude will only work inside it."
        if panel.runModal() == .OK, let url = panel.url {
            root = url.path
            message = ""
            problem = ""
            look()
        }
    }

    private func saveZip() {
        guard !model.quiet else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tb-tool.zip"
        panel.allowedContentTypes = [.zip]
        panel.message = "Upload this in the Claude app: Customize ▸ Skills."
        if panel.runModal() == .OK, let url = panel.url {
            attempt("Saved. In the Claude app choose Customize ▸ Skills, upload \(url.lastPathComponent) and turn the skill on.") { try ClaudeConnect.zipSkill(to: url) }
        }
    }
}
