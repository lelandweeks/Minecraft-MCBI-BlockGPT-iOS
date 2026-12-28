import Foundation
import OSLog

/// Keeps the servers in one file on this iPhone.
struct ServerStore {
    var file = URL.applicationSupportDirectory.appending(path: "servers.json")
    /// Never gets a server's name or address.
    var log: (String) -> Void = { message in
        Logger(subsystem: "ai.mcbi.app", category: "storage").error("\(message, privacy: .public)")
    }

    /// A file that can't be read is kept under another name, because the next save replaces the file.
    func load() -> [Server] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        do {
            return try JSONDecoder().decode([Server].self, from: Data(contentsOf: file))
        } catch {
            log("Could not read the servers: \(Self.code(of: error))")
            keepUnreadableFile()
            return []
        }
    }

    private func keepUnreadableFile() {
        let kept = file.deletingLastPathComponent().appending(path: "servers-unreadable-\(UUID().uuidString).json")
        do {
            try FileManager.default.moveItem(at: file, to: kept)
        } catch {
            log("Could not keep the unreadable servers: \(Self.code(of: error))")
        }
    }

    /// The error's text can hold a part of the file.
    private static func code(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    func save(_ servers: [Server]) {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(servers).write(to: file, options: .atomic)
        } catch {
            log("Could not save the servers: \(Self.code(of: error))")
        }
    }

    /// "Your server is on the console" shows once: it is due from the first added server until it was shown.
    enum NextStep: String { case due, shown }

    private var nextStepFile: URL { file.deletingLastPathComponent().appending(path: "next-step") }

    func loadNextStep() -> NextStep? {
        (try? String(contentsOf: nextStepFile, encoding: .utf8)).flatMap(NextStep.init)
    }

    func save(_ step: NextStep) {
        do {
            try step.rawValue.write(to: nextStepFile, atomically: true, encoding: .utf8)
        } catch {
            log("Could not save the step: \(Self.code(of: error))")
        }
    }

    #if DEBUG
    func forgetNextStep() { try? FileManager.default.removeItem(at: nextStepFile) }
    #endif
}
