import Foundation
import Observation

/// One go at setting Terminal up, from its sheet showing until it goes. Ended, it stays ended:
/// whatever was being waited for, nothing more is made, asked, sent or kept.
@MainActor
@Observable
final class TerminalSetupAttempt {
    struct Ended: Error {}

    /// Where its Face ID may be asked: while the sheet shows, in an active app.
    @ObservationIgnored let gate = TerminalPromptGate()
    private(set) var hasEnded = false
    /// Run once if it ends while this is set, such as while a sent enrolment has no answer.
    @ObservationIgnored var onEnd: (@MainActor () -> Void)?

    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        gate.close()
        onEnd?()
        onEnd = nil
    }

    /// Called after each wait.
    func goOn() throws(Ended) {
        if hasEnded { throw Ended() }
    }
}
