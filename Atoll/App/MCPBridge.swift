import AtollCore
import Foundation

/// `Atoll --mcp`: an MCP server over stdio for clients that launch one
/// (Claude Desktop, most editors). Each line on stdin is posted to the
/// running app's endpoint and its answer written to stdout. Runs before
/// SwiftUI builds any scene, so no second menu bar icon appears.
enum MCPBridge {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.contains("--mcp") else { return }
        var port = AppModel.mcpPort
        if let i = args.firstIndex(of: "--port"), args.count > i + 1, let p = UInt16(args[i + 1]) { port = p }
        let url = URL(string: "http://127.0.0.1:\(port)/mcp")!
        let session = URLSession(configuration: .ephemeral)
        while let line = readLine(strippingNewline: true) {
            let body = Data(line.trimmingCharacters(in: .whitespaces).utf8)
            guard !body.isEmpty else { continue }
            let (status, reply) = post(body, to: url, session: session)
            if status == 200, let reply {
                write(reply)
            } else if status != 202 {
                // Answer requests (not notifications) so the client isn't left waiting.
                guard let id = (try? JSONDecoder().decode(JSONValue.self, from: body))?["id"] else { continue }
                let message = status == nil
                    ? "Atoll isn't answering on port \(port). Open Atoll, then turn on Settings › Advanced › Allow MCP connections."
                    : "Atoll answered HTTP \(status!)."
                if let data = try? JSONEncoder().encode(MCPDispatcher.failure(id: id, code: -32000, message: message)) { write(data) }
            }
        }
        exit(0)
    }

    private final class Box: @unchecked Sendable {
        var status: Int?
        var data: Data?
    }

    private static func post(_ body: Data, to url: URL, session: URLSession) -> (Int?, Data?) {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, _ in
            box.status = (response as? HTTPURLResponse)?.statusCode
            box.data = data
            done.signal()
        }.resume()
        done.wait()
        return (box.status, box.data)
    }

    private static func write(_ data: Data) {
        FileHandle.standardOutput.write(data + Data("\n".utf8))
    }
}
