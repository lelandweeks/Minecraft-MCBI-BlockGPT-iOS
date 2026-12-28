import XCTest

/// Runs the real engine with a stand-in server and a stand-in forwarder on this computer. The simulator
/// shares the Mac's network, so the test can see whether the engine holds UDP port 7551.
@MainActor
final class LifecycleTests: XCTestCase {
    private let app = XCUIApplication()
    private var standIns: StandIns?

    override func setUp() async throws {
        continueAfterFailure = false
        XCTAssertTrue(portIsFree(), "something else uses port 7551")
        standIns = try await StandIns()
    }

    override func tearDown() async throws {
        app.terminate()
        standIns?.stop()
    }

    private func launch(servers: String?) throws {
        app.launchEnvironment["MCBI_FORWARDER"] = try XCTUnwrap(standIns).forwarder
        app.launchEnvironment["MCBI_SERVERS"] = servers
        app.launch()
    }

    func testStartsByItselfAndStopsInTheBackground() throws {
        let port = try XCTUnwrap(standIns).port
        try launch(servers: #"[{"id":"a","name":"Blocky Bay","host":"localhost","port":\#(port)}]"#)
        expectCard("Blocky Bay, Ready")
        XCTAssertTrue(app.staticTexts["Servers"].exists)
        XCTAssertFalse(app.buttons["Start"].exists || app.buttons["Stop"].exists)
        for _ in 1...2 {
            XCTAssertFalse(portIsFree())
            XCUIDevice.shared.press(.home)
            waitForPort(free: true)
            app.activate()
            waitForPort(free: false)
            expectCard("Blocky Bay, Ready")
        }
    }

    func testAddsRenamesKeepsAndRemovesAServer() throws {
        try launch(servers: "[]")
        XCTAssertTrue(app.staticTexts["Join a server"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Cancel"].exists)
        XCTAssertTrue(portIsFree())
        type("LocalHost:\(try XCTUnwrap(standIns).port)", into: "Server address")
        app.buttons["Add server"].tap()
        let next = app.staticTexts["Ready to play"]
        XCTAssertTrue(next.waitForExistence(timeout: 30))
        app.buttons["Done"].tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 5))
        expectCard("localhost, Ready")
        XCTAssertFalse(portIsFree())

        app.buttons["localhost, Ready"].tap()
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()  // the end of the text
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + "Home")
        app.buttons["Save"].tap()
        expectCard("Home, Ready")

        app.terminate()
        try launch(servers: nil)
        expectCard("Home, Ready")
        XCTAssertFalse(next.waitForExistence(timeout: 5), "shown a second time")

        app.buttons["Home, Ready"].tap()
        app.buttons["Remove server"].tap()
        let question = app.alerts["Remove Home?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons["Cancel"].tap()
        app.buttons["Back to servers"].tap()
        expectCard("Home, Ready")
        app.buttons["Home, Ready"].tap()
        app.buttons["Remove server"].tap()
        question.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["Join a server"].waitForExistence(timeout: 5))
        waitForPort(free: true)
    }

    func testAsksForPacketsAtEachStartAndKeepsThem() throws {
        let standIns = try XCTUnwrap(standIns)
        try launch(servers: #"[{"id":"a","name":"Blocky Bay","host":"localhost","port":\#(standIns.port)}]"#)
        expectCard("Blocky Bay, Ready")
        waitForPacketRequests(1)
        XCUIDevice.shared.press(.home)
        waitForPort(free: true)
        app.activate()
        waitForPacketRequests(2)
        app.terminate()
        try launch(servers: nil)
        expectCard("Blocky Bay, Ready")
        waitForPacketRequests(3)
        let tags = standIns.packets.tagsOfRequests
        XCTAssertNotEqual(tags[0], standIns.packets.tag)
        XCTAssertEqual(Array(tags[1...]), [standIns.packets.tag, standIns.packets.tag])
    }

    func testDoesNotSaveAWrongAddress() throws {
        try launch(servers: "[]")
        type("localhost:1", into: "Server address")
        let field = app.descendants(matching: .any)["Server address"]
        // A Go key in the same change as the last letter counts as a pasted line break.
        let isTyped = expectation(for: NSPredicate(format: "value == 'localhost:1'"), evaluatedWith: field)
        wait(for: [isTyped], timeout: 10)
        field.typeText("\n")  // the Go key
        let error = app.staticTexts["No answer from that server. Check the address and the port."]
        XCTAssertTrue(error.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Add server"].exists)
        XCTAssertEqual(field.value as? String, "localhost")
        app.terminate()
        try launch(servers: nil)
        XCTAssertTrue(app.staticTexts["Join a server"].waitForExistence(timeout: 10))
        XCTAssertTrue(portIsFree())
    }

    private func type(_ text: String, into label: String) {
        let field = app.descendants(matching: .any)[label]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
    }

    private func expectCard(_ label: String, line: UInt = #line) {
        XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 30), "\(label) is not shown", line: line)
    }

    private func waitForPacketRequests(_ count: Int, line: UInt = #line) {
        let deadline = Date.now.addingTimeInterval(10)
        while (standIns?.packets.tagsOfRequests.count ?? 0) < count, Date.now < deadline { usleep(100_000) }
        XCTAssertEqual(standIns?.packets.tagsOfRequests.count, count, line: line)
    }

    private func waitForPort(free: Bool, line: UInt = #line) {
        let deadline = Date.now.addingTimeInterval(10)
        while portIsFree() != free, Date.now < deadline { usleep(100_000) }
        XCTAssertEqual(portIsFree(), free, line: line)
    }

    private func portIsFree() -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(7551).bigEndian
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}
