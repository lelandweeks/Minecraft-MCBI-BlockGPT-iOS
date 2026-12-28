import Foundation
import OSLog

/// Keeps the last packet file from mcbi.ai on this iPhone. The engine reads it and checks what is in it.
struct PacketStore: Sendable {
    var file = URL.applicationSupportDirectory.appending(path: "packets.json")
    var log: @Sendable (String) -> Void = { message in
        Logger(subsystem: "ai.mcbi.app", category: "storage").error("\(message, privacy: .public)")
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
