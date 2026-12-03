import Foundation
import TBCore

/// One tool: what the model is told about it, and the function that carries it out.
struct Tool {
    enum Kind {
        /// Reads only.
        case read
        /// Changes something, without removing or replacing what was there.
        case write
        /// Removes or replaces something (always recoverably: a backup, the Trash, or the change log).
        case destructive
    }

    let name: String
    let title: String
    let description: String
    let kind: Kind
    let parameters: [Param]
    let run: (MCPServer, Args) throws -> String

    init(_ name: String, _ title: String, _ kind: Kind, _ description: String, _ parameters: [Param],
         _ run: @escaping (MCPServer, Args) throws -> String) {
        self.name = name
        self.title = title
        self.kind = kind
        self.description = description
        self.parameters = parameters
        self.run = run
    }

    var inputSchema: [String: Any] { Schema.object(parameters) }

    /// The tool as `tools/list` gives it.
    var json: [String: Any] {
        var annotations: [String: Any] = ["title": title, "readOnlyHint": kind == .read, "openWorldHint": false]
        if kind != .read { annotations["destructiveHint"] = kind == .destructive }
        return ["name": name, "title": title, "description": description, "inputSchema": inputSchema, "annotations": annotations]
    }
}

/// One named argument of a tool, or one field of an object inside it.
struct Param {
    let name: String
    let schema: [String: Any]
    let required: Bool
}

func req(_ name: String, _ schema: [String: Any]) -> Param { Param(name: name, schema: schema, required: true) }
func opt(_ name: String, _ schema: [String: Any]) -> Param { Param(name: name, schema: schema, required: false) }

/// The small part of JSON Schema (2020-12) the tools are described in.
enum Schema {
    static func string(_ description: String, oneOf values: [String]? = nil) -> [String: Any] {
        var s: [String: Any] = ["type": "string", "description": description]
        if let values { s["enum"] = values }
        return s
    }

    static func integer(_ description: String, min: Int? = nil, max: Int? = nil) -> [String: Any] {
        var s: [String: Any] = ["type": "integer", "description": description]
        if let min { s["minimum"] = min }
        if let max { s["maximum"] = max }
        return s
    }

    static func bool(_ description: String) -> [String: Any] {
        ["type": "boolean", "description": description]
    }

    /// Money: a decimal string ("1234.56") or a number.
    static func amount(_ description: String) -> [String: Any] {
        ["type": ["string", "number"], "description": description]
    }

    static func array(_ description: String, of items: [String: Any], min: Int? = nil) -> [String: Any] {
        var s: [String: Any] = ["type": "array", "description": description, "items": items]
        if let min { s["minItems"] = min }
        return s
    }

    static func strings(_ description: String, min: Int? = 1) -> [String: Any] {
        array(description, of: ["type": "string"], min: min)
    }

    static func object(_ description: String, _ fields: [Param]) -> [String: Any] {
        var s = object(fields)
        s["description"] = description
        return s
    }

    static func object(_ fields: [Param]) -> [String: Any] {
        var s: [String: Any] = ["type": "object", "additionalProperties": false]
        s["properties"] = Dictionary(fields.map { ($0.name, $0.schema) }, uniquingKeysWith: { a, _ in a })
        let required = fields.filter(\.required).map(\.name)
        if !required.isEmpty { s["required"] = required }
        return s
    }

    /// The same schema, also accepting null.
    static func nullable(_ schema: [String: Any]) -> [String: Any] {
        var s = schema
        if let one = s["type"] as? String { s["type"] = [one, "null"] } else if let many = s["type"] as? [String] { s["type"] = many + ["null"] }
        return s
    }
}

/// Checks a value against a schema written with `Schema`. The same check tells a model what is
/// wrong with its arguments and lets the tests confirm every tool's schema is one that can be met.
enum SchemaCheck {
    static let keywords: Set<String> = ["type", "description", "enum", "minimum", "maximum", "items", "minItems", "properties", "required", "additionalProperties"]
    static let types: Set<String> = ["string", "integer", "number", "boolean", "array", "object", "null"]

    static func validate(_ value: Any, against schema: [String: Any], at path: String) -> [String] {
        let here = path.isEmpty ? "arguments" : path
        let allowed = (schema["type"] as? [String]) ?? (schema["type"] as? String).map { [$0] } ?? []
        guard allowed.isEmpty || allowed.contains(where: { matches(value, $0) }) else {
            return ["\(here): expected \(allowed.joined(separator: " or ")), got \(describe(value))."]
        }
        var out: [String] = []
        if let values = schema["enum"] as? [String], let s = value as? String, !values.contains(s) {
            out.append("\(here): “\(s)” isn't one of \(values.joined(separator: ", ")).")
        }
        if let n = value as? NSNumber, !isBool(value) {
            if let min = schema["minimum"] as? Int, n.doubleValue < Double(min) { out.append("\(here): must be at least \(min).") }
            if let max = schema["maximum"] as? Int, n.doubleValue > Double(max) { out.append("\(here): must be at most \(max).") }
        }
        if let list = value as? [Any] {
            if let min = schema["minItems"] as? Int, list.count < min { out.append("\(here): needs at least \(min) item\(min == 1 ? "" : "s").") }
            if let items = schema["items"] as? [String: Any] {
                for (i, item) in list.enumerated() { out += validate(item, against: items, at: "\(here)[\(i)]") }
            }
        }
        if let object = value as? [String: Any], let properties = schema["properties"] as? [String: Any] {
            for key in (schema["required"] as? [String]) ?? [] where object[key] == nil {
                out.append("\(here): “\(key)” is required.")
            }
            for key in object.keys.sorted() {
                let inner = path.isEmpty ? key : "\(path).\(key)"
                if let sub = properties[key] as? [String: Any] {
                    out += validate(object[key]!, against: sub, at: inner)
                } else if schema["additionalProperties"] as? Bool == false {
                    out.append("\(inner): not a parameter of this tool. It takes: \(properties.keys.sorted().joined(separator: ", ")).")
                }
            }
        }
        return out
    }

    /// What is wrong with a schema itself: a keyword or type the check above doesn't know, a
    /// required field that isn't declared, a field with no description. Empty for a sound one.
    static func problems(in schema: [String: Any], at path: String, top: Bool = true) -> [String] {
        var out: [String] = []
        for key in schema.keys where !keywords.contains(key) { out.append("\(path): unknown keyword “\(key)”") }
        let declared = (schema["type"] as? [String]) ?? (schema["type"] as? String).map { [$0] } ?? []
        if declared.isEmpty { out.append("\(path): no type") }
        for t in declared where !types.contains(t) { out.append("\(path): unknown type “\(t)”") }
        if !top, (schema["description"] as? String ?? "").isEmpty, path.last != "]" { out.append("\(path): no description") }
        if declared.contains("object") {
            let properties = schema["properties"] as? [String: Any] ?? [:]
            if schema["additionalProperties"] as? Bool != false { out.append("\(path): additionalProperties should be false") }
            for key in (schema["required"] as? [String]) ?? [] where properties[key] == nil { out.append("\(path): required “\(key)” isn't a property") }
            for (key, sub) in properties {
                guard let sub = sub as? [String: Any] else {
                    out.append("\(path).\(key): not a schema")
                    continue
                }
                out += problems(in: sub, at: "\(path).\(key)", top: false)
            }
        }
        if declared.contains("array") {
            if let items = schema["items"] as? [String: Any] { out += problems(in: items, at: "\(path)[]", top: false) } else { out.append("\(path): an array needs items") }
        }
        return out
    }

    static func isBool(_ value: Any) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    private static func matches(_ value: Any, _ type: String) -> Bool {
        switch type {
        case "string": return value is String
        case "boolean": return isBool(value)
        case "number": return value is NSNumber && !isBool(value)
        case "integer":
            guard let n = value as? NSNumber, !isBool(value) else { return false }
            return n.doubleValue == n.doubleValue.rounded() && abs(n.doubleValue) < 9e15
        case "array": return value is [Any]
        case "object": return value is [String: Any]
        case "null": return value is NSNull
        default: return false
        }
    }

    private static func describe(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if value is String { return "a string" }
        if isBool(value) { return "true/false" }
        if value is NSNumber { return "a number" }
        if value is [Any] { return "a list" }
        if value is [String: Any] { return "an object" }
        return "something else"
    }
}

/// A tool's arguments, already checked against its schema.
struct Args {
    let values: [String: Any]

    init(_ values: [String: Any]) {
        self.values = values
    }

    func has(_ key: String) -> Bool { values[key] != nil }
    func isNull(_ key: String) -> Bool { values[key] is NSNull }

    /// A required string, trimmed.
    func string(_ key: String) -> String {
        (values[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An optional string, trimmed. Nil when it is missing, null or empty.
    func text(_ key: String) -> String? {
        guard let s = values[key] as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// An optional string exactly as given (a name may be set to empty).
    func raw(_ key: String) -> String? { values[key] as? String }

    func int(_ key: String) -> Int? {
        guard let n = values[key] as? NSNumber, !SchemaCheck.isBool(n) else { return nil }
        return n.intValue
    }

    func int(_ key: String, default value: Int) -> Int { int(key) ?? value }

    func bool(_ key: String, default value: Bool = false) -> Bool {
        guard let n = values[key] as? NSNumber, SchemaCheck.isBool(n) else { return value }
        return n.boolValue
    }

    func strings(_ key: String) -> [String] {
        (values[key] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func objects(_ key: String) -> [Args] {
        (values[key] as? [Any] ?? []).compactMap { ($0 as? [String: Any]).map(Args.init) }
    }

    /// An amount of money given as a decimal string or a number. Nil when the key is missing.
    /// More than two decimals is refused, not rounded: a figure shouldn't change on its way in.
    func money(_ key: String, _ what: String) throws -> Money? {
        guard let value = values[key], !(value is NSNull) else { return nil }
        let text: String
        if let s = value as? String {
            text = s
        } else if let n = value as? NSNumber, !SchemaCheck.isBool(n) {
            text = n.stringValue
        } else {
            throw TBError("\(what): “\(key)” is not an amount.")
        }
        guard let parsed = Money.parse(text) else {
            // A number too large or too fine for its shortest form ("1e+21"): it isn't money.
            throw TBError("\(what): “\(text)” is not an amount. Write it like 1234.56 (no more than two decimals).")
        }
        if parsed.rounded { throw TBError("\(what): “\(text)” has more than two decimals. Amounts are in dollars and cents.") }
        return parsed.value
    }
}

/// Plain text a model can read: tab-separated tables, cut to a size that fits, saying so when cut.
enum Text {
    /// The most text one tool call returns.
    static let limit = 90_000

    static func bounded(_ text: String, limit: Int = Text.limit) -> String {
        guard text.count > limit else { return text }
        var cut = String(text.prefix(limit))
        if let lastBreak = cut.lastIndex(of: "\n") { cut = String(cut[..<lastBreak]) }
        return cut + "\n\n[Output cut at \(limit) characters of \(text.count). Ask for less at a time: a smaller limit, an offset, a filter, or one sheet or page range.]"
    }

    /// One row of a table. Tabs and line breaks inside a cell become spaces.
    static func row(_ cells: [String]) -> String {
        cells.map { $0.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") }
            .joined(separator: "\t")
    }

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : (many ?? one + "s"))"
    }

    /// A window onto a list of lines, and the sentence that says what was left out.
    static func page<T>(_ items: [T], limit: Int, offset: Int, noun: String) -> (items: [T], note: String) {
        let start = min(max(offset, 0), items.count)
        let end = min(start + max(limit, 1), items.count)
        let shown = Array(items[start..<end])
        if start == 0 && end == items.count { return (shown, "") }
        var note = "[Showing \(noun) \(items.isEmpty ? 0 : start + 1)–\(end) of \(items.count)."
        if end < items.count { note += " Call again with offset \(end) for more." }
        return (shown, note + "]")
    }

    static func cell(_ cell: ReportCell) -> String {
        switch cell {
        case .empty: return ""
        case .text(let s): return s
        case .money(let m): return m.plain
        }
    }

    /// A report as text: its title, the column titles, then the rows, tab-separated, with amounts
    /// as plain signed decimals (debits positive). The rows are windowed; the totals at the foot
    /// of the report are always given.
    static func table(_ t: ReportTable, limit: Int, offset: Int) -> String {
        var lines = [t.title + (t.subtitle.isEmpty ? "" : " — " + t.subtitle)]
        lines.append(row(t.columns.map(\.title)))
        let rows = t.rows.filter { $0.style != .blank }
        // The grand totals close the report.
        var footer: [ReportRow] = []
        var body = rows
        while let last = body.last, last.style == .total || (last.style == .subtotal && ["income", "tax"].contains(last.id)) {
            footer.insert(last, at: 0)
            body.removeLast()
        }
        let window = page(body, limit: limit, offset: offset, noun: "rows")
        lines += window.items.map { row($0.cells.map(cell)) }
        if !window.note.isEmpty { lines.append(window.note) }
        lines += footer.map { row($0.cells.map(cell)) }
        return lines.joined(separator: "\n")
    }
}

extension String {
    /// Without the spaces and line breaks around it.
    var stripped: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
