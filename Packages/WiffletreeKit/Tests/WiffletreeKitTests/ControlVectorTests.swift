import CryptoKit
import Foundation
import Testing
@testable import WiffletreeKit

/// The contract's vectors. `Fixtures/control_vectors.json` is a byte-for-byte copy of
/// `openspec/changes/control-face-id/vectors.json` in Vyttle-LLC/wiffletree, as at pull request #335
/// b8029ed1c251af8c44535cf9766c91266b5c2469. Its keys are made for the vectors. If the host's
/// change, copy them again; never edit them here.
struct ControlVectorTests {
    private let vectors: [String: Any]
    private static let url = Bundle.module.url(forResource: "control_vectors", withExtension: "json")!

    init() throws {
        vectors = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.url)) as! [String: Any]
    }

    private func text(_ path: String...) throws -> String {
        try #require(path.reduce(vectors as Any?) { ($0 as? [String: Any])?[$1] } as? String)
    }

    private func bytes(_ path: String...) throws -> Data {
        let text = try #require(path.reduce(vectors as Any?) { ($0 as? [String: Any])?[$1] } as? String)
        return try #require(Data(hex: text))
    }

    private func id(_ name: String) throws -> KeyID { try #require(KeyID(hex: text("keys", name))) }

    @Test func theFixtureIsTheContractsByteForByte() throws {
        let digest = Data(SHA256.hash(data: try Data(contentsOf: Self.url)))
        #expect(digest.hex == "0339dd362d684c2948cd3fb7ddc97c4338423d0dc42da06e60e9520214a20efe")
    }

    @Test(arguments: ["host", "device", "control", "second_control", "terminal"])
    func keysAndIDsComeFromTheSecrets(_ name: String) throws {
        let key = try DeviceKey(secret: bytes("keys", "\(name)_secret"))
        #expect(key.publicKey == (try bytes("keys", "\(name)_public")))
        #expect(key.id == (try id("\(name)_id")))
    }

    @Test func theSignedMessageMatches() throws {
        let message = ControlSignature.message(nonce: try bytes("check", "nonce"), hostID: try id("host_id"), deviceID: try id("device_id"))
        #expect(message == (try bytes("check", "message")))
        #expect(message.count == 142)
    }

    @Test func bothFormsOfTheSignatureAndAFreshOneVerify() throws {
        let key = try P256.Signing.PrivateKey(rawRepresentation: bytes("keys", "control_secret"))
        let message = ControlSignature.message(nonce: try bytes("check", "nonce"), hostID: try id("host_id"), deviceID: try id("device_id"))
        for name in ["signature", "signature_with_the_other_s"] {
            let recorded = try P256.Signing.ECDSASignature(rawRepresentation: bytes("check", name))
            #expect(key.publicKey.isValidSignature(recorded, for: message), "\(name)")
        }
        #expect(key.publicKey.isValidSignature(try key.signature(for: message), for: message))
    }

    /// Real signatures, over the message beside each, none of which is one of a check.
    @Test func noOtherSignatureChecks() throws {
        let key = try P256.Signing.PublicKey(x963Representation: bytes("keys", "control_public"))
        let message = ControlSignature.message(nonce: try bytes("check", "nonce"), hostID: try id("host_id"), deviceID: try id("device_id"))
        let others = try #require(vectors["signatures_that_must_not_check"] as? [String: [String: String]])
        #expect(others.count == 7)
        for (name, other) in others {
            let signature = try P256.Signing.ECDSASignature(rawRepresentation: #require(Data(hex: other["signature"]!)))
            #expect(!key.isValidSignature(signature, for: message), "\(name)")
            if !name.hasPrefix("signed_by") { #expect(other["message"] != message.hex, "\(name)") }
        }
    }

    /// Terminal's message over the same fields is not this one.
    @Test func noMessageIsTerminals() throws {
        let (nonce, host, device) = (try bytes("check", "nonce"), try id("host_id"), try id("device_id"))
        let terminal = TerminalSignature.message(action: .open, nonce: nonce, hostID: host, deviceID: device)
        #expect(terminal.hex == (try text("signatures_that_must_not_check", "terminal_open_signed_by_the_control_key", "message")))
        #expect(ControlSignature.message(nonce: nonce, hostID: host, deviceID: device) != terminal)
    }

    @Test(arguments: [("control_public", "message", "proof"), ("second_control_public", "second_key_message", "second_key_proof")] as [(String, String, String)])
    func theSetupCodesProofMatches(key: String, message: String, proof: String) throws {
        let code = try ControlSetupCode(scanned: text("setup", "qr"))
        try code.check(hostID: id("host_id"), deviceID: id("device_id"))
        let key = try bytes("keys", key)
        #expect(ControlSetupCode.message(publicKey: key, hostID: code.hostID, deviceID: code.deviceID) == (try bytes("setup", message)))
        #expect(code.proof(publicKey: key) == (try bytes("setup", proof)))
        #expect(code.proof(publicKey: key) != (try bytes("setup", "wrong_proof_under_the_terminal_label")))
    }

    /// Neither side's setup reads the other's code.
    @Test func aTerminalCodeSetsNothingUpAndTheReverse() throws {
        let code = try text("setup", "qr")
        let terminals = code.replacingOccurrences(of: "control_secret", with: "terminal_secret")
        #expect(throws: ControlError.notASetupCode) { try ControlSetupCode(scanned: terminals) }
        #expect(throws: TerminalError.notASetupCode) { try TerminalSetupCode(scanned: code) }
        #expect(try TerminalSetupCode(scanned: terminals).hostID == (try id("host_id")))
    }

    @Test(arguments: ["shown", "typed_the_same"])
    func eachTypedFormIsTheCode(_ form: String) throws {
        let code = try ControlRecoveryCode(typed: text("recovery_code", form))
        #expect(code.bytes.data == (try bytes("recovery_code", "bytes")))
        #expect(code.bytes.data.base64EncodedString() == (try text("recovery_code", "base64")))
    }

    @Test(arguments: ["ones_shown", "ones_typed_with_i", "ones_typed_with_l", "ones_typed_lower"])
    func eachTypedOneIsAOne(_ form: String) throws {
        #expect(try ControlRecoveryCode(typed: text("recovery_code", form)).bytes.data == (try bytes("recovery_code", "ones_bytes")))
    }

    @Test func theEndsOfTheAlphabetAreRead() throws {
        #expect(try ControlRecoveryCode(typed: text("recovery_code", "all_zero_shown")).bytes.data == Data(count: 16))
        #expect(try ControlRecoveryCode(typed: text("recovery_code", "all_ones_shown")).bytes.data == Data(repeating: 255, count: 16))
    }

    @Test(arguments: [
        "refused_25_characters", "refused_26_with_one_dropped_letter", "refused_27_characters", "refused_letter_u",
        "refused_not_ascii", "refused_punctuation"
    ])
    func eachRefusedFormIsRefused(_ form: String) throws {
        let text = try text("recovery_code", form)
        #expect(throws: ControlError.notARecoveryCode) { try ControlRecoveryCode(typed: text) }
    }

    /// The right form with last bits no code has: refused here, as a wrong code is.
    @Test func wrongLastBitsAreAWrongCode() throws {
        let text = try text("recovery_code", "wrong_last_bits")
        #expect(throws: ControlError.wrongRecoveryCode) { try ControlRecoveryCode(typed: text) }
    }

    @Test(arguments: ["", " ", "-", "\n", "0000-0000-0000-0000-0000-0000-0", "0000-0000-0000-0000-0000-0000-000", "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR\n", "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-Yß", "ıMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR"])
    func nothingElseIsARecoveryCode(_ text: String) {
        #expect(throws: ControlError.notARecoveryCode) { try ControlRecoveryCode(typed: text) }
    }
}
