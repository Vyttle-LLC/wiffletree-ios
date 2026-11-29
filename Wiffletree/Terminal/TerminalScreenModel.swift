import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers
import WiffletreeKit

/// The terminal's screen and the shell behind it, which outlives the screen: leaving it keeps the
/// shell until it ends. Nothing typed or shown is kept anywhere but in memory.
@MainActor
@Observable
final class TerminalScreenModel: Identifiable {
    enum State: Equatable {
        case opening
        case askingFaceID
        case attached
        case reattaching
        /// Face ID failed or was cancelled. The words to show.
        case faceIDFailed(String)
        /// The faces changed: Terminal has to be set up again.
        case keyLost
        case networkNotAllowed
        /// The host's words, or this app's where it gave none.
        case refused(String)
        case ended(TerminalEndingWords)
    }

    enum Banner: Equatable {
        case back(minutes: Int)
        case outputLost
        /// The engine was replaced, and what it showed went with it.
        case restarted
    }

    let hostName: String
    private(set) var state = State.opening {
        didSet {
            if oldValue == .attached, state != .attached { leftAttached() }
            onState?(state)
        }
    }
    /// Told at once, for a view that must not show its last drawing when the app comes back.
    @ObservationIgnored var onState: ((State) -> Void)?
    /// Counts the times the screen or the app went away.
    @ObservationIgnored private var visit = 0
    /// It went away, and no one was asked to be let in since.
    @ObservationIgnored private var isShut = false
    private(set) var banner: Banner?
    private(set) var surface: any TerminalSurface
    /// A paste of more than one line, to be asked about before it is typed.
    private(set) var pasteToConfirm: String?
    /// A link that was tapped, to show before it is opened.
    var link: TerminalLink?
    @ObservationIgnored let keys = TerminalTyping()
    /// Counts the times typing was cut off, so nothing typed before one is sent after it.
    @ObservationIgnored private var era = 0
    /// What was printed live last, for an answer that is to no output of its own.
    @ObservationIgnored private var lastLive: TerminalOutput?
    /// Why what was typed last was not taken, to show until typing is taken again.
    private(set) var typingRefused: String?
    private var droppedTyping = false
    private var droppedRestOfPaste = false

    @ObservationIgnored private let host: any TerminalHost
    @ObservationIgnored private let signer: FaceIDSigner
    @ObservationIgnored private let gate: TerminalPromptGate
    @ObservationIgnored private let makeSurface: @MainActor () -> any TerminalSurface
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var shell: (any TerminalShell)?
    @ObservationIgnored private var reader: Task<Void, Never>?
    /// The latest reader, cancelled or not.
    @ObservationIgnored private var lastReader: Task<Void, Never>?
    @ObservationIgnored private var resizer: Task<Void, Never>?
    @ObservationIgnored private var opener: Task<Void, Never>?
    @ObservationIgnored private var size = TerminalSize(cols: 80, rows: 24)
    @ObservationIgnored private var isShown = false
    @ObservationIgnored private var isActive = false
    @ObservationIgnored private var wentAway: Date?
    /// When the app was last active again, and how long it had been away, until that was said.
    @ObservationIgnored private var cameBack: (at: Date, after: TimeInterval)?
    /// How soon after coming back a dropped link is noticed: a later drop is not from the trip away.
    private static let dropNoticedWithin: TimeInterval = 60
    /// A shorter trip away is not worth the place of the strip that names the Mac.
    private static let saidFrom: TimeInterval = 60
    /// Let go for good, such as when Terminal was turned off here: a shell that comes late is not kept.
    @ObservationIgnored private var hasLeft = false
    /// Whether the last signature was refused for want of a screen, so showing again retries.
    @ObservationIgnored private var refusedForNoScreen = false

    init(
        hostName: String,
        host: any TerminalHost,
        signer: FaceIDSigner,
        gate: TerminalPromptGate,
        makeSurface: @escaping @MainActor () -> any TerminalSurface,
        now: @escaping () -> Date = Date.init
    ) {
        self.hostName = hostName
        self.host = host
        self.signer = signer
        self.gate = gate
        self.makeSurface = makeSurface
        self.now = now
        surface = makeSurface()
        keys.ask = { [weak self] in self?.ask($0) }
        connectSurface()
    }

    /// Whether a shell is kept for the next time the screen shows.
    var holdsShell: Bool { shell != nil }
    var isOpening: Bool { opener != nil }

    // MARK: - The screen comes and goes

    /// The screen shows, in an app that is active or not.
    func show(isActive: Bool) {
        isShown = true
        self.isActive = isActive
        // Closed when the screen last went, whether or not the app did.
        updateGate()
        retryIfRefusedForNoScreen()
        cameIn()
        readEvents()
        if shell == nil { open() }
    }

    private func retryIfRefusedForNoScreen() {
        if isShown, isActive, refusedForNoScreen { tryAgain() }
    }

    /// Someone came back: what it showed stays out of sight until the token or Face ID said who.
    /// Until then no event lets them in, since it may have waited unread from before.
    private func cameIn() {
        guard isShown, isActive, isShut else { return }
        let visit = visit
        guard let shell else { return isShut = false }
        Task {
            await shell.attachAnew()
            guard visit == self.visit else { return }
            isShut = false
            // Its event may have been passed over.
            await letIn(to: shell)
        }
    }

    private func shut() {
        visit += 1
        isShut = true
        if state == .attached { state = .reattaching }
    }

    /// Shows the terminal, if whoever is here now was let in.
    private func letIn(to shell: any TerminalShell) async {
        let visit = visit
        guard !isShut, await shell.isLetIn, visit == self.visit, self.shell === shell else { return }
        refusedForNoScreen = false
        state = .attached
        typingRefused = nil
        if let cameBack, cameBack.after >= Self.saidFrom, banner != .outputLost {
            banner = .back(minutes: Int(cameBack.after / 60))
        }
        cameBack = nil
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        updateGate()
        if active, let wentAway {
            cameBack = (now(), now().timeIntervalSince(wentAway))
            self.wentAway = nil
        }
        retryIfRefusedForNoScreen()
        cameIn()
    }

    func appWentToBackground() {
        if state == .attached {
            wentAway = now()
            banner = nil
        }
        gate.close()
        shut()
    }

    /// The screen went away. Its shell stays; no prompt does.
    func hide() {
        isShown = false
        updateGate()
        reader?.cancel()
        reader = nil
        shut()
    }

    /// Lets go of the shell without ending it, such as when the key was deleted.
    func leave() {
        hide()
        hasLeft = true
        // At once for the next screen, and for the session's own list as soon as it can be.
        if let shell { Task { await shell.letGo() } }
        shell = nil
        surface.abandon()
    }

    private func updateGate() {
        if !isShown {
            gate.close()
        } else if isActive {
            gate.open()
        } else {
            gate.pause()
        }
    }

    // MARK: - What the person does

    func tryAgain() {
        refusedForNoScreen = false
        banner = nil
        guard let shell else { return open() }
        state = .reattaching
        Task { await shell.reattach() }
    }

    /// A new terminal after one that ended, with a screen of its own.
    func openAnother() {
        guard shell == nil else { return }
        replaceSurface()
        banner = nil
        open()
    }

    /// Drops an engine that does not answer, for a new one. What it held is not given to the new
    /// one, which it could stop too.
    func restart() {
        replaceSurface()
        leftAttached()
        banner = .restarted
        guard let shell else { return }
        reader?.cancel()
        reader = nil
        let previous = lastReader
        Task {
            await previous?.value
            await shell.startOver()
            if isShown { readEvents() }
        }
    }

    private func replaceSurface() {
        surface.abandon()
        surface = makeSurface()
        connectSurface()
    }

    private func connectSurface() {
        surface.onOutcome = { [weak self] in await self?.led(to: $0, era: $1) }
        surface.onAnswer = { [weak self] bytes in
            guard let self, let lastLive else { return }
            await shell?.answer(bytes, to: lastLive)
        }
    }

    // MARK: - Typing

    /// Asks the engine, or says why not: never while anything but the attached terminal shows.
    func ask(_ request: TerminalRequest) {
        guard state == .attached, shell != nil else {
            typingRefused = TerminalError.notAttached.localizedDescription
            return
        }
        if surface.ask(request, era: era) { return }
        typingRefused = "The terminal isn’t answering. What you typed was not sent."
    }

    /// The person tapped Paste, or pressed its key: the only time the pasteboard is read.
    func pasteFromPasteboard() {
        guard state == .attached, let text = UIPasteboard.general.string else { return }
        paste(text)
    }

    func paste(_ text: String) {
        guard text.utf8.count <= Self.longestPaste else {
            typingRefused = TerminalError.inputFull.localizedDescription
            return
        }
        ask(.paste(text, confirmed: false))
    }

    /// The most that may wait to be sent.
    private static let longestPaste = 1024 * 1024

    func confirmPaste(_ isConfirmed: Bool) {
        guard let text = pasteToConfirm else { return }
        pasteToConfirm = nil
        if isConfirmed { ask(.paste(text, confirmed: true)) }
    }

    private func led(to outcome: TerminalOutcome, era: Int) async {
        // Asked before typing was cut off: whoever is here now may be another.
        guard era == self.era else { return }
        switch outcome {
        case .nothing: break
        case .input(let bytes): await send(bytes)
        case .confirmPaste(let text): pasteToConfirm = text
        case .link(let text): link = TerminalLink(text)
        case .copied(let text):
            // Stays on this iPhone: a copy is for pasting here, not on every device nearby.
            UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: [.localOnly: true])
        }
    }

    private func leftAttached() {
        era += 1
        surface.forgetRequests()
        pasteToConfirm = nil
        link = nil
        lastLive = nil
        keys.letGo()
    }

    /// What was let go at Face ID, in words, until the person dismisses it.
    var inputDropped: [String] {
        (droppedTyping ? ["What you typed while away was not sent"] : []) + (droppedRestOfPaste ? ["Your paste was cut short"] : [])
    }

    func dismissInputDropped() {
        droppedTyping = false
        droppedRestOfPaste = false
    }

    /// Types `bytes`, or says why not: never while anything but the attached terminal shows.
    func send(_ bytes: Data) async {
        do {
            guard state == .attached, let shell else { throw TerminalError.notAttached }
            try await shell.send(bytes)
            typingRefused = nil
        } catch {
            typingRefused = error.localizedDescription
        }
    }

    /// The view's size. A rotation, a keyboard or a pinch changes it many times at once, and the
    /// shell is told of the last.
    func resize(to size: TerminalSize) {
        guard size != self.size else { return }
        self.size = size
        resizer?.cancel()
        resizer = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            await shell?.resize(to: self.size)
        }
    }

    /// Ends the shell. Returns why it could not be ended, in words.
    func end() async -> String? {
        do {
            try await shell?.close()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func dismissBanner() {
        banner = nil
    }

    // MARK: - Opening

    private func open() {
        guard opener == nil, !hasLeft else { return }
        state = .opening
        let begun = visit
        opener = Task {
            defer {
                opener = nil
                // Its prompt went with the screen, which is back.
                retryIfRefusedForNoScreen()
            }
            do {
                let status = try await host.status()
                guard status.networkAllowed else { return state = .networkNotAllowed }
                guard isShown else { return }
                let opened: any TerminalShell
                if let left = status.sessions.max(by: { $0.openedAt < $1.openedAt }) {
                    opened = try host.attachShell(to: left.terminalID, signer: signer, size: size)
                } else {
                    state = .askingFaceID
                    opened = try await host.openShell(signer: signer, size: size)
                }
                // Turned off here meanwhile: no one is left to end the shell that came.
                guard !hasLeft else {
                    try? await opened.close()
                    return
                }
                shell = opened
                // The match was made for whoever was here then.
                if visit != begun {
                    isShut = true
                    cameIn()
                }
                await opened.resize(to: size)
                if isShown { readEvents() }
            } catch {
                state = self.state(for: error)
            }
        }
    }

    private func state(for error: any Error) -> State {
        switch error {
        case TerminalKeyError.lost: return .keyLost
        case TerminalKeyError.noScreen:
            refusedForNoScreen = true
            return .faceIDFailed("Terminal stays closed.")
        case let error as TerminalKeyError: return .faceIDFailed("\(error.localizedDescription) Terminal stays closed.")
        case TerminalError.faceIDNeeded: return .faceIDFailed("\(hostName) didn’t accept this iPhone’s Face ID key. Terminal stays closed.")
        case TerminalError.networkNotAllowed: return .networkNotAllowed
        default: return .refused(error.localizedDescription)
        }
    }

    // MARK: - From the shell

    /// The one task that reads the shell's events, while the screen shows.
    private func readEvents() {
        guard reader == nil, let shell else { return }
        let events = shell.shellEvents
        let previous = lastReader
        let reader = Task { [weak self] in
            // One event at a time, in order: the one before may still be applying its last.
            await previous?.value
            for await event in events {
                await self?.apply(event, of: shell)
            }
        }
        self.reader = reader
        lastReader = reader
    }

    private func apply(_ event: TerminalSession.Event, of shell: any TerminalShell) async {
        switch event {
        case .attached:
            await letIn(to: shell)
        case .reattaching:
            state = .reattaching
            if let cameBack, now().timeIntervalSince(cameBack.at) > Self.dropNoticedWithin { self.cameBack = nil }
        case .askingFaceID:
            state = .askingFaceID
        case .inputDropped(let dropped):
            droppedTyping = droppedTyping || dropped.typed
            droppedRestOfPaste = droppedRestOfPaste || dropped.restOfPaste
        case .output(let output):
            let answers = await surface.feed(output)
            if !output.isReplay {
                if state == .attached { lastLive = output }
                if !answers.isEmpty { await shell.answer(answers, to: output) }
            }
            await shell.drew(upTo: output.end)
        case .lost:
            banner = .outputLost
            await surface.outputWasLost()
        case .paused(.faceIDNeeded):
            paused()
        case .paused(.refused(let words)):
            state = .refused(words)
        case .paused(.networkNotAllowed):
            state = .networkNotAllowed
        case .ended(let ending):
            self.shell = nil
            reader = nil
            refusedForNoScreen = false
            state = .ended(TerminalEndingWords(ending, hostName: hostName, at: now()))
        }
    }

    /// The session says only that Face ID is needed; the signer knows why it was not given.
    private func paused() {
        if let error = gate.lastError {
            state = self.state(for: error)
            gate.lastError = nil
        } else {
            state = .faceIDFailed("Face ID is needed again. Terminal stays closed.")
        }
        retryIfRefusedForNoScreen()
    }
}

/// Holds nothing typed or shown in what a log or a dump prints.
extension TerminalScreenModel: @MainActor CustomStringConvertible, @MainActor CustomReflectable {
    var description: String { "TerminalScreenModel" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
