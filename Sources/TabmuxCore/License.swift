import CryptoKit
import Foundation

/// A license key: "tabmux:<id>" and its signature, each in URL-safe base64, joined by a dot.
/// It is checked on the Mac, so tabmux never has to contact a server to run.
public struct License: Equatable, Sendable {
    public let id: String
    public let key: String

    private static let prefix = "tabmux:"

    /// Nil unless the key was signed by the holder of the matching private key.
    public init?(key: String, publicKey: String) {
        let key = key.components(separatedBy: .whitespacesAndNewlines).joined()
        let parts = key.split(separator: ".", omittingEmptySubsequences: false).map { Data(urlSafeBase64: String($0)) }
        guard parts.count == 2, let payload = parts[0], let signature = parts[1],
              let raw = Data(base64Encoded: publicKey),
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              verifier.isValidSignature(signature, for: payload),
              let text = String(data: payload, encoding: .utf8), text.hasPrefix(Self.prefix)
        else { return nil }
        id = String(text.dropFirst(Self.prefix.count))
        self.key = key
    }

    /// The key in a tabmux://unlock?key=… link.
    public static func key(in url: URL) -> String? {
        guard url.scheme == "tabmux", url.host == "unlock" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "key" }?.value
    }
}

private extension Data {
    init?(urlSafeBase64 text: String) {
        var text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        self.init(base64Encoded: text)
    }
}
