import XCTest
import TBCore
@testable import TBMCP

/// The protocol itself: JSON-RPC framing, the handshake of the 2025 revisions, the stateless
/// requests of 2026-07-28, and what `tools/list` says about every tool.
final class ProtocolTests: ServerTestCase {

    static let modernMeta: [String: Any] = [
        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientCapabilities": [String: Any](),
        "io.modelcontextprotocol/clientInfo": ["name": "test-client", "version": "1.0"],
    ]

    func error(_ answer: [String: Any]) -> (code: Int, message: String) {
        let e = answer["error"] as? [String: Any] ?? [:]
        return (e["code"] as? Int ?? 0, e["message"] as? String ?? "")
    }

    // MARK: The handshake (2025-11-25 and earlier)

    func testInitializeAnswersWithTheClientsVersionWhenSupported() throws {
        for version in MCPServer.legacyVersions {
            let answer = try request("initialize", ["protocolVersion": version, "capabilities": [String: Any](), "clientInfo": ["name": "test", "version": "1"]])
            let result = try XCTUnwrap(answer["result"] as? [String: Any])
            XCTAssertEqual(result["protocolVersion"] as? String, version)
            XCTAssertNil(result["resultType"], "the handshake revisions have no resultType")
        }
    }

    func testInitializeOffersTheLatestHandshakeVersionOtherwise() throws {
        for unknown in ["1999-01-01", "2026-07-28", ""] {
            let answer = try request("initialize", ["protocolVersion": unknown, "capabilities": [String: Any]()])
            let result = try XCTUnwrap(answer["result"] as? [String: Any])
            XCTAssertEqual(result["protocolVersion"] as? String, "2025-11-25")
        }
    }

    func testInitializeDeclaresOnlyToolsAndCarriesInstructions() throws {
        let answer = try request("initialize", ["protocolVersion": "2025-11-25", "capabilities": [String: Any]()], id: "init-1")
        XCTAssertEqual(answer["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(answer["id"] as? String, "init-1")
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        let capabilities = try XCTUnwrap(result["capabilities"] as? [String: Any])
        XCTAssertEqual(Array(capabilities.keys), ["tools"])
        let info = try XCTUnwrap(result["serverInfo"] as? [String: Any])
        XCTAssertEqual(info["name"] as? String, "tb-tool")
        XCTAssertEqual(info["version"] as? String, MCPServer.serverVersion)
        let instructions = try XCTUnwrap(result["instructions"] as? String)
        XCTAssertGreaterThan(instructions.components(separatedBy: "\n\n").count, 2, "a few paragraphs")
        for word in ["tb_find_files", "tb_check", "memo grouping (MEM)", "M-1.01", "Claude (MCP)", "TB Backups", "Trash"] { XCTAssertTrue(instructions.contains(word), word) }
    }

    func testNotificationsAreNeverAnswered() throws {
        XCTAssertNil(try send(["jsonrpc": "2.0", "method": "notifications/initialized"]))
        XCTAssertNil(try send(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 3]]))
        XCTAssertNil(try send(["jsonrpc": "2.0", "method": "no/such/notification"]))
        XCTAssertNil(server.handle(line: ""))
        XCTAssertNil(server.handle(line: "   "))
        // A response to something the server never asked.
        XCTAssertNil(try send(["jsonrpc": "2.0", "id": 9, "result": [String: Any]()]))
    }

    func testPing() throws {
        let answer = try request("ping", id: 42)
        XCTAssertEqual(answer["id"] as? Int, 42)
        XCTAssertEqual((answer["result"] as? [String: Any])?.count, 0)
    }

    // MARK: Errors

    func testUnknownMethodIsMethodNotFound() throws {
        for method in ["resources/list", "prompts/list", "tools/run", "completion/complete"] {
            let answer = try request(method)
            XCTAssertEqual(error(answer).code, -32601, method)
            XCTAssertTrue(error(answer).message.contains(method))
        }
    }

    func testMalformedMessages() throws {
        let parse = try XCTUnwrap(server.handle(line: "{not json"))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(parse.utf8)) as? [String: Any])
        XCTAssertEqual(error(parsed).code, -32700)
        XCTAssertTrue(parsed["id"] is NSNull)

        let batch = try XCTUnwrap(server.handle(line: "[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}]"))
        XCTAssertTrue(batch.contains("-32600"))

        XCTAssertEqual(error(try XCTUnwrap(try send(["id": 1, "method": "ping"]))).code, -32600, "no jsonrpc member")
        XCTAssertEqual(error(try XCTUnwrap(try send(["jsonrpc": "2.0", "id": 1]))).code, -32600, "no method")
        XCTAssertEqual(error(try XCTUnwrap(try send(["jsonrpc": "2.0", "id": true, "method": "ping"]))).code, -32600, "an id is a string or a number")
        XCTAssertEqual(error(try XCTUnwrap(try send(["jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": [1, 2]]))).code, -32602)
    }

    func testToolCallProtocolErrors() throws {
        XCTAssertEqual(error(try request("tools/call", ["arguments": [String: Any]()])).code, -32602)
        let unknown = try request("tools/call", ["name": "tb_no_such_tool", "arguments": [String: Any]()])
        XCTAssertEqual(error(unknown).code, -32602)
        XCTAssertEqual(error(unknown).message, "Unknown tool: tb_no_such_tool")
        XCTAssertEqual(error(try request("tools/call", ["name": "tb_summary", "arguments": "a string"])).code, -32602)
    }

    func testAToolFailureIsAResultNotAProtocolError() throws {
        let answer = try request("tools/call", ["name": "tb_summary", "arguments": ["file": root.appendingPathComponent("nothing.json").path]])
        XCTAssertNil(answer["error"])
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        XCTAssertEqual(result["isError"] as? Bool, true)
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["type"] as? String, "text")
        let text = try XCTUnwrap(content.first?["text"] as? String)
        XCTAssertTrue(text.contains("There is no file at"), text)
        XCTAssertTrue(text.contains("tb_find_files"), "the message says what to do next")
    }

    func testArgumentsAreCheckedAgainstTheSchema() throws {
        var text = try refused("tb_summary", [:])
        XCTAssertTrue(text.contains("“file” is required"), text)
        text = try refused("tb_summary", ["file": 12])
        XCTAssertTrue(text.contains("file: expected string"), text)
        text = try refused("tb_summary", ["file": "/x.json", "verbose": true])
        XCTAssertTrue(text.contains("verbose: not a parameter of this tool"), text)
        text = try refused("tb_trial_balance", ["file": "/x.json", "basis": "cash"])
        XCTAssertTrue(text.contains("“cash” isn't one of unadjusted, adjusted, book, tax"), text)
        text = try refused("tb_accounts", ["file": "/x.json", "limit": 0])
        XCTAssertTrue(text.contains("limit: must be at least 1"), text)
        text = try refused("tb_post_entry", ["file": "/x.json", "type": "adjusting", "lines": [["account": "51000", "debit": "1", "side": "left"]]])
        XCTAssertTrue(text.contains("lines[0].side: not a parameter"), text)
        text = try refused("tb_set_groupings", ["file": "/x.json", "assignments": [["grouping": 5, "accounts": ["1"]]]])
        XCTAssertTrue(text.contains("expected string or null"), text)
    }

    // MARK: Stateless requests (2026-07-28)

    func testModernRequestsCarryResultTypeAndServerInfo() throws {
        let answer = try request("tools/list", ["_meta": ProtocolTests.modernMeta])
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertNotNil(result["ttlMs"] as? Int)
        XCTAssertEqual(result["cacheScope"] as? String, "public")
        let meta = try XCTUnwrap(result["_meta"] as? [String: Any])
        XCTAssertEqual((meta["io.modelcontextprotocol/serverInfo"] as? [String: Any])?["name"] as? String, "tb-tool")
        XCTAssertEqual((result["tools"] as? [Any])?.count, server.toolNames.count)

        let called = try request("tools/call", ["name": "tb_find_files", "arguments": ["folder": client.path], "_meta": ProtocolTests.modernMeta])
        let callResult = try XCTUnwrap(called["result"] as? [String: Any])
        XCTAssertEqual(callResult["resultType"] as? String, "complete")
        XCTAssertEqual(callResult["isError"] as? Bool, false)
    }

    func testServerDiscover() throws {
        let answer = try request("server/discover", ["_meta": ProtocolTests.modernMeta])
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertEqual(result["supportedVersions"] as? [String], ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"])
        XCTAssertEqual(Array((result["capabilities"] as? [String: Any] ?? [:]).keys), ["tools"])
        XCTAssertFalse((result["instructions"] as? String ?? "").isEmpty)
        XCTAssertNotNil(result["ttlMs"] as? Int)
        XCTAssertEqual(result["cacheScope"] as? String, "public")
        // Without the per-request fields there is nothing to discover against.
        XCTAssertEqual(error(try request("server/discover")).code, -32602)
    }

    func testModernRequestsAreRefusedWithoutWhatTheyMustCarry() throws {
        var meta = ProtocolTests.modernMeta
        meta["io.modelcontextprotocol/clientCapabilities"] = nil
        XCTAssertEqual(error(try request("tools/list", ["_meta": meta])).code, -32602)

        let wrong = try request("tools/list", ["_meta": ["io.modelcontextprotocol/protocolVersion": "2030-01-01", "io.modelcontextprotocol/clientCapabilities": [String: Any]()]])
        XCTAssertEqual(error(wrong).code, -32022)
        XCTAssertEqual(error(wrong).message, "Unsupported protocol version")
        let data = try XCTUnwrap((wrong["error"] as? [String: Any])?["data"] as? [String: Any])
        XCTAssertEqual(data["requested"] as? String, "2030-01-01")
        XCTAssertEqual(data["supported"] as? [String], MCPServer.supportedVersions)
    }

    // MARK: tools/list

    func testEveryToolIsNamedDescribedAndHasASoundSchema() throws {
        let answer = try request("tools/list")
        let result = try XCTUnwrap(answer["result"] as? [String: Any])
        XCTAssertNil(result["resultType"])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 60)
        var names = Set<String>()
        for tool in tools {
            let name = try XCTUnwrap(tool["name"] as? String)
            XCTAssertTrue(names.insert(name).inserted, "\(name) is listed twice")
            XCTAssertNotNil(name.range(of: #"^tb_[a-z]+(_[a-z]+)*$"#, options: .regularExpression), "\(name) isn't tb_snake_case")
            XCTAssertFalse((tool["title"] as? String ?? "").isEmpty, name)
            XCTAssertGreaterThan((tool["description"] as? String ?? "").count, 60, "\(name) needs a real description")

            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any], name)
            XCTAssertEqual(schema["type"] as? String, "object", name)
            XCTAssertEqual(schema["additionalProperties"] as? Bool, false, name)
            XCTAssertEqual(SchemaCheck.problems(in: schema, at: name), [], name)

            let annotations = try XCTUnwrap(tool["annotations"] as? [String: Any], name)
            let readOnly = try XCTUnwrap(annotations["readOnlyHint"] as? Bool, name)
            XCTAssertEqual(annotations["openWorldHint"] as? Bool, false, name)
            if readOnly {
                XCTAssertNil(annotations["destructiveHint"], name)
            } else {
                XCTAssertNotNil(annotations["destructiveHint"] as? Bool, name)
            }
        }
        // The whole answer is JSON a client can read back.
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: answer))
    }

    func testWhichToolsReadAndWhichDestroy() throws {
        let tools = try XCTUnwrap((try request("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        func names(_ test: ([String: Any]) -> Bool) -> Set<String> {
            Set(tools.filter { test($0["annotations"] as? [String: Any] ?? [:]) }.compactMap { $0["name"] as? String })
        }
        XCTAssertEqual(names { $0["readOnlyHint"] as? Bool == true }, [
            "tb_find_files", "tb_summary", "tb_check", "tb_accounts", "tb_groupings", "tb_trial_balance", "tb_grouping_report",
            "tb_journal_entries", "tb_account_activity", "tb_change_log", "tb_sign_offs", "tb_binder_tree", "tb_read_spreadsheet",
            "tb_read_pdf", "tb_import_preview", "tb_notes",
        ])
        XCTAssertEqual(names { $0["destructiveHint"] as? Bool == true }, [
            "tb_import_trial_balance", "tb_delete_trial_balance", "tb_set_balances", "tb_remove_prior_year", "tb_delete_accounts",
            "tb_delete_grouping", "tb_import_grouping_list", "tb_delete_entries", "tb_binder_replace_file", "tb_binder_to_placeholder",
            "tb_delete_notes",
            "tb_binder_trash",
        ])
    }

    func testEveryRequiredParameterIsDeclaredAndPDFIsSaidToBeLeftOut() throws {
        let tools = try XCTUnwrap((try request("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        for tool in tools {
            let schema = tool["inputSchema"] as? [String: Any] ?? [:]
            let properties = schema["properties"] as? [String: Any] ?? [:]
            for key in schema["required"] as? [String] ?? [] { XCTAssertNotNil(properties[key], "\(tool["name"] ?? ""): \(key)") }
        }
        let export = try XCTUnwrap(tools.first { $0["name"] as? String == "tb_export" })
        XCTAssertTrue((export["description"] as? String ?? "").contains("PDF export is not available here"))
    }

    // MARK: The checks themselves

    func testSchemaCheckFindsABadSchema() {
        XCTAssertFalse(SchemaCheck.problems(in: ["type": "object", "properties": ["a": ["type": "strng", "description": "x"]], "required": ["b"]], at: "t").isEmpty)
        XCTAssertFalse(SchemaCheck.problems(in: ["type": "object", "additionalProperties": false, "properties": ["a": ["type": "string"]]], at: "t").isEmpty, "no description")
        XCTAssertFalse(SchemaCheck.problems(in: ["type": "object", "additionalProperties": false, "properties": ["a": ["type": "array", "description": "x"]]], at: "t").isEmpty, "no items")
        XCTAssertEqual(SchemaCheck.problems(in: Schema.object([req("a", Schema.amount("An amount.")), opt("b", Schema.strings("Names."))]), at: "t"), [])
    }

    func testLongOutputIsCutAndSaysSo() {
        let long = (0..<5000).map { "row \($0) of a long table" }.joined(separator: "\n")
        let cut = Text.bounded(long, limit: 2000)
        XCTAssertLessThan(cut.count, 2400)
        XCTAssertTrue(cut.contains("[Output cut at 2000 characters"))
        XCTAssertEqual(Text.bounded("short"), "short")
        let window = Text.page(Array(0..<10), limit: 3, offset: 3, noun: "rows")
        XCTAssertEqual(window.items, [3, 4, 5])
        XCTAssertEqual(window.note, "[Showing rows 4–6 of 10. Call again with offset 6 for more.]")
    }

    func testTheActorSaysItIsClaudeActingThroughMCP() {
        // Built from whoever is logged in; only its shape is looked at, never who that is.
        let actor = MCPServer.currentActor()
        XCTAssertTrue(actor.name.hasPrefix("Claude (MCP) for "))
        XCTAssertGreaterThan(actor.name.count, "Claude (MCP) for ".count)
    }
}
