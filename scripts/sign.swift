// Signs with a base64 Ed25519 key read from standard input.
//   sign.swift update FILE     prints the signature Sparkle checks
//   sign.swift license ID      prints a license key
import CryptoKit
import Foundation
let line = readLine() ?? ""
let signer = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: line) ?? Data())
func urlSafe(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
let arguments = CommandLine.arguments
switch arguments[1] {
case "update":
    print(try signer.signature(for: Data(contentsOf: URL(fileURLWithPath: arguments[2]))).base64EncodedString())
case "license":
    let payload = Data("tabmux:\(arguments[2])".utf8)
    print(try urlSafe(payload) + "." + urlSafe(signer.signature(for: payload)))
default: exit(1)
}
