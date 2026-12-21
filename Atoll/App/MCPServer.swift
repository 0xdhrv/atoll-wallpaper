import AtollCore
import Foundation
import Network

/// The MCP endpoint: POST http://127.0.0.1:<port>/mcp with JSON-RPC, JSON back.
/// Bound to loopback only; requests from web pages are refused.
@MainActor
final class MCPServer {
    enum State: Equatable {
        case stopped
        case listening(port: UInt16)
        case failed(String)
    }

    let port: UInt16
    private let dispatcher: MCPDispatcher
    private var listener: NWListener?
    var onStateChange: ((State) -> Void)?

    init(port: UInt16, dispatcher: MCPDispatcher) {
        self.port = port
        self.dispatcher = dispatcher
    }

    func start() {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            onStateChange?(.failed(error.localizedDescription))
            return
        }
        let port = self.port
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.onStateChange?(.listening(port: port))
                case let .failed(error):
                    log.error("MCP listener failed: \(String(describing: error), privacy: .public)")
                    let message = if case .posix(.EADDRINUSE) = error { "Port \(port) is in use by another app." } else { error.localizedDescription }
                    self?.onStateChange?(.failed(message))
                    self?.stop()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                connection.start(queue: .main)
                self.receive(connection, buffer: Data())
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 << 10) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                var buffer = buffer
                if let data { buffer.append(data) }
                switch HTTPRequest.parse(buffer) {
                case .incomplete:
                    if isComplete || error != nil { connection.cancel() } else { self.receive(connection, buffer: buffer) }
                case .invalid:
                    self.send(connection, httpResponse(status: 400, reason: "Bad Request"))
                case .tooLarge:
                    self.send(connection, httpResponse(status: 413, reason: "Payload Too Large"))
                case let .complete(request):
                    Task { @MainActor in self.send(connection, await self.route(request)) }
                }
            }
        }
    }

    private func route(_ request: HTTPRequest) async -> Data {
        guard request.path == "/mcp" || request.path == "/" else {
            return httpResponse(status: 404, reason: "Not Found")
        }
        guard request.isLocalClient(port: port) else {
            return httpResponse(status: 403, reason: "Forbidden", contentType: "text/plain", body: Data("Only local MCP clients may connect.".utf8))
        }
        guard request.method == "POST" else {
            // No server-to-client stream: every answer comes back on its POST.
            return httpResponse(status: 405, reason: "Method Not Allowed", extra: ["Allow": "POST"])
        }
        guard let reply = await dispatcher.handle(body: request.body) else {
            return httpResponse(status: 202, reason: "Accepted")
        }
        return httpResponse(status: 200, reason: "OK", contentType: "application/json", body: reply)
    }

    private func send(_ connection: NWConnection, _ data: Data) {
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
