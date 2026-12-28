import XCTest

/// Shows every state of the canvas without the engine, keeps a screenshot, and checks accessibility.
/// It uses the simulator's light or dark setting. SCREENSHOT_DIR (TEST_RUNNER_SCREENSHOT_DIR for xcodebuild) also writes the pictures there.
@MainActor
final class ScreenTests: XCTestCase {
    private struct Canvas {
        let name: String
        let preview: String
        let shows: String
    }

    // The canvas's sample servers. They are only here, not in the app.
    private static let names = [
        "Blocky Bay", "Weekend SMP", "Family server", "Build club", "Skyblock with a very long name", "Old survival",
        "Creative plots", "School friends", "Anarchy test", "Mini games",
    ]

    /// The first servers of the canvas, one for each state.
    private static func preview(status: String = "running", _ states: String..., screen: String? = nil) -> String {
        let servers = states.indices.map {
            #"{"id":"\#($0)","name":"\#(names[$0])","host":"play.example.com","port":\#(19132 + $0)}"#
        }
        let reported = states.enumerated().map { #"{"id":"\#($0.offset)","state":"\#($0.element)"}"# }
        return #"{"servers":[\#(servers.joined(separator: ","))],"report":{"status":"\#(status)","announced":false,"#
            + #""servers":[\#(reported.joined(separator: ","))]}\#(screen.map { #","screen":"\#($0)""# } ?? "")}"#
    }

    private static func form(_ screen: String, _ address: String) -> String {
        #"{"servers":[],"report":{"status":"stopped","announced":false,"servers":[]},"screen":"\#(screen)","typedAddress":"\#(address)"}"#
    }

    private static let canvas = [
        Canvas(name: "01-add", preview: form("add", ""), shows: "Both are on the server’s site or Discord."),
        Canvas(
            name: "02-long-address", preview: form("add", "bedrock.sunnyvalleysurvival.example.net"),
            shows: "Both are on the server’s site or Discord."),
        Canvas(
            name: "03-on-the-console", preview: preview("ready", screen: "nextstep"),
            shows: "Ready to play"
        ),
        Canvas(name: "04-servers", preview: preview("ready", "ready", "ready"), shows: "Blocky Bay, Ready"),
        Canvas(
            name: "06-several-servers",
            preview: preview("ready", "ready", "ready", "ready", "ready", "ready", "ready", "ready", "ready", "ready"),
            shows: "Skyblock with a very long name, Ready"),
        Canvas(name: "07-joining", preview: preview("joining"), shows: "Blocky Bay, Joining"),
        Canvas(name: "08-edit", preview: preview("ready", screen: "edit"), shows: "Edit server"),
        Canvas(
            name: "09-remove", preview: preview("ready", screen: "remove"), shows: "It stops showing on the console."),
        Canvas(
            name: "10-help", preview: preview("ready", screen: "help"), shows: consolePicture("Blocky Bay")),
        Canvas(name: "11-no-wifi", preview: preview(status: "no-wifi", "ready"), shows: "No Wi-Fi"),
        Canvas(
            name: "12-local-network-off", preview: preview(status: "local-network-off", "ready"),
            shows: "Local Network is off"),
        Canvas(name: "13-not-answering", preview: preview("ready", "down"), shows: "Weekend SMP, Not answering"),
        Canvas(
            name: "14-wrong-address", preview: form("adderror", "pley.example.com"),
            shows: "No answer from that server. Check the address and the port."),
        // Not on the canvas:
        Canvas(name: "15-cant-connect", preview: preview("not-forwarded", "ready"), shows: "Blocky Bay, Can’t connect"),
        Canvas(
            name: "16-cant-add", preview: form("addnotforwarded", "play.example.com"),
            shows: "Servers can't be added right now. Try again later."),
        Canvas(name: "17-help-without-a-server", preview: form("help", ""), shows: consolePicture("your server")),
    ]

    /// What VoiceOver says for the picture of the Worlds tab.
    private static func consolePicture(_ server: String) -> String {
        "Minecraft on the console. The Worlds tab is open, and \(server) is at the top with a blue LAN world label."
    }

    override func setUp() async throws { continueAfterFailure = true }

    func testEveryState() throws {
        let folder = UITraitCollection.current.userInterfaceStyle == .dark ? "dark" : "light"
        for canvas in Self.canvas {
            let app = launch(canvas)
            keep(canvas.name, folder: folder)
            try audit(app, canvas.name)
            if canvas.name == "10-help" {
                for link in ["Privacy", "Terms", "MCBI website"] {
                    XCTAssertTrue(webLink(link, in: app).isHittable, link)
                }
                app.buttons["Licenses"].tap()
                XCTAssertTrue(app.navigationBars["Licenses"].waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    /// iOS 18 says that a link is a button, and iOS 27 says that it is a link. iOS 26 is not measured.
    private func webLink(_ label: String, in app: XCUIApplication) -> XCUIElement {
        if #available(iOS 26, *) { return app.links[label] }
        return app.buttons[label]
    }

    /// The box grows with the address, and the port stays as it is.
    func testALongAddressIsShownWhole() {
        let canvases = ["16-cant-add", "02-long-address"].compactMap { name in Self.canvas.first { $0.name == name } }
        let forms = canvases.map { canvas in
            let app = launch(canvas)
            defer { app.terminate() }
            return ["Server address", "Port"].map { app.descendants(matching: .any)[$0].frame }
        }
        XCTAssertGreaterThan(forms[1][0].height, forms[0][0].height)
        XCTAssertEqual(forms[1][0].minY, forms[0][0].minY)
        XCTAssertEqual(forms[1][1], forms[0][1])
    }

    /// Everything can still be reached at the largest text size.
    func testLargestText() throws {
        for canvas in Self.canvas {
            let app = launch(
                canvas, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
            keep(canvas.name, folder: "largest-text")
            try audit(app, canvas.name)
            switch canvas.name {
            case "10-help":
                for words in ["Use the same Wi-Fi, not guest", "Leave Worlds and come back", "Restart Minecraft"] {
                    scroll(app, to: app.staticTexts[words])
                }
                keep("10-help-not-there", folder: "largest-text")
                scroll(
                    app,
                    to: app.staticTexts[
                        "Not an official Minecraft product. Not approved by or associated with Mojang or Microsoft."])
            case "06-several-servers": scroll(app, to: app.buttons["Mini games, Ready"])
            case "08-edit": scroll(app, to: app.buttons["Remove server"])
            case "03-on-the-console": scroll(app, to: app.buttons["Done"])
            case "16-cant-add":
                app.swipeUp()
                try checkContrastOfWholeButton(app)
            default: break
            }
            app.terminate()
        }
    }

    private func scroll(_ app: XCUIApplication, to element: XCUIElement, line: UInt = #line) {
        for _ in 1...12 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "can't be reached", line: line)
    }

    private func isCutOff(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        element.frame.maxY > app.frame.maxY
    }

    /// The rest of the screen was checked before it was scrolled.
    private func checkContrastOfWholeButton(_ app: XCUIApplication) throws {
        XCTAssertFalse(isCutOff(app.buttons["Add server"], in: app))
        try app.performAccessibilityAudit(for: .contrast) { $0.element?.label != "Add server" }
    }

    private func audit(_ app: XCUIApplication, _ name: String) throws {
        try app.performAccessibilityAudit(for: [
            .contrast, .hitRegion, .elementDetection, .sufficientElementDescription, .trait,
        ]) { issue in
            print(
                "AUDIT \(name) | \(issue.compactDescription) | \(issue.element?.label ?? "-") | \(issue.element?.frame ?? .zero)"
            )
            // The contrast is 5.36 in light and 9.31 in dark, measured in screenshots, and 4.5 is enough. Apple's check
            // is wrong while the screen's edge cuts the letters off. testLargestText checks the whole button.
            if name == "16-cant-add", issue.auditType == .contrast, let button = issue.element,
                button.label == "Add server", self.isCutOff(button, in: app)
            {
                return true
            }
            // Hidden on purpose: the labels above the fields, because each field says its label, and the page
            // behind a sheet or dialog.
            return issue.auditType == .elementDetection
                && (app.textFields.firstMatch.exists
                    || ["03-on-the-console", "09-remove", "10-help", "17-help-without-a-server"].contains(name))
        }
    }

    private func launch(_ canvas: Canvas, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MCBI_PREVIEW"] = canvas.preview
        app.launchArguments = arguments
        app.launch()
        let expected = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", canvas.shows))
            .firstMatch
        XCTAssertTrue(expected.waitForExistence(timeout: 10), "\(canvas.name) does not show \(canvas.shows)")
        return app
    }

    private func keep(_ name: String, folder: String) {
        let picture = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = "\(folder)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            let url = URL(filePath: directory).appending(path: folder)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            XCTAssertNoThrow(try picture.pngRepresentation.write(to: url.appending(path: "\(name).png")))
        }
    }
}
