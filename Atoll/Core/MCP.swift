import Foundation

// The Model Context Protocol over JSON-RPC 2.0, for agents that change
// settings and write scenes. The app answers on 127.0.0.1 (Streamable HTTP,
// JSON responses only); `Atoll --mcp` bridges stdio clients to it.

// MARK: - JSON

public enum JSONValue: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(b): try c.encode(b)
        case let .number(n):
            // Whole numbers go out without a fraction, so ids echo back as sent.
            if n.rounded() == n, abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case let .string(s): try c.encode(s)
        case let .array(a): try c.encode(a)
        case let .object(o): try c.encode(o)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case let .object(o) = self { return o[key] }
        return nil
    }

    public var string: String? { if case let .string(s) = self { return s } else { return nil } }
    public var number: Double? { if case let .number(n) = self { return n } else { return nil } }
    public var bool: Bool? { if case let .bool(b) = self { return b } else { return nil } }
    public var object: [String: JSONValue]? { if case let .object(o) = self { return o } else { return nil } }
    public var array: [JSONValue]? { if case let .array(a) = self { return a } else { return nil } }

    /// Converts any Encodable value (a theme, its settings) into JSON.
    public init<T: Encodable>(encoding value: T) throws {
        self = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    /// Decodes a Decodable value from this JSON.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }

    /// Compact text, keys sorted.
    public var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, b in b }))
    }
}

// MARK: - Tools

public struct MCPTool: Sendable {
    public var name: String
    public var title: String
    public var description: String
    public var inputSchema: JSONValue
    /// Reads only: changes nothing on the desktop or on disk.
    public var readOnly: Bool

    public init(name: String, title: String, description: String, inputSchema: JSONValue, readOnly: Bool) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
    }

    var json: JSONValue {
        [
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": ["title": .string(title), "readOnlyHint": .bool(readOnly), "openWorldHint": false],
        ]
    }
}

public enum MCPContent: Hashable, Sendable {
    case text(String)
    case image(Data, mimeType: String)

    var json: JSONValue {
        switch self {
        case let .text(t): return ["type": "text", "text": .string(t)]
        case let .image(data, mime): return ["type": "image", "data": .string(data.base64EncodedString()), "mimeType": .string(mime)]
        }
    }
}

public struct MCPToolResult: Hashable, Sendable {
    public var content: [MCPContent]
    public var isError: Bool

    public init(_ content: [MCPContent], isError: Bool = false) {
        self.content = content
        self.isError = isError
    }

    public static func text(_ s: String) -> MCPToolResult { MCPToolResult([.text(s)]) }
    public static func json(_ v: JSONValue) -> MCPToolResult { MCPToolResult([.text(v.text)]) }
    public static func error(_ s: String) -> MCPToolResult { MCPToolResult([.text(s)], isError: true) }
}

// MARK: - JSON-RPC

public enum MCPProtocol {
    /// Newest first. A client asking for one of these gets it back.
    public static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    public static func negotiate(_ requested: String?) -> String {
        guard let requested, supportedVersions.contains(requested) else { return supportedVersions[0] }
        return requested
    }
}

public struct MCPServerInfo: Sendable {
    public var name: String
    public var title: String
    public var version: String
    public var instructions: String

    public init(name: String, title: String, version: String, instructions: String) {
        self.name = name
        self.title = title
        self.version = version
        self.instructions = instructions
    }
}

/// Answers JSON-RPC messages. Transport-free: the HTTP server and tests feed it bodies.
public struct MCPDispatcher: Sendable {
    public typealias Call = @MainActor @Sendable (_ name: String, _ arguments: [String: JSONValue]) async -> MCPToolResult

    public var info: MCPServerInfo
    public var tools: [MCPTool]
    public var skills: [MCPSkill]
    public var call: Call

    public init(info: MCPServerInfo, tools: [MCPTool], skills: [MCPSkill] = [], call: @escaping Call) {
        self.info = info
        self.tools = tools
        self.skills = skills
        self.call = call
    }

    /// One HTTP body in, one out. Nil means notifications only: answer 202 with no body.
    @MainActor
    public func handle(body: Data) async -> Data? {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: body) else {
            return encode(Self.failure(id: .null, code: -32700, message: "Parse error"))
        }
        if case let .array(batch) = message {
            guard !batch.isEmpty else { return encode(Self.failure(id: .null, code: -32600, message: "Empty batch")) }
            var replies: [JSONValue] = []
            for m in batch { if let r = await respond(to: m) { replies.append(r) } }
            return replies.isEmpty ? nil : encode(.array(replies))
        }
        return await respond(to: message).map(encode)
    }

    @MainActor
    public func respond(to message: JSONValue) async -> JSONValue? {
        guard case let .object(m) = message, let method = m["method"]?.string else {
            // A response from the client, or junk. Neither needs an answer.
            if message["id"] != nil, message["result"] == nil, message["error"] == nil {
                return Self.failure(id: message["id"] ?? .null, code: -32600, message: "Invalid request")
            }
            return nil
        }
        let params = m["params"]?.object ?? [:]
        // A notification (no id) never gets an answer.
        guard let id = m["id"] else { return nil }
        switch method {
        case "initialize":
            return Self.success(id: id, [
                "protocolVersion": .string(MCPProtocol.negotiate(params["protocolVersion"]?.string)),
                "capabilities": .object(capabilities),
                "serverInfo": ["name": .string(info.name), "title": .string(info.title), "version": .string(info.version)],
                "instructions": .string(info.instructions),
            ])
        case "ping":
            return Self.success(id: id, [:])
        case "tools/list":
            return Self.success(id: id, ["tools": .array(tools.map(\.json))])
        case "tools/call":
            guard let name = params["name"]?.string, tools.contains(where: { $0.name == name }) else {
                return Self.failure(id: id, code: -32602, message: "Unknown tool: \(params["name"]?.string ?? "(none)")")
            }
            let result = await call(name, params["arguments"]?.object ?? [:])
            var body: [String: JSONValue] = ["content": .array(result.content.map(\.json))]
            if result.isError { body["isError"] = true }
            return Self.success(id: id, .object(body))
        case "resources/list":
            return Self.success(id: id, ["resources": .array(skills.map(\.resourceJSON))])
        case "resources/templates/list":
            return Self.success(id: id, ["resourceTemplates": []])
        case "resources/read":
            guard let skill = skills.first(where: { $0.uri == params["uri"]?.string }) else {
                return Self.failure(id: id, code: -32602, message: "Unknown resource: \(params["uri"]?.string ?? "(none)")")
            }
            return Self.success(id: id, Self.cacheable([
                "contents": [["uri": .string(skill.uri), "mimeType": "text/markdown", "text": .string(skill.markdown)]],
            ]))
        case "skills/list":
            return Self.success(id: id, Self.cacheable(["skills": .array(skills.map(\.json))]))
        case "skills/get":
            guard let skill = skills.first(where: { $0.uri == params["uri"]?.string }) else {
                return Self.failure(id: id, code: -32602, message: "Unknown skill: \(params["uri"]?.string ?? "(none)")")
            }
            return Self.success(id: id, Self.cacheable(["skill": skill.json]))
        case "prompts/list":
            return Self.success(id: id, ["prompts": .array(skills.map(\.promptJSON))])
        case "prompts/get":
            guard let skill = skills.first(where: { $0.name == params["name"]?.string }) else {
                return Self.failure(id: id, code: -32602, message: "Unknown prompt: \(params["name"]?.string ?? "(none)")")
            }
            return Self.success(id: id, skill.prompt(idea: params["arguments"]?["idea"]?.string))
        default:
            return Self.failure(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private var capabilities: [String: JSONValue] {
        var c: [String: JSONValue] = ["tools": ["listChanged": false]]
        if !skills.isEmpty {
            c["resources"] = [:]
            c["prompts"] = [:]
            c["extensions"] = ["io.modelcontextprotocol/skills": [:]]
        }
        return c
    }

    /// The fields the skills extension asks for on every result. They change only with the app.
    private static func cacheable(_ result: JSONValue) -> JSONValue {
        result.merging(["resultType": "complete", "ttlMs": 300_000, "cacheScope": "public"])
    }

    static func success(id: JSONValue, _ result: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    public static func failure(id: JSONValue, code: Int, message: String) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(code)), "message": .string(message)]]
    }

    private func encode(_ v: JSONValue) -> Data {
        (try? JSONEncoder().encode(v)) ?? Data()
    }
}

// MARK: - HTTP

/// A request read off a local socket. Only what the MCP endpoint needs.
public struct HTTPRequest: Hashable, Sendable {
    public var method: String
    public var path: String
    /// Lowercased names.
    public var headers: [String: String]
    public var body: Data

    public enum Parse: Hashable, Sendable {
        case incomplete
        case complete(HTTPRequest)
        case invalid
        case tooLarge
    }

    public static let maxBody = 2 << 20

    /// Parses `buffer` once headers and the whole body have arrived.
    public static func parse(_ buffer: Data) -> Parse {
        guard let end = buffer.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > 64 << 10 ? .invalid : .incomplete
        }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid }
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
        }
        if headers["transfer-encoding"] != nil { return .invalid }
        let length = headers["content-length"].flatMap { Int($0) } ?? 0
        guard length >= 0 else { return .invalid }
        guard length <= maxBody else { return .tooLarge }
        let bodyStart = end.upperBound
        guard buffer.endIndex - bodyStart >= length else { return .incomplete }
        let path = String(start[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        return .complete(HTTPRequest(
            method: String(start[0]), path: path, headers: headers,
            body: Data(buffer[bodyStart..<(bodyStart + length)])
        ))
    }

    /// Web pages may not drive the endpoint: no browser origin, and a Host
    /// that names this machine (against DNS rebinding).
    public func isLocalClient(port: UInt16) -> Bool {
        if let origin = headers["origin"], origin != "null" { return false }
        guard let host = headers["host"]?.lowercased() else { return false }
        return ["127.0.0.1:\(port)", "localhost:\(port)", "[::1]:\(port)"].contains(host)
    }
}

public func httpResponse(status: Int, reason: String, contentType: String? = nil, body: Data = Data(), extra: [String: String] = [:]) -> Data {
    var head = "HTTP/1.1 \(status) \(reason)\r\n"
    if let contentType { head += "Content-Type: \(contentType)\r\n" }
    head += "Content-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
    for (k, v) in extra.sorted(by: { $0.key < $1.key }) { head += "\(k): \(v)\r\n" }
    head += "\r\n"
    return Data(head.utf8) + body
}
