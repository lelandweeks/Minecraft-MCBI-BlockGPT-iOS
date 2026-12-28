import Foundation
import OSLog

/// Keeps the last packet file from mcbi.ai on this iPhone. The engine checks what is in it.
struct PacketStore: Sendable {
    var file = URL.applicationSupportDirectory.appending(path: "packets.json")
    var log: @Sendable (String) -> Void = { message in
        Logger(subsystem: "ai.mcbi.app", category: "storage").error("\(message, privacy: .public)")
    }

    /// Returns nil if there is no file, or none that can be read. The engine then uses the built-in one.
    func load() -> String? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        do {
            return try String(contentsOf: file, encoding: .utf8)
        } catch {
            log("Could not read the packets: \(ServerStore.code(of: error))")
            return nil
        }
    }

    func save(_ packets: String) {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try packets.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            log("Could not save the packets: \(ServerStore.code(of: error))")
        }
    }
}
