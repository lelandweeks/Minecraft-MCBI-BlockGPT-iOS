import Foundation
import Lanhost

enum CheckResult: Equatable {
    /// A console can join.
    case ok
    case noAnswer
    /// The server answers, but needs the forwarder, and the forwarder did not take it.
    case notForwarded
}

/// What the app needs from the engine. The tests use a stand-in.
@MainActor
protocol ServerEngine: AnyObject {
    var onReport: (Report) -> Void { get set }
    func setServers(_ servers: [Server])
    func start(onFailure: @escaping @MainActor @Sendable () -> Void)
    func stop(then done: @escaping @MainActor @Sendable () -> Void)
    func check(_ address: Address) async -> CheckResult
}

/// Calls the engine on one background queue, in order, because its calls can block.
@MainActor
final class EngineRunner: ServerEngine {
    var onReport: (Report) -> Void = { _ in }
    private let engine: LanhostEngine
    private let relay = ReportRelay()
    private let queue = DispatchQueue(label: "ai.mcbi.app.engine")

    #if targetEnvironment(simulator)
    static let wifi = ""  // the Mac's; the engine finds it
    #else
    static let wifi = "en0"  // always Wi-Fi on an iPhone
    #endif

    init(wifi: String = EngineRunner.wifi, forwarder: String = LanhostForwarderURL) {
        var error: NSError?
        guard let engine = LanhostNewEngine(LanhostModeDirect, wifi, forwarder, false, relay, &error) else {
            // Without the engine the app can do nothing. It fails only for an unknown mode.
            fatalError("The engine could not be made: \(String(describing: error))")
        }
        self.engine = engine
        relay.handler = { [weak self] in self?.onReport($0) }
    }

    func setServers(_ servers: [Server]) {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        let list = String(decoding: data, as: UTF8.self)
        run { engine in
            do {
                try engine.setServers(list)
            } catch {
                assertionFailure("The engine refused the servers: \(error)")
            }
        }
    }

    func start(onFailure: @escaping @MainActor @Sendable () -> Void) {
        run { engine in
            do {
                try engine.start()
            } catch {
                DispatchQueue.main.async(execute: onFailure)
            }
        }
    }

    func stop(then done: @escaping @MainActor @Sendable () -> Void) {
        run { engine in
            engine.stop()
            DispatchQueue.main.async(execute: done)
        }
    }

    func check(_ address: Address) async -> CheckResult {
        let engine = SendableEngine(engine)
        return await withCheckedContinuation { continuation in
            // Not on the queue: this can take half a minute, and the app may have to stop meanwhile.
            DispatchQueue.global(qos: .userInitiated).async {
                guard let result = try? engine.value.check(address.host, port: address.port) else {
                    return continuation.resume(returning: .noAnswer)
                }
                continuation.resume(returning: result.notForwarded ? .notForwarded : .ok)
            }
        }
    }

    private func run(_ work: @escaping @Sendable (LanhostEngine) -> Void) {
        let engine = SendableEngine(engine)
        queue.async { work(engine.value) }
    }
}

/// Unchecked is safe because the Go engine locks its state and can be called from any thread.
private struct SendableEngine: @unchecked Sendable {
    let value: LanhostEngine
    init(_ value: LanhostEngine) { self.value = value }
}

/// Passes the engine's reports to the main thread, in order. Unchecked is safe because its only state,
/// the handler, belongs to the main actor.
private final class ReportRelay: NSObject, LanhostStatusListenerProtocol, @unchecked Sendable {
    @MainActor var handler: (Report) -> Void = { _ in }

    func onStatus(_ json: String?) {
        guard let json, let report = try? JSONDecoder().decode(Report.self, from: Data(json.utf8)) else { return }
        DispatchQueue.main.async { self.handler(report) }
    }
}
