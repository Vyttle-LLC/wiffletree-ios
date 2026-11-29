import Foundation
import WiffletreeKit

enum TerminalWords {
    /// How long the host keeps a session that is away.
    static let awayMinutes = 10
    static let mayStillRun = "A program that detached itself or ran under sudo may still be running."
    static let keepsRunning = "A session you left open keeps running for up to \(awayMinutes) minutes."
}

/// How a terminal ended, in words.
struct TerminalEndingWords: Equatable {
    let title: String
    let detail: String
    let systemImage: String
    /// What the person can do from here, if anything.
    let next: String?

    init(_ ending: TerminalSession.Ending, hostName: String, at time: Date) {
        let left = TerminalWords.mayStillRun
        switch ending {
        case .closed(.exited, let status):
            self.init(
                "Terminal ended", "You typed exit, or the shell ended by itself\(Self.code(status)).",
                "checkmark.circle", "Open a new terminal")
        case .closed(.closed, _):
            self.init("Terminal ended", "You ended it. \(left)", "checkmark.circle", "Open a new terminal")
        case .closed(.stopped, _):
            let clock = time.formatted(date: .omitted, time: .shortened)
            self.init(
                "Terminal stopped",
                "It was stopped at \(clock), on \(hostName) or from another of your devices. The shell was ended. \(left)",
                "stop.circle", "Open a new terminal")
        case .closed(.revoked, _):
            self.init(
                "Terminal ended",
                "Terminal was turned off for this iPhone, or it left the networks \(hostName) allows. The shell was ended. \(left)",
                "nosign", nil)
        case .closed(.awayTooLong, _):
            self.init(
                "Terminal ended", "You were away more than \(TerminalWords.awayMinutes) minutes, so the shell was ended. \(left)",
                "clock", "Open a new terminal")
        case .closed(.hostQuit, _):
            self.init(
                "Terminal ended", "Wiffletree’s host on \(hostName) stopped or restarted. \(left)",
                "desktopcomputer", "Open a new terminal")
        case .closed(.takenOver, _):
            self.init(
                "Terminal moved", "Another connection from this iPhone took it over. The shell is still running.",
                "arrow.triangle.2.circlepath", "Open it here")
        case .closed(.unknown, _):
            self.init("Terminal ended", "The terminal ended.", "stop.circle", "Open a new terminal")
        case .connectionStopped(let error):
            self.init("Disconnected", "\(error.localizedDescription) \(TerminalWords.keepsRunning)", "wifi.slash", "Try again")
        }
    }

    private init(_ title: String, _ detail: String, _ systemImage: String, _ next: String?) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.next = next
    }

    private static func code(_ status: Int?) -> String {
        guard let status, status != 0 else { return "" }
        return ", with exit code \(status)"
    }
}
