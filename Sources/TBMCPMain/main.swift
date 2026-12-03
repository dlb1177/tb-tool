import Foundation
import TBMCP

// The TB Tool MCP server over stdio: one JSON-RPC message per line on stdin, one per line on
// stdout. Nothing but protocol messages is ever written to stdout; anything said to a person
// goes to stderr, where an MCP client collects it as the server's log.

let usage = """
tbmcp — the TB Tool MCP server (Model Context Protocol, stdio transport)

  tbmcp [--root <folder>]... [--trash-folder <folder>]

  --root <folder>          Only work inside this folder (may be given more than once). Without it
                           the server works on whatever paths it is given.
  --trash-folder <folder>  Put removed binder items in this folder in place of the Mac's Trash.
  --version                Print the server's version and the protocol revisions it speaks.
  --help                   Print this.

An MCP client (Claude Desktop, Claude Code) starts this program itself and talks to it over
stdin and stdout. See claude/README.md in the TB Tool repository for how to connect it.

"""

func say(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func folder(_ raw: String, for flag: String) -> URL {
    let path = (raw as NSString).expandingTildeInPath
    guard path.hasPrefix("/") else {
        say("tbmcp: \(flag) needs an absolute path, not “\(raw)”.")
        exit(2)
    }
    return URL(fileURLWithPath: path).standardizedFileURL
}

var options = MCPServer.Options()
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    switch flag {
    case "--help", "-h":
        say(usage)
        exit(0)
    case "--version":
        say("tbmcp \(MCPServer.serverVersion) — MCP revisions \(MCPServer.supportedVersions.joined(separator: ", "))")
        exit(0)
    case "--root", "--trash-folder":
        guard !arguments.isEmpty else {
            say("tbmcp: \(flag) needs a folder.")
            exit(2)
        }
        let url = folder(arguments.removeFirst(), for: flag)
        if flag == "--root" { options.roots.append(url) } else { options.trashFolder = url }
    default:
        say("tbmcp: unknown option “\(flag)”.\n\n" + usage)
        exit(2)
    }
}

// A client that goes away mid-answer must not kill the server with SIGPIPE; the write fails
// instead, and the loop ends.
signal(SIGPIPE, SIG_IGN)

let server = MCPServer(options: options)
say("tbmcp \(MCPServer.serverVersion) ready: \(server.toolNames.count) tools" + (options.roots.isEmpty ? "" : ", working inside \(options.roots.map(\.path).joined(separator: ", "))"))

let output = FileHandle.standardOutput
while let line = readLine(strippingNewline: true) {
    guard let answer = server.handle(line: line) else { continue }
    do {
        try output.write(contentsOf: Data((answer + "\n").utf8))
    } catch {
        say("tbmcp: the client stopped listening (\(error.localizedDescription)).")
        break
    }
}
// stdin closed: the client is done.
exit(0)
