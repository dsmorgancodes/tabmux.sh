import CryptoKit
import Foundation
import Testing
@testable import TabmuxCore

private func urlSafe(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

private func makeKey(_ text: String, _ signer: Curve25519.Signing.PrivateKey) throws -> String {
    try urlSafe(Data(text.utf8)) + "." + urlSafe(signer.signature(for: Data(text.utf8)))
}

@Test func licenseKeysAreChecked() throws {
    let signer = Curve25519.Signing.PrivateKey()
    let publicKey = signer.publicKey.rawRepresentation.base64EncodedString()
    let key = try makeKey("tabmux:abc", signer)
    #expect(License(key: key, publicKey: publicKey)?.id == "abc")
    // Pasting from an email often adds line breaks.
    #expect(License(key: " \(key.prefix(20))\n\(key.dropFirst(20)) ", publicKey: publicKey)?.key == key)

    let signature = key.split(separator: ".")[1]
    #expect(License(key: urlSafe(Data("tabmux:abd".utf8)) + "." + signature, publicKey: publicKey) == nil)
    #expect(try License(key: makeKey("tabmux:abc", .init()), publicKey: publicKey) == nil)
    #expect(try License(key: makeKey("other:abc", signer), publicKey: publicKey) == nil)
    for junk in ["", ".", "abc", "a.b.c", key + "."] { #expect(License(key: junk, publicKey: publicKey) == nil) }
}

@Test func unlockLinks() {
    #expect(License.key(in: URL(string: "tabmux://unlock?key=ab.c-_")!) == "ab.c-_")
    #expect(License.key(in: URL(string: "tabmux://other?key=a")!) == nil)
    #expect(License.key(in: URL(string: "https://unlock?key=a")!) == nil)
}
