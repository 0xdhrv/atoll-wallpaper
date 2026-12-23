import AtollCore
import CryptoKit
import Foundation
import XCTest

@MainActor
final class MCPDispatchTests: XCTestCase {
    private func dispatcher() -> MCPDispatcher {
        MCPDispatcher(
            info: MCPServerInfo(name: "atoll", title: "Atoll", version: "test", instructions: "Hi"),
            tools: [MCPTool(name: "echo", title: "Echo", description: "Echoes", inputSchema: ["type": "object"], readOnly: true)],
            skills: [Self.skill],
            call: { name, args in
                args["fail"]?.bool == true ? .error("nope") : .text("\(name) \(args["say"]?.string ?? "")")
            }
        )
    }

    private static let skill = MCPSkill(markdown: "---\nname: draw\ndescription: Draws: well\n---\n\n# Draw\n\nSteps — one.\n")!

    private func send(_ message: JSONValue) async throws -> JSONValue? {
        let body = try JSONEncoder().encode(message)
        guard let reply = await dispatcher().handle(body: body) else { return nil }
        return try JSONDecoder().decode(JSONValue.self, from: reply)
    }

    func testInitializeEchoesSupportedVersion() async throws {
        let r = try await send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        XCTAssertEqual(r?["id"], 1)
        XCTAssertEqual(r?["result"]?["protocolVersion"], "2025-06-18")
        XCTAssertEqual(r?["result"]?["serverInfo"]?["name"], "atoll")
        XCTAssertNotNil(r?["result"]?["capabilities"]?["tools"])
    }

    func testInitializeOffersNewestForUnknownVersion() async throws {
        let r = try await send(["jsonrpc": "2.0", "id": "a", "method": "initialize", "params": ["protocolVersion": "1999-01-01"]])
        XCTAssertEqual(r?["id"], "a")
        XCTAssertEqual(r?["result"]?["protocolVersion"]?.string, MCPProtocol.supportedVersions[0])
    }

    func testNotificationsGetNoAnswer() async throws {
        let r = try await send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(r)
    }

    func testToolsListAndCall() async throws {
        let list = try await send(["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        XCTAssertEqual(list?["result"]?["tools"]?.array?.first?["name"], "echo")
        XCTAssertEqual(list?["result"]?["tools"]?.array?.first?["annotations"]?["readOnlyHint"], true)

        let ok = try await send(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "echo", "arguments": ["say": "hi"]]])
        XCTAssertEqual(ok?["result"]?["content"]?.array?.first?["text"], "echo hi")
        XCTAssertNil(ok?["result"]?["isError"])

        let failed = try await send(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "echo", "arguments": ["fail": true]]])
        XCTAssertEqual(failed?["result"]?["isError"], true)
    }

    func testSkillIsServedEveryWay() async throws {
        let hello = try await send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:]])
        let caps = hello?["result"]?["capabilities"]
        XCTAssertNotNil(caps?["resources"])
        XCTAssertNotNil(caps?["prompts"])
        XCTAssertNotNil(caps?["extensions"]?["io.modelcontextprotocol/skills"])

        let list = try await send(["jsonrpc": "2.0", "id": 2, "method": "skills/list", "params": [:]])
        let entry = try XCTUnwrap(list?["result"]?["skills"]?.array?.first)
        XCTAssertEqual(entry["uri"], "skill://draw/SKILL.md")
        XCTAssertEqual(entry["frontmatter"], ["name": "draw", "description": "Draws: well"])

        let one = try await send(["jsonrpc": "2.0", "id": 3, "method": "skills/get", "params": ["uri": "skill://draw/SKILL.md"]])
        XCTAssertEqual(one?["result"]?["skill"], entry)

        let read = try await send(["jsonrpc": "2.0", "id": 4, "method": "resources/read", "params": ["uri": "skill://draw/SKILL.md"]])
        let text = try XCTUnwrap(read?["result"]?["contents"]?.array?.first?["text"]?.string)
        XCTAssertEqual(text, Self.skill.markdown)
        let file = entry["resources"]?.array?.first
        XCTAssertEqual(file?["size"]?.number, Double(text.utf8.count))
        XCTAssertEqual(file?["digest"]?.string, "sha256:" + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined())

        let resources = try await send(["jsonrpc": "2.0", "id": 5, "method": "resources/list"])
        XCTAssertEqual(resources?["result"]?["resources"]?.array?.first?["mimeType"], "text/markdown")

        let prompt = try await send(["jsonrpc": "2.0", "id": 6, "method": "prompts/get", "params": ["name": "draw", "arguments": ["idea": "a red lake"]]])
        let said = try XCTUnwrap(prompt?["result"]?["messages"]?.array?.first?["content"]?["text"]?.string)
        XCTAssertTrue(said.contains("a red lake"))
        XCTAssertTrue(said.contains("# Draw"))
        XCTAssertFalse(said.contains("name: draw"))
    }

    func testUnknownSkillsAreInvalidParams() async throws {
        for (method, params) in [("skills/get", ["uri": "skill://x/SKILL.md"]), ("resources/read", ["uri": "skill://x/SKILL.md"]), ("prompts/get", ["name": "x"])] as [(String, JSONValue)] {
            let r = try await send(["jsonrpc": "2.0", "id": 1, "method": .string(method), "params": params])
            XCTAssertEqual(r?["error"]?["code"], -32602, method)
        }
    }

    func testUnknownToolAndMethodAreProtocolErrors() async throws {
        let tool = try await send(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "nope"]])
        XCTAssertEqual(tool?["error"]?["code"], -32602)
        let method = try await send(["jsonrpc": "2.0", "id": 6, "method": "sampling/whatever"])
        XCTAssertEqual(method?["error"]?["code"], -32601)
    }

    func testParseErrorAndBatch() async throws {
        let junk = await dispatcher().handle(body: Data("{nope".utf8))
        let parsed = try XCTUnwrap(junk.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) })
        XCTAssertEqual(parsed["error"]?["code"], -32700)

        let batch = try await send([
            ["jsonrpc": "2.0", "id": 1, "method": "ping"],
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
        ])
        XCTAssertEqual(batch?.array?.count, 1)
    }

    func testImageContentIsBase64() {
        let content = MCPToolResult([.image(Data([1, 2, 3]), mimeType: "image/png")])
        XCTAssertEqual(content.content.count, 1)
        XCTAssertEqual(JSONValue.number(7).text, "7")
        XCTAssertEqual(JSONValue.number(0.5).text, "0.5")
    }
}

final class HTTPRequestTests: XCTestCase {
    private func raw(_ head: String, body: String = "") -> Data {
        Data((head + "\r\n\r\n" + body).utf8)
    }

    func testCompletePost() {
        let body = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let data = raw("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:47823\r\nContent-Length: \(body.utf8.count)\r\nContent-Type: application/json", body: body)
        guard case let .complete(r) = HTTPRequest.parse(data) else { return XCTFail("not parsed") }
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.path, "/mcp")
        XCTAssertEqual(String(decoding: r.body, as: UTF8.self), body)
        XCTAssertTrue(r.isLocalClient(port: 47823))
    }

    func testWaitsForTheWholeBody() {
        let data = raw("POST /mcp HTTP/1.1\r\nHost: localhost:47823\r\nContent-Length: 10", body: "12345")
        XCTAssertEqual(HTTPRequest.parse(data), .incomplete)
        XCTAssertEqual(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nHost".utf8)), .incomplete)
    }

    func testRefusesWhatItDoesNotSpeak() {
        XCTAssertEqual(HTTPRequest.parse(raw("garbage")), .invalid)
        XCTAssertEqual(HTTPRequest.parse(raw("POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked")), .invalid)
        XCTAssertEqual(HTTPRequest.parse(raw("POST /mcp HTTP/1.1\r\nContent-Length: 99999999")), .tooLarge)
    }

    func testBrowsersAndRebindingAreRefused() {
        func request(_ headers: String) -> HTTPRequest? {
            if case let .complete(r) = HTTPRequest.parse(raw("POST /mcp?x=1 HTTP/1.1\r\n" + headers)) { return r }
            return nil
        }
        XCTAssertEqual(request("Host: 127.0.0.1:47823")?.path, "/mcp")
        XCTAssertFalse(request("Host: 127.0.0.1:47823\r\nOrigin: https://evil.example")!.isLocalClient(port: 47823))
        XCTAssertFalse(request("Host: evil.example:47823")!.isLocalClient(port: 47823))
        XCTAssertFalse(request("Host: 127.0.0.1:1234")!.isLocalClient(port: 47823))
        XCTAssertFalse(request("Content-Length: 0")!.isLocalClient(port: 47823))
    }

    func testResponseHasLength() {
        let r = String(decoding: httpResponse(status: 200, reason: "OK", contentType: "application/json", body: Data("{}".utf8)), as: UTF8.self)
        XCTAssertTrue(r.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(r.contains("Content-Length: 2\r\n"))
        XCTAssertTrue(r.hasSuffix("\r\n\r\n{}"))
    }
}

final class SceneAuthoringTests: XCTestCase {
    private let palette: JSONValue = [
        "plate": "#8E6F45", "edge": "#C2A77A", "line": "#F6FAF8", "near": "#7ED8D2",
        "far": "#1FA2B5", "accent": "#FFFFFF", "shadow": "#0F6170",
    ]

    func testEveryShippedSceneRoundTrips() throws {
        for theme in try shippedThemes() {
            let json = try JSONValue(encoding: theme)
            XCTAssertEqual(try SceneAuthoring.parse(json).get(), theme, theme.id)
        }
    }

    func testMinimalScene() throws {
        let t = try SceneAuthoring.parse(["id": "salt-flat", "name": "Salt Flat", "generator": "clearing", "style": "dunes", "palette": palette]).get()
        XCTAssertEqual(t.generator, .clearing)
        XCTAssertEqual(t.style, .dunes)
        XCTAssertEqual(t.priority, "P0")
    }

    func testProblemsAreListedTogether() {
        var bad = palette.object!
        bad["far"] = "blue"
        bad.removeValue(forKey: "shadow")
        guard case let .failure(p) = SceneAuthoring.parse([
            "id": "Bad Id", "generator": "volcano", "visitor": "dragon", "palette": .object(bad), "colour": "x",
        ]) else { return XCTFail("accepted") }
        let all = p.messages.joined(separator: "\n")
        for needle in ["Unknown field \"colour\"", "id \"Bad Id\"", "name is required", "generator \"volcano\"", "visitor \"dragon\"", "palette.far", "palette.shadow is missing"] {
            XCTAssertTrue(all.contains(needle), "missing: \(needle)\n\(all)")
        }
    }

    func testDunesNeedClearing() {
        guard case let .failure(p) = SceneAuthoring.parse(["id": "x", "name": "X", "generator": "shore", "style": "dunes", "palette": palette]) else {
            return XCTFail("accepted")
        }
        XCTAssertTrue(p.messages[0].contains("dunes"))
    }

    func testPaleSandNamesAPassingColour() throws {
        var pale = palette.object!
        pale["plate"] = "#E8D9B0"
        guard case let .failure(p) = SceneAuthoring.parse(["id": "pale", "name": "Pale", "generator": "shore", "palette": .object(pale)]) else {
            return XCTFail("accepted")
        }
        XCTAssertTrue(p.messages[0].hasPrefix("palette.plate #E8D9B0 reaches"), p.messages[0])
        let fixed = SceneAuthoring.legiblePlate(RGB(hex: "#E8D9B0")!)
        XCTAssertTrue(p.messages[0].contains(fixed.hexString))
        XCTAssertGreaterThanOrEqual(contrastRatio(fixed, .white), 4.5)
        pale["plate"] = .string(fixed.hexString)
        XCTAssertNoThrow(try SceneAuthoring.parse(["id": "pale", "name": "Pale", "generator": "shore", "palette": .object(pale)]).get())
    }

    func testSchemaListsEveryEnumCase() {
        let props = SceneAuthoring.sceneSchema["properties"]
        XCTAssertEqual(props?["visitor"]?["enum"]?.array?.count, VisitorKind.allCases.count)
        XCTAssertEqual(props?["decorations"]?["items"]?["enum"]?.array?.count, DecorationKind.allCases.count)
        XCTAssertEqual(props?["palette"]?["required"]?.array?.count, 7)
    }

    func testSampleDesktopFitsTheScreen() {
        let l = SceneAuthoring.sampleLayout(screen: builtIn)
        XCTAssertFalse(l.items.isEmpty)
        for item in l.items { XCTAssertTrue(builtIn.frame.contains(item.globalCenter), item.name) }
        XCTAssertEqual(iconRects(layout: l, screen: builtIn, measure: stubMeasure).count, l.items.count)
    }
}
