import Foundation
import WiffletreeKit

/// A line that says why something was not done, and what a tap does next.
struct FaceIDLine: Equatable {
    enum Action: Equatable {
        case tryFaceID, settings, setUp, send, scan, makeNewKey, tryAgain, askNow
    }

    enum Icon: Equatable {
        case faceID, warning, eye, offline, clock, qr, check
    }

    let title: String
    let text: String
    var action: Action?
    var icon = Icon.faceID

    var actionTitle: String? {
        switch action {
        case .tryFaceID: "Try Face ID"
        case .settings: "Settings"
        case .setUp: "Set up"
        case .send: "Send"
        case .scan: "Scan"
        case .makeNewKey: "Make a new key"
        case .tryAgain: "Try again"
        case .askNow: "Ask now"
        case nil: nil
        }
    }
}

/// What was asked of Face ID, for the words of a line that says it was not done.
enum FaceIDAsk: Equatable {
    /// A message from the composer.
    case message
    /// An Inbox item's answer; `hasWords` when the person wrote some.
    case answer(hasWords: Bool)
    /// An Inbox item's dismissal.
    case dismissal
    /// Forgetting this iPhone's key at the host.
    case forgetting

    var notDone: String {
        switch self {
        case .message: "Not sent"
        case .answer: "Not answered"
        case .dismissal: "Not dismissed"
        case .forgetting: "Not forgotten"
        }
    }

    /// What is kept for a retry, as a sentence; nil when nothing is.
    var kept: String? {
        switch self {
        case .message: "Your message is kept."
        case .answer(let hasWords): hasWords ? "Your words are kept." : nil
        case .dismissal: nil
        case .forgetting: "The key is as it was."
        }
    }
}

extension FaceIDLine {
    /// Why a tapped change was not done, when Face ID or the host's check had a part in it; nil
    /// for any other failure, which keeps its own words. Each of these sent nothing.
    init?(failure error: any Error, ask: FaceIDAsk, host: String) {
        let title = ask.notDone
        func kept(_ text: String) -> String {
            guard let kept = ask.kept else { return text }
            let ended = text.last.map { ".!?".contains($0) } ?? true
            return ended ? "\(text) \(kept)" : "\(text). \(kept)"
        }
        switch error {
        case let error as ControlKeyError:
            switch error {
            case .cancelled, .notMatched: self.init(title: title, text: ask.kept ?? "", action: .tryFaceID)
            case .interrupted: self.init(title: title, text: kept("Face ID was interrupted."), action: .tryFaceID)
            case .faceIDUnavailable:
                self.init(title: title, text: kept("Wiffletree may not use Face ID. Turn it on in iOS Settings."), action: .settings)
            case .lockedOut:
                self.init(
                    title: "Face ID is locked",
                    text: kept("iOS locked it after too many tries. Lock this iPhone, unlock it with your passcode, then come back."),
                    action: .tryFaceID)
            case .lost, .notKept, .unreadable:
                // A forgetting keeps nothing of a key iOS no longer gives: 13f's sentence alone.
                let text = ask == .forgetting ? FaceIDWords.keyLost : kept(FaceIDWords.keyLost)
                self.init(title: "This iPhone's key no longer works", text: text, icon: .warning)
            }
        case is CancellationError:
            self.init(title: title, text: ask.kept ?? "", action: .tryFaceID)
        case let error as ControlError:
            self.init(title: title, text: kept(error.localizedDescription), icon: .warning)
        case ConnectionError.refused(let words, .faceIDNotSetUp):
            self.init(title: title, text: words, action: .setUp, icon: .eye)
        case ConnectionError.refused(let words, .faceIDNeeded):
            self.init(title: title, text: kept(words), action: .tryFaceID)
        default:
            return nil
        }
    }
}

/// The sentences of Face ID for Control that depend on a host or a state.
enum FaceIDWords {
    static let keyLost = "iOS no longer gives it, as when Face ID is reset, a face is added or the passcode is removed."

    /// "29 Nov 2026 at 21:14", in this iPhone's own way of writing it.
    static func dateAndTime(_ milliseconds: Int64) -> String {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
            .formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }

    /// "29 Nov at 14:20", for a note.
    static func noteTime(_ milliseconds: Int64) -> String {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
            .formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    /// The contract's three warnings, word for word.
    static func warning(_ warning: SwitchWarning, host: String) -> String {
        switch warning {
        case .off(let at):
            "Face ID for Control is off on \(host). It was on when this iPhone last asked, \(dateAndTime(at)). If you didn't expect this, look in Remote access on \(host)."
        case .olderOrDifferent(let at):
            "\(host)'s Face ID for Control setting is older than, or different from, the one this iPhone saw, \(dateAndTime(at)). Restoring a backup does this too. If you didn't expect it, look in Remote access on \(host)."
        case .notOffered(let at):
            "\(host) doesn't offer Face ID for Control now. It was on when this iPhone last asked, \(dateAndTime(at)). An older version of Wiffletree does this too."
        }
    }

    /// A key id as the screens show it: its first 8 characters, as two groups.
    static func shortKey(_ key: KeyID) -> String {
        let short = Array(key.hex.prefix(8))
        return "\(String(short.prefix(4)))·\(String(short.suffix(4)))"
    }

    /// When the check of this connection ends, as "in 3 min", or at the next change.
    static func asksAgain(endsIn: Duration?, askedAt: ContinuousClock.Instant, now: ContinuousClock.Instant) -> String {
        guard let endsIn else { return "at the next change" }
        let left = endsIn - (now - askedAt)
        guard left > .zero else { return "at the next change" }
        let minutes = Int((Double(left.components.seconds) / 60).rounded(.up))
        return "in \(max(minutes, 1)) min"
    }
}

/// What a note of Face ID for Control says. Nil for a kind this app does not know.
struct ControlNoteWords: Equatable {
    let title: String
    let detail: String

    init?(_ note: ControlNote, host: String) {
        let device = "\(note.deviceName) (\(note.shortID))"
        switch note.kind {
        case .recovered:
            title = "A recovery code was used for \(device)"
            detail = "It gave that device a new Face ID key. Destroy that code. Not you? Look in Remote access on \(host)."
        case .keyAllowed:
            title = "Face ID for Control was allowed on \(device)"
            detail = "It was allowed on \(host). Not you? Forget its key there, in Remote access."
        case .exempted:
            title = "\(device) was set to Not required"
            detail = "While that is so, it needs no Face ID for Control. Not you? Look in Remote access on \(host)."
        case .requiredOff:
            title = "Require Face ID for Control was turned off"
            detail = "\(FaceIDWords.noteTime(note.at)). If you didn't expect this, look in Remote access on \(host)."
        case .switchLost:
            title = "Face ID was needed for Control, though no one may have turned it on"
            detail = "From \(FaceIDWords.noteTime(note.at)), because its setting was missing, damaged, didn't fit \(host), or couldn't be read. Remote access on \(host) says what is so now, and turns it off."
        case .notAllowed:
            if note.deviceName.isEmpty, let more = note.more {
                title = "\(more) more entries about Face ID are not allowed"
            } else {
                title = "Something about Face ID for \(device) is not allowed"
            }
            detail = "It is in Wiffletree's store on \(host), and gives nothing. Damage, or that Mac's key made anew, can do this too. Look in Remote access there."
        case .notSaved:
            title = "Taking Face ID for Control away from \(device) was not saved"
            detail = "After Wiffletree restarts it may count again, and an exemption needs no face. Do it again on \(host), or remove the device there."
        case .unknown:
            return nil
        }
    }
}
