import Foundation
import Testing
import UIKit

@testable import MCBI

@MainActor
private final class FakeEngine: ServerEngine {
    var onReport: (Report) -> Void = { _ in }
    var servers: [Server] = []
    var running = false
    var starts = 0
    var failsToStart = false
    var checked: [Address] = []
    var answer = CheckResult.ok
    /// When set, a check waits until this is called.
    var holdsChecks = false
    var release: (() -> Void)?

    func setServers(_ servers: [Server]) { self.servers = servers }
    func start(onFailure: @escaping @MainActor @Sendable () -> Void) {
        starts += 1
        if failsToStart { onFailure() } else { running = true }
    }
    func stop(then done: @escaping @MainActor @Sendable () -> Void) {
        running = false
        done()
    }
    func check(_ address: Address) async -> CheckResult {
        checked.append(address)
        if holdsChecks { await withCheckedContinuation { c in release = { c.resume() } } }
        return answer
    }
}

@MainActor
struct AppModelTests {
    private let engine = FakeEngine()
    private let store = ServerStore(file: .temporaryDirectory.appending(path: "\(UUID().uuidString)/servers.json"))
    private let a = Server(id: "a", name: "A", host: "a.example", port: 19132)
    private let b = Server(id: "b", name: "B", host: "b.example", port: 19132)

    private func model(_ servers: [Server] = []) -> AppModel {
        store.save(servers)
        return AppModel(
            store: store, engine: engine, localNetworkDelay: .milliseconds(50), nextStepDelay: .milliseconds(50))
    }

    private func report(
        _ status: Report.Status = .running, announced: Bool = false, _ states: (String, Report.State)...
    ) {
        engine.onReport(
            Report(status: status, announced: announced, servers: states.map { .init(id: $0.0, state: $0.1) }))
    }

    // MARK: Opening the app

    @Test func startsByItselfWithSavedServers() {
        let model = model([a, b])
        #expect(model.screen == .home)
        #expect(!engine.running)
        model.becomeActive()
        #expect(engine.running)
        #expect(engine.servers == [a, b])
        #expect(UIApplication.shared.isIdleTimerDisabled)
    }

    @Test func stopsInTheBackgroundAndStartsAgain() {
        let model = model([a])
        model.becomeActive()
        model.becomeInactive()
        #expect(engine.running)  // Control Center
        model.enterBackground()
        #expect(!engine.running)
        #expect(!UIApplication.shared.isIdleTimerDisabled)
        model.becomeActive()
        #expect(engine.running)
        #expect(engine.starts == 2)
    }

    @Test func showsTheFormWithoutServers() {
        let model = model()
        #expect(model.screen == .add)
        model.becomeActive()
        #expect(!engine.running)
        model.closeForm()
        #expect(model.screen == .add)
    }

    @Test func triesAgainWhenThePortIsTaken() async throws {
        engine.failsToStart = true
        let model = model([a])
        model.becomeActive()
        #expect(!engine.running)
        engine.failsToStart = false
        try await Task.sleep(for: .seconds(2.5))
        #expect(engine.running)
    }

    // MARK: Adding

    @Test func addsAServerNamedAfterItsAddress() async {
        let model = model()
        model.becomeActive()
        await model.add(address: " Play.Example.com:25565 ", port: "19132")
        #expect(engine.checked == [Address(address: "play.example.com", port: "25565")])
        #expect(model.servers.map(\.name) == ["Example"])
        #expect(model.screen == .home)
        #expect(engine.running)
        #expect(engine.servers == model.servers)
        #expect(store.load() == model.servers)
    }

    @Test func doesNotSaveAServerThatDoesNotAnswer() async {
        engine.answer = .noAnswer
        let model = model()
        await model.add(address: "a.example", port: "19132")
        #expect(model.error == .noAnswer)
        #expect(!model.isChecking)
        #expect(model.screen == .add)
        #expect(store.load().isEmpty)
        model.clearError()
        #expect(model.error == nil)
    }

    @Test func doesNotBlameTheServerWhenTheForwarderCantTakeIt() async {
        engine.answer = .notForwarded
        let model = model([a])
        model.showAdd()
        await model.add(address: "b.example", port: "19132")
        #expect(model.error == .notForwarded)
        #expect(model.error?.text == "Servers can't be added right now. Try again later.")
        #expect(model.screen == .add)
        #expect(store.load() == [a])
    }

    @Test func refusesNonsenseWithoutAsking() async {
        let model = model()
        await model.add(address: "", port: "19132")
        #expect(model.error == .noAnswer)
        #expect(engine.checked.isEmpty)
    }

    @Test func doesNotAddAServerTwice() async {
        let model = model([a])
        model.showAdd()
        await model.add(address: "A.example", port: "19132")
        #expect(model.servers == [a])
        #expect(model.screen == .home)
        #expect(engine.checked.isEmpty)
    }

    @Test func aClosedFormAddsNothing() async {
        engine.holdsChecks = true
        let model = model([a])
        model.showAdd()
        let adding = Task { await model.add(address: "b.example", port: "19132") }
        while engine.release == nil { await Task.yield() }
        #expect(model.isChecking)
        await model.add(address: "c.example", port: "19132")  // a second tap
        #expect(engine.checked.count == 1)
        model.closeForm()
        engine.release?()
        await adding.value
        #expect(model.servers == [a])
        #expect(!model.isChecking)
        #expect(model.screen == .home)
    }

    // MARK: Editing and removing

    @Test func renamesWithoutAsking() async {
        let model = model([a, b])
        model.showEdit(a)
        #expect(model.screen == .edit(a))
        await model.save(a, name: "  New name ", address: "a.example", port: "19132")
        #expect(model.servers.map(\.name) == ["New name", "B"])
        #expect(model.servers.first?.id == "a")
        #expect(engine.checked.isEmpty)
        #expect(engine.servers == model.servers)
        #expect(store.load() == model.servers)
        #expect(model.screen == .home)
    }

    @Test func aLongNameIsShortened() async {
        let model = model([a])
        await model.save(a, name: String(repeating: "é", count: 40), address: "a.example", port: "19132")
        #expect(model.servers.map(\.name) == [String(repeating: "é", count: 32)])
    }

    @Test func aNameFromTheAddressFollowsIt() async {
        let model = model()
        await model.add(address: "play.myworld.example", port: "19132")
        await model.save(model.servers[0], name: "Myworld", address: "play.myworld.example", port: "19133")
        #expect(model.servers.map(\.name) == ["Myworld"])
        await model.save(model.servers[0], name: "Myworld", address: "mc.other.example", port: "19133")
        #expect(model.servers.map(\.name) == ["Other"])
        await model.save(model.servers[0], name: "Other ", address: "93.184.215.14", port: "19133")
        #expect(model.servers.map(\.name) == ["93.184.215.14"])
    }

    @Test func aTypedNameStays() async {
        let model = model()
        await model.add(address: "play.myworld.example", port: "19132")
        await model.save(model.servers[0], name: "Home", address: "play.myworld.example", port: "19132")
        await model.save(model.servers[0], name: "Home", address: "other.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Home"])
        #expect(store.load() == model.servers)
        let restarted = AppModel(store: store, engine: engine)
        await restarted.save(restarted.servers[0], name: "Home", address: "third.example", port: "19132")
        #expect(restarted.servers.map(\.name) == ["Home"])
    }

    @Test func aClearedNameComesFromTheAddressAgain() async {
        let model = model()
        await model.add(address: "play.myworld.example", port: "19132")
        await model.save(model.servers[0], name: "Home", address: "play.myworld.example", port: "19132")
        await model.save(model.servers[0], name: "  ", address: "play.myworld.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Myworld"])
        await model.save(model.servers[0], name: "Myworld", address: "other.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Other"])
        await model.save(model.servers[0], name: "", address: "third.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Third"])
    }

    @Test func aNameThatAnotherServerHasIsNotTakenAgain() async {
        let model = model()
        await model.add(address: "play.myworld.example", port: "19132")
        await model.add(address: "mc.myworld.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Myworld", "mc.myworld.example"])
        await model.save(model.servers[1], name: "", address: "mc.myworld.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Myworld", "mc.myworld.example"])
        await model.save(model.servers[1], name: "mc.myworld.example", address: "mc.other.example", port: "19132")
        #expect(model.servers.map(\.name) == ["Myworld", "Other"])
    }

    @Test func checksAChangedAddress() async {
        let model = model([a])
        model.showEdit(a)
        engine.answer = .noAnswer
        await model.save(a, name: "New", address: "a.example", port: "19133")
        #expect(model.error == .noAnswer)
        #expect(model.servers == [a])
        #expect(model.screen == .edit(a))
        engine.answer = .ok
        await model.save(a, name: "New", address: "a.example", port: "19133")
        #expect(model.servers == [Server(id: "a", name: "New", host: "a.example", port: 19133, isNamedByPlayer: true)])
        #expect(engine.checked.count == 2)
    }

    @Test func stopsAfterTheLastServerIsRemoved() {
        let model = model([a, b])
        model.becomeActive()
        model.remove(a)
        #expect(model.servers == [b])
        #expect(engine.running)
        #expect(model.screen == .home)
        model.remove(b)
        #expect(!engine.running)
        #expect(model.screen == .add)
        #expect(store.load().isEmpty)
    }

    // MARK: States

    @Test func showsWhatTheEngineReports() {
        let model = model([a, b])
        model.becomeActive()
        #expect(model.problem == nil)
        #expect(model.status(of: a) == .waiting)
        report(.running, ("a", .checking), ("b", .down))
        #expect(model.status(of: a) == .waiting)
        #expect(model.status(of: b) == .notAnswering)
        report(.running, ("a", .ready), ("b", .joining))
        #expect(model.status(of: a) == .ready)
        #expect(model.status(of: b) == .joining)
        report(.running, ("a", .notForwarded), ("b", .ready))
        #expect(model.status(of: a) == .cantConnect)
        report(.running, ("a", .ready), ("b", .ready))
        #expect(model.status(of: a) == .ready)
        report(.noWiFi, ("a", .ready), ("b", .down))
        #expect(model.problem == .noWiFi)
        #expect(model.status(of: a) == .waiting)
        #expect(model.status(of: b) == .waiting)
    }

    @Test func readsTheEnginesReport() throws {
        let json =
            #"{"status":"running","announced":true,"servers":[{"id":"a","state":"not-forwarded","players":0,"max":0}]}"#
        #expect(
            try JSONDecoder().decode(Report.self, from: Data(json.utf8))
                == Report(status: .running, announced: true, servers: [.init(id: "a", state: .notForwarded)]))
    }

    @Test func localNetworkOffShowsOnlyAfterTheQuestion() async throws {
        let model = model([a])
        model.becomeActive()
        model.becomeInactive()  // Apple's dialog is open
        report(.localNetworkOff, ("a", .ready))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.problem == nil)
        model.becomeActive()
        report(.running, ("a", .ready))  // allowed
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.problem == nil)
        report(.localNetworkOff, ("a", .ready))
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.problem == .localNetworkOff)
        #expect(model.status(of: a) == .waiting)
        report(.running, ("a", .ready))
        #expect(model.problem == nil)
    }

    // MARK: Your server is on the console

    @Test func nextStepShowsOnceAfterTheFirstServerIsAllowed() async throws {
        let model = model()
        model.becomeActive()
        await model.add(address: "a.example", port: "19132")
        let id = try #require(model.servers.first?.id)
        report(.running, (id, .ready))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.sheet == nil)  // no card was sent yet
        report(.running, announced: true, (id, .ready))
        model.becomeInactive()  // Apple's dialog opens
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.sheet == nil)
        report(.localNetworkOff, (id, .ready))
        model.becomeActive()
        report(.running, announced: true, (id, .ready))  // allowed
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.sheet == .nextStep)

        model.sheet = nil
        model.remove(model.servers[0])
        await model.add(address: "b.example", port: "19132")
        report(.running, announced: true, (model.servers[0].id, .ready))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.sheet == nil)
        #expect(store.loadNextStep() == .shown)
    }

    @Test func nextStepWaitsForHelpAndForTheNextStart() async throws {
        let first = model()
        await first.add(address: "a.example", port: "19132")  // closed before it could show
        let model = AppModel(store: store, engine: engine, localNetworkDelay: .zero, nextStepDelay: .milliseconds(50))
        model.becomeActive()
        model.sheet = .help
        report(.running, announced: true, (model.servers[0].id, .ready))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.sheet == .help)
        model.sheet = nil
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.sheet == .nextStep)
    }

    @Test func nextStepIsOnlyForTheFirstServer() async throws {
        let model = model([a])
        model.becomeActive()
        model.showAdd()
        await model.add(address: "b.example", port: "19132")
        report(.running, announced: true, ("a", .ready))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.sheet == nil)
        #expect(store.loadNextStep() == nil)
    }

    @Test func wordsAreTheCanvas() {
        let statuses: [AppModel.Status] = [.ready, .joining, .waiting, .notAnswering, .cantConnect]
        #expect(statuses.map(\.text) == ["Ready", "Joining", "Waiting", "Not answering", "Can’t connect"])
        #expect(AppModel.Problem.noWiFi.text == "Connect this iPhone to the same Wi-Fi as the console.")
        #expect(AppModel.Problem.localNetworkOff.text == "The console can’t see this iPhone without it.")
    }
}
