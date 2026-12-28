import Foundation
import Network

/// A Minecraft server without HTTPS and the forwarder, both on this computer and one port.
final class StandIns: Sendable {
    /// What a console would be sent to. Nothing in the tests asks it.
    private static let hostname = String(repeating: "0", count: 32) + "-join.mcbi.ai"
    private static let info =
        #"{"name":"Stand-in","protocol":2259,"version":"26.70","level":"World","players":1,"maxPlayers":10,"gameType":0}"#
    private static let largestRequest = 64 * 1024  // more than any request of the engine
    private static let firstByteOfTLS: UInt8 = 0x16

    let port: Int
    private let listener: NWListener
    let packets: PacketFileStandIn

    var forwarder: String { "http://127.0.0.1:\(port)" }

    init() async throws {
        let packets = try PacketFileStandIn()
        self.packets = packets
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.read(connection, Data(), packets)
        }
        port = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: Int(listener.port?.rawValue ?? 0))
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: .global())
        }
        self.listener = listener
    }

    func stop() { listener.cancel() }

    private static func read(_ connection: NWConnection, _ received: Data, _ packets: PacketFileStandIn) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: largestRequest) { data, _, isComplete, error in
            let received = received + (data ?? Data())
            if received.first == firstByteOfTLS { return connection.cancel() }
            if let answer = answer(to: String(decoding: received, as: UTF8.self), packets) {
                connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                read(connection, received, packets)
            }
        }
    }

    /// Returns nil until the whole request is there.
    private static func answer(to request: String, _ packets: PacketFileStandIn) -> String? {
        guard let end = request.range(of: "\r\n\r\n") else { return nil }
        let body = request[end.upperBound...]
        if request.hasPrefix("GET /v1/join ") { return ok(info) }
        if request.hasPrefix("GET /v1/packets ") {
            return packets.isKnown(in: request) ? empty("304 Not Modified") : ok(packets.content)
        }
        if request.hasPrefix("HEAD /v1/servers ") { return empty("405 Method Not Allowed") }
        guard request.hasPrefix("POST /v1/servers ") else { return empty("404 Not Found") }
        guard body.hasSuffix("}") else { return nil }
        return ok(#"{"hostname":"\#(hostname)"}"#)
    }

    private static func ok(_ body: String) -> String {
        "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: \(body.utf8.count)\r\nconnection: close\r\n\r\n\(body)"
    }

    private static func empty(_ status: String) -> String {
        "HTTP/1.1 \(status)\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
    }
}
