import CryptoKit
import Foundation
import Testing
@testable import WiffletreeKit

/// The host's terminal test vectors. `Fixtures/terminal_vectors.json` is a byte-for-byte copy of
/// `crates/workspace-core/tests/fixtures/terminal_vectors.json` in Vyttle-LLC/wiffletree, copied at
/// d92d54b7a498fee8994550d9fa9aa45ea76271be on its branch for the host's side of the terminal.
/// Its keys are made for the vectors. If the host's change, copy them again; never edit them here.
struct TerminalVectorTests {
    private let vectors = Vectors.load("terminal_vectors")

    private func id(_ name: String) throws -> KeyID {
        try #require(KeyID(hex: vectors["keys", name]))
    }

    @Test func theFixtureIsTheHostsByteForByte() throws {
        let url = try #require(Bundle.module.url(forResource: "terminal_vectors", withExtension: "json"))
        let digest = Data(SHA256.hash(data: try Data(contentsOf: url)))
        #expect(digest.hex == "dffdc59c0f4d8080e5a9e08b8ce37248d54d1fd5bd35442f65c4cd8b31a7295e")
    }

    @Test(arguments: [("host_public", "host_id"), ("device_public", "device_id"), ("terminal_public", "terminal_key_id")])
    func idsComeFromThePublicKeys(key: String, id: String) throws {
        #expect(KeyID(publicKey: try vectors.bytes("keys", key)).hex == vectors["keys", id])
    }

    @Test func theDevicesKeyComesFromItsSecret() throws {
        let key = try DeviceKey(secret: vectors.bytes("keys", "device_secret"))
        #expect(key.publicKey.hex == vectors["keys", "device_public"])
    }

    @Test(arguments: [TerminalSignature.Action.open, .attach])
    func signedMessagesMatch(_ action: TerminalSignature.Action) throws {
        let message = TerminalSignature.message(
            action: action, nonce: try vectors.bytes(action.rawValue, "nonce"), hostID: try id("host_id"),
            deviceID: try id("device_id"), terminalID: vectors[action.rawValue, "terminal_id"]
        )
        #expect(message.hex == vectors[action.rawValue, "message"])
    }

    /// ECDSA signatures are randomized, so the phone's own differs from the recorded one; both
    /// must verify under the terminal key.
    @Test(arguments: [TerminalSignature.Action.open, .attach])
    func signaturesVerify(_ action: TerminalSignature.Action) throws {
        let secret = try P256.Signing.PrivateKey(rawRepresentation: vectors.bytes("keys", "terminal_secret"))
        let key = try P256.Signing.PublicKey(x963Representation: vectors.bytes("keys", "terminal_public"))
        let message = try vectors.bytes(action.rawValue, "message")
        let recorded = try P256.Signing.ECDSASignature(rawRepresentation: vectors.bytes(action.rawValue, "signature"))
        #expect(key.isValidSignature(recorded, for: message))
        #expect(key.isValidSignature(try secret.signature(for: message), for: message))
    }

    @Test func theSetupCodeParsesAndItsProofMatches() throws {
        let code = try TerminalSetupCode(scanned: vectors["setup", "qr"])
        #expect(code.hostID == (try id("host_id")))
        #expect(code.deviceID == (try id("device_id")))
        try code.check(hostID: id("host_id"), deviceID: id("device_id"))
        let key = try vectors.bytes("keys", "terminal_public")
        #expect(TerminalSetupCode.message(publicKey: key, hostID: code.hostID, deviceID: code.deviceID).hex == vectors["setup", "message"])
        #expect(code.proof(publicKey: key).hex == vectors["setup", "proof"])
        // The proof is keyed with the secret the vectors name.
        let secret = SymmetricKey(data: try vectors.bytes("setup", "secret"))
        let proof = Data(HMAC<SHA256>.authenticationCode(for: try vectors.bytes("setup", "message"), using: secret))
        #expect(proof.hex == vectors["setup", "proof"])
    }
}
