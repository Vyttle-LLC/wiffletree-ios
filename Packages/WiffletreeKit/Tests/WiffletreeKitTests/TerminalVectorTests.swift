import Testing

/// The host's terminal test vectors go here, read as `PairingVectorTests` reads pairing's.
///
/// They come with the host's side of the terminal protocol: copy its fixture byte for byte to
/// `Fixtures/terminal_vectors.json`, list it in `Package.swift`, note the source commit here, and
/// check `TerminalSignature.message` and `TerminalSetupCode` against each one. Never write values for it by hand.
struct TerminalVectorTests {
    @Test(.disabled("Waiting for the host's fixture"))
    func messagesMatchTheHostsVectors() {}
}
