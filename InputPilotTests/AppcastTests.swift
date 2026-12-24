import CryptoKit
import Foundation
import Testing

/// Since 1.1.0 the app rejects a feed whose signature does not verify, so a
/// stray edit to appcast.xml silently stops updates for every user.
struct AppcastTests {
    @Test
    func thePublishedAppcastIsValidlySigned() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let feed = try Data(contentsOf: repository.appendingPathComponent("appcast.xml"))
        let marker = try #require(feed.range(of: Data("<!-- sparkle-signatures:".utf8), options: .backwards))
        let content = feed[..<marker.lowerBound]
        let block = String(decoding: feed[marker.lowerBound...], as: UTF8.self)

        func field(_ name: String) -> String? {
            block.split(separator: "\n")
                .first { $0.hasPrefix("\(name): ") }
                .map { String($0.dropFirst(name.count + 2)) }
        }

        let signature = try #require(field("edSignature").flatMap { Data(base64Encoded: $0) })
        let length = try #require(field("length").flatMap(Int.init))
        let encodedKey = try #require(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)
        let publicKey = try Curve25519.Signing.PublicKey(
            rawRepresentation: try #require(Data(base64Encoded: encodedKey))
        )

        // Exactly what Sparkle writes. It ignores a block without the closing
        // marker and uses the last of several signatures.
        #expect(block == """
        <!-- sparkle-signatures:
        edSignature: \(signature.base64EncodedString())
        length: \(length)
        -->

        """)
        #expect(content.count == length)
        #expect(publicKey.isValidSignature(signature, for: content))
    }
}
