// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TBTool",
    platforms: [.macOS(.v14)],
    products: [
        // The MCP server's program is `tbmcp`. Its target can't have that name: on the Mac's
        // file system, which ignores capitals, `tbmcp` and the `TBMCP` library would be one folder.
        .executable(name: "tbmcp", targets: ["TBMCPMain"]),
    ],
    targets: [
        // Pure-Foundation engine: model, JSON store, import, posting rules, consolidation, exports.
        .target(name: "TBCore", path: "Sources/TBCore"),
        // The Mac app.
        .executableTarget(name: "TBTool", dependencies: ["TBCore"], path: "Sources/TBTool"),
        // Command-line access to the same engine (scripting / automation).
        .executableTarget(name: "tbcli", dependencies: ["TBCore"], path: "Sources/tbcli"),
        // The MCP (Model Context Protocol) server: the protocol and every tool, so an AI assistant
        // can do what the app does. A library, so it is tested without stdio.
        .target(name: "TBMCP", dependencies: ["TBCore"], path: "Sources/TBMCP"),
        // The server itself (`tbmcp`): newline-delimited JSON-RPC on stdin and stdout.
        .executableTarget(name: "TBMCPMain", dependencies: ["TBMCP"], path: "Sources/TBMCPMain"),
        // The fixtures are made-up trial balances the tests read straight from disk.
        .testTarget(name: "TBCoreTests", dependencies: ["TBCore"], path: "Tests/TBCoreTests", exclude: ["Fixtures"]),
        .testTarget(name: "TBMCPTests", dependencies: ["TBMCP", "TBCore"], path: "Tests/TBMCPTests"),
    ],
    swiftLanguageVersions: [.v5]
)
