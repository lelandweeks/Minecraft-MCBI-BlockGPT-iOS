import Foundation
import Synchronization
import Testing
import UIKit

@testable import MCBI

struct AddressTests {
    @Test(arguments: [
        ("play.example.com", "19132", "play.example.com", 19132),
        ("  Play.Example.COM \n", " 19133 ", "play.example.com", 19133),
        ("play.example.com:25565", "19132", "play.example.com", 25565),
        (" play.example.com : 25565 ", "", "play.example.com", 25565),
        ("play.example.com.", "1", "play.example.com", 1),
        ("93.184.215.14", "65535", "93.184.215.14", 65535),
    ])
    func accepts(address: String, port: String, host: String, number: Int) {
        let parsed = Address(address: address, port: port)
        #expect(parsed?.host == host)
        #expect(parsed?.port == number)
    }

    @Test(arguments: [
        ("", "19132"), ("  ", "19132"), (":19132", "19132"), ("a.example", ""), ("a.example", "0"),
        ("a.example", "65536"), ("a.example", "x"), ("a.example:", "19132"), ("a.example:x", "19132"),
        ("a:1:2", "19132"), ("[::1]", "19132"), ("a b", "19132"), ("https://a.example", "19132"),
        ("a.example/x", "19132"), ("x@a.example", "19132"),
    ])
    func refuses(address: String, port: String) {
        #expect(Address(address: address, port: port) == nil)
    }

    @Test(arguments: [
        ("play.myworld.example", "Myworld"), ("myworld.example.net", "Myworld"), ("myworld.example", "Myworld"),
        ("bedrock.play.my-world.example", "My-world"), ("play.example.com", "Example"),
        ("myworld.play.example", "Myworld"),  // only leading parts are left out
        ("playground.example", "Playground"), ("play2.example", "Play2"),  // only whole parts are
        ("PLAY.MyWorld.example", "Myworld"), ("4worlds.example", "4worlds"),
        (String(repeating: "a", count: 40) + ".example", "A" + String(repeating: "a", count: 31)),
        ("93.184.215.14", nil), ("localhost", nil), ("play.example", nil), ("mc.hub.example", nil),
    ])
    func namesAServer(address: String, name: String?) {
        #expect(Address(address: address, port: "1")?.serverName == name)
    }

    @Test(arguments: ["play", "mc", "mco", "pe", "bedrock", "geo", "join", "go", "hub", "server", "www"])
    func leavesOutWhatAnAddressIsFor(part: String) {
        #expect(Address(address: "\(part).myworld.example", port: "1")?.serverName == "Myworld")
    }

    @Test(arguments: [
        ("a.example", "a.example\n", true), ("a.example", "a.ex\nample", true), ("", "\n", true),
        ("a.example", "\n", true),  // with all of it selected
        ("a.example", "a\nexample", true),
        ("a.example", "a.example", false), ("a.example", "a.exampl", false),
        ("", "a.example\n", false), ("", "a.\nexample", false), ("a", "a\n\n", false), ("a", "a\r\nb", false),
    ])
    func knowsTheGoKeyFromAPastedLineBreak(old: String, new: String, isGoKey: Bool) {
        #expect(Address.isGoKey(from: old, to: new) == isGoKey)
    }
}

struct ServerStoreTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "servers.json")

    @Test func startsEmpty() {
        #expect(ServerStore(file: file).load().isEmpty)
    }

    @Test func keepsServers() {
        let store = ServerStore(file: file)
        let servers = [
            Server(name: "Ünï 🧱", host: "a.example", port: 1),
            Server(name: "B", host: "b.example", port: 2, isNamedByPlayer: true),
        ]
        store.save(servers)
        #expect(store.load() == servers)
    }

    @Test func readsAListFromBeforeNamesCameFromTheAddress() throws {
        let store = ServerStore(file: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let list =
            #"[{"id":"a","name":"Home","host":"a.example","port":1},{"id":"b","name":"b.example","host":"b.example","port":2}]"#
        try Data(list.utf8).write(to: file)
        #expect(store.load().map(\.name) == ["Home", "b.example"])
        #expect(store.load().map(\.isNamedByPlayer) == [true, false])
    }

    @Test func keepsAFileThatItCantRead() throws {
        let messages = Messages()
        let store = ServerStore(file: file, log: messages.add)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let broken = [#"[{"name":"Blocky Bay","host":"play.example.com"}]"#, "Blocky Bay"]
        for text in broken {
            try Data(text.utf8).write(to: file)
            #expect(store.load().isEmpty)
            store.save([])
        }
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("servers-unreadable-") }
            .map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(kept.sorted() == broken.sorted())
        #expect(messages.all.count == 2)
        #expect(messages.all.allSatisfy { $0.hasPrefix("Could not read the servers: ") })
        #expect(!messages.all.joined().contains("Blocky") && !messages.all.joined().contains("example"))
    }

    @Test func saysWhenItCantSave() throws {
        let messages = Messages()
        let notAFolder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: notAFolder)
        let store = ServerStore(file: notAFolder.appending(path: "servers.json"), log: messages.add)
        store.save([Server(name: "Blocky Bay", host: "play.example.com", port: 1)])
        store.save(.due)
        #expect(messages.all.count == 2)
        #expect(messages.all.first?.hasPrefix("Could not save the servers: ") == true)
        #expect(messages.all.last?.hasPrefix("Could not save the step: ") == true)
        #expect(!messages.all.joined().contains("Blocky") && !messages.all.joined().contains("example"))
    }

    @Test func aMissingFileIsNoError() {
        let messages = Messages()
        #expect(ServerStore(file: file, log: messages.add).load().isEmpty)
        #expect(messages.all.isEmpty)
    }

    private final class Messages {
        private(set) var all: [String] = []
        func add(_ message: String) { all.append(message) }
    }
}

struct PacketStoreTests {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "packets.json")

    @Test func keepsTheLastFile() throws {
        let store = PacketStore(file: file, log: { Issue.record("\($0)") })
        for packets in [#"{"revision": 2}"#, #"{"revision": 1}"#] {
            store.save(packets)
            #expect(try String(contentsOf: file, encoding: .utf8) == packets)
        }
    }

    @Test func saysWhenItCantSave() throws {
        let notAFolder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: notAFolder)
        let messages = Mutex<[String]>([])
        let log: @Sendable (String) -> Void = { message in messages.withLock { $0.append(message) } }
        PacketStore(file: notAFolder.appending(path: "packets.json"), log: log).save("new")
        #expect(messages.withLock { $0.count } == 1)
        #expect(messages.withLock { $0.first?.hasPrefix("Could not save the packets: ") } == true)
    }
}

struct ResourceTests {
    @Test func fontsAreThere() {
        for font in [Geist.regular, .medium, .semibold, .bold, .extrabold, .mono] {
            #expect(UIFont(name: font.rawValue, size: 12) != nil, "\(font)")
        }
    }

    @Test func licensesAreThere() {
        let names = License.all.map(\.name)
        #expect(names.contains("Geist and Geist Mono"))
        #expect(names.contains("NetherNetProxy"))
        #expect(names.contains("Go"))
        #expect(names.contains("github.com/pion/dtls/v3"))
        #expect(License.all.allSatisfy { $0.text.count > 500 })
    }

    @Test func privacyFileSaysNoTracking() throws {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let content = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let privacy = try #require(content as? [String: Any])
        #expect(privacy["NSPrivacyTracking"] as? Bool == false)
        #expect((privacy["NSPrivacyTrackingDomains"] as? [String])?.isEmpty == true)
        let collected = try #require(privacy["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        #expect(collected.count == 1)
        let data = try #require(collected.first)
        #expect(data["NSPrivacyCollectedDataType"] as? String == "NSPrivacyCollectedDataTypeOtherDataTypes")
        #expect(data["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
        #expect(data["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
        let purposes = data["NSPrivacyCollectedDataTypePurposes"] as? [String]
        #expect(purposes == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
    }

    @Test func infoSaysWhatItShould() {
        let info = Bundle.main.infoDictionary ?? [:]
        #expect(Bundle.main.bundleIdentifier == "ai.mcbi.app")
        #expect(info["CFBundleDisplayName"] as? String == "MCBI")
        #expect(info["NSLocalNetworkUsageDescription"] as? String == "This is how the console sees the server.")
    }
}
