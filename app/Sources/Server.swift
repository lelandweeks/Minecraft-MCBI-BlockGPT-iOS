import Foundation
import Network

/// One saved Minecraft server. The engine reads the same JSON.
struct Server: Codable, Identifiable, Equatable {
    static let maxNameLength = 32

    var id = UUID().uuidString
    var name: String
    var host: String
    var port: Int
    /// False while the name comes from the address.
    var isNamedByPlayer = false
}

extension Server {
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        host = try values.decode(String.self, forKey: .host)
        port = try values.decode(Int.self, forKey: .port)
        // Lists from before this field: a server that nobody named had its address as name.
        isNamedByPlayer = try values.decodeIfPresent(Bool.self, forKey: .isNamedByPlayer) ?? (name != host)
    }
}

/// An address and port as the player typed them, cleaned up.
struct Address: Equatable {
    static let defaultPort = "19132"

    var host: String
    var port: Int

    /// Returns nil if it can't be an address and a port. A port in the address wins, because that
    /// happens when someone pastes `host:port`.
    init?(address: String, port: String) {
        var host = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var port = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = host.firstIndex(of: ":") {
            port = String(host[host.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            host = String(host[..<colon]).trimmingCharacters(in: .whitespaces)
        }
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, host.rangeOfCharacter(from: Self.notInHost) == nil,
            let number = Int(port), (1...65535).contains(number)
        else { return nil }
        self.host = host
        self.port = number
    }

    /// First parts of an address that only say what it is for.
    private static let purposes: Set = [
        "play", "mc", "mco", "pe", "bedrock", "geo", "join", "go", "hub", "server", "www",
    ]

    /// The part of the address that names the server: "Myworld" for `play.myworld.example`. Nil for an IP
    /// address, and if no part is left.
    var serverName: String? {
        guard IPv4Address(host) == nil else { return nil }
        let part = host.split(separator: ".").dropLast().drop { Self.purposes.contains(String($0)) }.first
        guard let part else { return nil }
        return String((part.prefix(1).uppercased() + part.dropFirst()).prefix(Server.maxNameLength))
    }

    /// Whether a change to the text only put one line break into it, also in place of selected text.
    static func isGoKey(from old: String, to new: String) -> Bool {
        let parts = new.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return parts.count == 2 && parts[0].count + parts[1].count <= old.count && old.hasPrefix(parts[0])
            && old.hasSuffix(parts[1])
    }

    private static let notInHost = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        .union(CharacterSet(charactersIn: "/\\?#@:%[]"))
}

/// What the engine reports, see `StatusListener` in the engine.
struct Report: Codable, Equatable {
    enum Status: String, Codable {
        case stopped, running
        case noWiFi = "no-wifi"
        case localNetworkOff = "local-network-off"
    }

    enum State: String, Codable {
        case checking, ready, down, joining
        case notForwarded = "not-forwarded"
    }

    struct ServerState: Codable, Equatable {
        var id: String
        var state: State
    }

    var status = Status.stopped
    /// Whether the last card for the console could be sent. iOS says nowhere else that Local Network is allowed.
    var announced = false
    var servers: [ServerState] = []
}
