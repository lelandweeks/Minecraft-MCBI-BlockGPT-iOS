import CryptoKit
import Foundation
import Synchronization
import XCTest

/// The packet file that the stand-in forwarder serves, and how the app asked for it.
final class PacketFileStandIn: Sendable {
    /// The built-in file with a revision that no earlier test has used.
    let content: String
    let tag: String
    private let askedWith = Mutex<[String]>([])

    init() throws {
        let url = try XCTUnwrap(
            Bundle(for: PacketFileStandIn.self).url(forResource: "packets", withExtension: "json"))
        let revision = Int(Date.now.timeIntervalSince1970 * 1000)
        let content = try String(contentsOf: url, encoding: .utf8)
            .replacing(/"revision": \d+/, with: #""revision": \#(revision)"#)
        self.content = content
        let hash = SHA256.hash(data: Data(content.utf8))
        tag = "\"" + hash.map { String(format: "%02x", $0) }.joined() + "\""
    }

    /// The tag that each request named so far, which is that of the file the app has.
    var tagsOfRequests: [String] { askedWith.withLock { $0 } }

    func isKnown(in request: String) -> Bool {
        let name = "If-None-Match: "
        let line = request.components(separatedBy: "\r\n").first { $0.hasPrefix(name) } ?? name
        let known = String(line.dropFirst(name.count))
        askedWith.withLock { $0.append(known) }
        return known == tag
    }
}
