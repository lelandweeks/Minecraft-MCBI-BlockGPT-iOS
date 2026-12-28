import Observation
import UIKit

/// The servers, what the engine says about them, and which screen shows.
@MainActor
@Observable
final class AppModel {
    enum Screen: Equatable {
        case add, home
        case edit(Server)
    }

    /// What keeps every server from the console. It shows above the list.
    enum Problem: Equatable {
        case noWiFi, localNetworkOff
    }

    enum Status: Equatable {
        case ready, joining, waiting, notAnswering, cantConnect
    }

    enum Sheet: Identifiable {
        case help, nextStep
        var id: Self { self }
    }

    enum FormError: Equatable {
        case noAnswer, notForwarded
    }

    /// Chosen. Sending also fails for a moment while Wi-Fi changes.
    static let localNetworkDelay = Duration.seconds(3)
    /// Chosen. Apple's question can open just after the first card.
    static let nextStepDelay = Duration.seconds(1)
    /// Chosen: soon enough that the player does not have to do anything.
    private static let portRetryDelay = Duration.seconds(2)

    private(set) var servers: [Server]
    private(set) var report = Report()
    private(set) var screen: Screen
    private(set) var isChecking = false
    private(set) var error: FormError?
    var sheet: Sheet? { didSet { offerNextStep() } }
    /// The engine can't tell a refused permission from one that is still being asked for, so this
    /// becomes true only when sending fails for a while with the app in front.
    private(set) var localNetworkIsOff = false

    @ObservationIgnored private let store: ServerStore
    @ObservationIgnored private let engine: any ServerEngine
    @ObservationIgnored private let localNetworkDelay: Duration
    @ObservationIgnored private let nextStepDelay: Duration
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var inBackground = false
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var localNetworkTask: Task<Void, Never>?
    @ObservationIgnored private var nextStep: ServerStore.NextStep?
    @ObservationIgnored private var nextStepTask: Task<Void, Never>?
    /// Changes when a form closes, so that a check that is still running has no effect.
    @ObservationIgnored private var formID = 0

    init(
        store: ServerStore = ServerStore(), engine: any ServerEngine = EngineRunner(),
        localNetworkDelay: Duration = AppModel.localNetworkDelay, nextStepDelay: Duration = AppModel.nextStepDelay
    ) {
        self.store = store
        self.engine = engine
        self.localNetworkDelay = localNetworkDelay
        self.nextStepDelay = nextStepDelay
        nextStep = store.loadNextStep()
        servers = store.load()
        screen = .add
        if !servers.isEmpty { screen = .home }
        engine.onReport = { [weak self] in self?.receive($0) }
        engine.setServers(servers)
    }

    // MARK: State

    var problem: Problem? {
        if report.status == .noWiFi { return .noWiFi }
        if localNetworkIsOff { return .localNetworkOff }
        return nil
    }

    func status(of server: Server) -> Status {
        guard problem == nil, report.status == .running else { return .waiting }
        return switch report.servers.first(where: { $0.id == server.id })?.state {
        case nil, .checking: .waiting
        case .ready: .ready
        case .joining: .joining
        case .down: .notAnswering
        case .notForwarded: .cantConnect
        }
    }

    private func receive(_ report: Report) {
        self.report = report
        watchLocalNetwork()
        offerNextStep()
    }

    /// Shows "Your server is on the console" when it is due and a card has reached the network. The delay is
    /// for Apple's question, which can appear just after the first card and makes the app inactive.
    private func offerNextStep() {
        guard nextStep == .due, isActive, screen == .home, sheet == nil, report.status == .running, report.announced
        else {
            nextStepTask?.cancel()
            nextStepTask = nil
            return
        }
        guard nextStepTask == nil else { return }
        nextStepTask = Task { [nextStepDelay] in
            try? await Task.sleep(for: nextStepDelay)
            guard !Task.isCancelled else { return }
            nextStepTask = nil
            nextStep = .shown
            store.save(.shown)
            sheet = .nextStep
        }
    }

    private func watchLocalNetwork() {
        guard report.status == .localNetworkOff, isActive else {
            localNetworkTask?.cancel()
            localNetworkTask = nil
            if report.status == .running { localNetworkIsOff = false }
            return
        }
        guard localNetworkTask == nil, !localNetworkIsOff else { return }
        localNetworkTask = Task { [localNetworkDelay] in
            try? await Task.sleep(for: localNetworkDelay)
            guard !Task.isCancelled else { return }
            localNetworkIsOff = true
            localNetworkTask = nil
        }
    }

    // MARK: Running

    func becomeActive() {
        isActive = true
        inBackground = false
        UIApplication.shared.isIdleTimerDisabled = true
        watchLocalNetwork()
        offerNextStep()
        runIfNeeded()
    }

    func becomeInactive() {
        isActive = false
        watchLocalNetwork()
        offerNextStep()
    }

    func enterBackground() {
        isActive = false
        inBackground = true
        UIApplication.shared.isIdleTimerDisabled = false
        watchLocalNetwork()
        offerNextStep()
        guard isRunning else { return }
        isRunning = false
        // iOS suspends the app soon after this. Ask for the time to close the socket first.
        let task = BackgroundTask()
        engine.stop { task.end() }
    }

    private func runIfNeeded() {
        guard !inBackground, isRunning == servers.isEmpty else { return }
        isRunning.toggle()
        guard isRunning else { return engine.stop {} }
        engine.start { [weak self] in
            // The port is taken. Try again as long as the app is open.
            self?.isRunning = false
            Task { [weak self] in
                try? await Task.sleep(for: Self.portRetryDelay)
                self?.runIfNeeded()
            }
        }
    }

    // MARK: Forms

    func showAdd() { show(.add) }
    func showEdit(_ server: Server) { show(.edit(server)) }
    func closeForm() { show(servers.isEmpty ? .add : .home) }
    func clearError() { error = nil }

    private func show(_ screen: Screen) {
        formID += 1
        isChecking = false
        error = nil
        self.screen = screen
        offerNextStep()
    }

    func add(address: String, port: String) async {
        guard !isChecking else { return }
        guard let address = Address(address: address, port: port) else {
            error = .noAnswer
            return
        }
        if servers.contains(where: { $0.host == address.host && $0.port == address.port }) {
            return closeForm()
        }
        guard await check(address) else { return }
        if servers.isEmpty, nextStep == nil {
            nextStep = .due
            store.save(.due)
        }
        update(servers + [Server(name: name(from: address), host: address.host, port: address.port)])
    }

    /// A name that the player typed stays. Without one, the name comes from the address.
    func save(_ server: Server, name: String, address: String, port: String) async {
        guard !isChecking else { return }
        guard let address = Address(address: address, port: port) else {
            error = .noAnswer
            return
        }
        if address.host != server.host || address.port != server.port {
            guard await check(address) else { return }
        }
        var changed = server
        changed.host = address.host
        changed.port = address.port
        let typed = Self.name(name)
        let isRenamed = name != server.name && typed != server.name
        if isRenamed { changed.isNamedByPlayer = typed != nil }
        if isRenamed, let typed {
            changed.name = typed
        } else if !changed.isNamedByPlayer, isRenamed || address.host != server.host {
            changed.name = self.name(from: address, for: server)
        }
        update(servers.map { $0.id == server.id ? changed : $0 })
    }

    func remove(_ server: Server) {
        update(servers.filter { $0.id != server.id })
    }

    /// The full address if another server already has the name.
    private func name(from address: Address, for server: Server? = nil) -> String {
        let others = servers.filter { $0.id != server?.id }
        guard let name = address.serverName, !others.contains(where: { $0.name == name }) else { return address.host }
        return name
    }

    /// Trims and shortens a name. Returns nil if nothing is left.
    static func name(_ text: String) -> String? {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Server.maxNameLength))
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Returns false if the server can't be used or the form was closed.
    private func check(_ address: Address) async -> Bool {
        isChecking = true
        error = nil
        let form = formID
        let result = await engine.check(address)
        guard form == formID else { return false }
        isChecking = false
        switch result {
        case .ok: return true
        case .noAnswer: error = .noAnswer
        case .notForwarded: error = .notForwarded
        }
        return false
    }

    private func update(_ servers: [Server]) {
        self.servers = servers
        store.save(servers)
        engine.setServers(servers)
        closeForm()
        runIfNeeded()
    }
}

/// Keeps the app running in the background until end is called or iOS ends the time.
@MainActor
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { self.end() } }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
