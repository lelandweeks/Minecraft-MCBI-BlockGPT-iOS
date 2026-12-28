#if DEBUG
import Foundation

// swiftlint:disable force_try - a test that passes nonsense has to stop here

/// Lets the UI tests start the app in a given state. It is not in the Release build.
@MainActor
enum TestSupport {
    /// A state to show without the engine, from the environment variable MCBI_PREVIEW.
    struct Preview: Decodable {
        var servers: [Server]
        var report: Report
        var screen: String?
        var typedAddress: String?
    }

    private static let environment = ProcessInfo.processInfo.environment

    static let preview = environment["MCBI_PREVIEW"].map {
        try! JSONDecoder().decode(Preview.self, from: Data($0.utf8))
    }

    static var typedAddress: String? { preview?.typedAddress }

    /// MCBI_FORWARDER runs the real engine with a stand-in forwarder at that address. It then sends
    /// nothing to other devices. MCBI_SERVERS replaces the saved servers.
    private static func modelWithStandIns(forwarder: String) -> AppModel {
        let store = ServerStore()
        if let list = environment["MCBI_SERVERS"] {
            store.save(try! JSONDecoder().decode([Server].self, from: Data(list.utf8)))
            store.forgetNextStep()
        }
        return AppModel(store: store, engine: EngineRunner(wifi: "lo0", forwarder: forwarder))
    }

    static func model() -> AppModel? {
        if let forwarder = environment["MCBI_FORWARDER"] { return modelWithStandIns(forwarder: forwarder) }
        // The unit tests run inside the app. It must not use the network meanwhile.
        let isTestHost = environment["XCTestConfigurationFilePath"] != nil
        guard let preview = preview ?? (isTestHost ? Preview(servers: [], report: Report()) : nil) else {
            return nil
        }
        let store = ServerStore(file: .temporaryDirectory.appending(path: "preview.json"))
        store.save(preview.servers)
        let engine = StillEngine()
        let model = AppModel(store: store, engine: engine, localNetworkDelay: .zero)
        engine.report = preview.report
        switch preview.screen {
        case "add": model.showAdd()
        case "adderror":
            model.showAdd()
            Task {
                try? await Task.sleep(for: .milliseconds(500))  // after the address was filled in
                await model.add(address: "", port: "")
            }
        case "addnotforwarded":
            model.showAdd()
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                await model.add(address: "play.example.com", port: Address.defaultPort)
            }
        case "edit", "remove": model.showEdit(preview.servers[0])
        case "help": model.sheet = .help
        case "nextstep": model.sheet = .nextStep
        default: break
        }
        return model
    }

    private final class StillEngine: ServerEngine {
        var onReport: (Report) -> Void = { _ in }
        var report = Report()
        func setServers(_ servers: [Server]) {}
        func start(onFailure: @escaping @MainActor @Sendable () -> Void) { onReport(report) }
        func stop(then done: @escaping @MainActor @Sendable () -> Void) { done() }
        func check(_ address: Address) async -> CheckResult { .notForwarded }
    }
}
#endif
