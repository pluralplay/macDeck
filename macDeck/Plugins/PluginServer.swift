import Foundation
import Network

/// Sends text frames to connected plugins / property inspectors.
protocol PluginTransport: AnyObject {
    var port: UInt16 { get }
    func send(_ text: String, to connection: ConnectionID)
    func close(_ connection: ConnectionID)
}

/// WebSocket server on 127.0.0.1 for plugins and property inspectors.
/// Callbacks (`onMessage`, `onClose`) are delivered on the main queue.
final class PluginServer: PluginTransport {
    enum ServerError: Error { case timeout, failed(String) }

    var onMessage: ((ConnectionID, String) -> Void)?
    var onClose: ((ConnectionID) -> Void)?

    private let queue = DispatchQueue(label: "macDeck.plugin-server")
    private var listener: NWListener?
    /// Accessed on `queue` only.
    private var connections: [ConnectionID: NWConnection] = [:]
    private var nextID = 1
    private(set) var port: UInt16 = 0

    /// Starts listening on a free port; blocks until the listener is ready (normally a few ms).
    @discardableResult
    func start(timeout: TimeInterval = 5) throws -> UInt16 {
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 32 * 1024 * 1024
        // Anyone on this Mac can connect, but a connection can do nothing until it registers with a secret:
        // a per-launch plugin UUID or an action context from the profile.
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.acceptLocalOnly = true
        let listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        var failure: Error?
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.port = listener.port?.rawValue ?? 0
                ready.signal()
            case .failed(let error):
                failure = error
                ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.start(queue: queue)
        self.listener = listener
        guard ready.wait(timeout: .now() + timeout) == .success else { throw ServerError.timeout }
        if let f = failure { throw ServerError.failed("\(f)") }
        return port
    }

    func stop() {
        queue.sync {
            connections.values.forEach { $0.cancel() }
            connections.removeAll()
            listener?.cancel()
            listener = nil
        }
    }

    func send(_ text: String, to connection: ConnectionID) {
        let data = Data(text.utf8)
        queue.async { [weak self] in
            guard let conn = self?.connections[connection] else { return }
            let meta = NWProtocolWebSocket.Metadata(opcode: .text)
            let ctx = NWConnection.ContentContext(identifier: "text", metadata: [meta])
            conn.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
        }
    }

    func close(_ connection: ConnectionID) {
        queue.async { [weak self] in self?.drop(connection) }
    }

    // MARK: - Connections (on `queue`)

    private func accept(_ conn: NWConnection) {
        let id = nextID
        nextID += 1
        connections[id] = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled, .waiting: self?.drop(id)
            default: break
            }
        }
        conn.start(queue: queue)
        receive(id, conn)
    }

    private func receive(_ id: ConnectionID, _ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, context, _, error in
            guard let self = self else { return }
            if let error = error {
                NSLog("macDeck plugin server: connection %d: %@", id, "\(error)")
                return self.drop(id)
            }
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            switch meta?.opcode {
            case .close?:
                return self.drop(id)
            case .text?, .binary?:
                if let data = data, let text = String(data: data, encoding: .utf8) {
                    DispatchQueue.main.async { self.onMessage?(id, text) }
                }
            default:
                break
            }
            guard self.connections[id] != nil else { return }
            self.receive(id, conn)
        }
    }

    private func drop(_ id: ConnectionID) {
        guard let conn = connections.removeValue(forKey: id) else { return }
        conn.cancel()
        DispatchQueue.main.async { [weak self] in self?.onClose?(id) }
    }
}
