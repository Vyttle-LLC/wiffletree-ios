import Foundation
import GhosttyTerminal
import Observation
import WiffletreeKit

/// A shell's screen, kept with its session: what its worker published last, and whether the engine
/// behind it still answers. Only finished frames come here, so nothing on the main thread waits.
@MainActor
@Observable
final class EngineSurface: TerminalSurface {
    /// The engine does not answer, or failed: only a new one helps.
    private(set) var isStalled = false
    private(set) var columns = 0
    private(set) var rows = 0
    private(set) var hasSelection = false

    /// Drawn from, whole, by a view that has just come.
    @ObservationIgnored private(set) var frame: TerminalFrame?
    /// Told of each frame, which says what of it changed.
    @ObservationIgnored var onFrame: ((TerminalFrame) -> Void)?
    @ObservationIgnored var onOutcome: ((TerminalOutcome, _ era: Int) async -> Void)?
    @ObservationIgnored var onAnswer: ((Data) async -> Void)?

    @ObservationIgnored private let worker: TerminalWorker
    @ObservationIgnored private var hasFailed = false
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var stuckTicks = 0

    /// How often `tick` comes while the screen shows.
    static let tick = Duration.milliseconds(250)
    /// Ticks, not a clock: an app that iOS suspended in the middle of a call is not an engine that
    /// does not answer.
    private static let stuckAfter = 8

    init(make: @escaping TerminalWorker.MakeEngine = { try await GhosttyEngine(size: $0) }) {
        worker = TerminalWorker(size: Terminal.Size(columns: 80, rows: 24, cellWidth: 8, cellHeight: 16), make: make)
        let events = worker.events
        Task { [weak self] in
            for await event in events { await self?.apply(event) }
        }
    }

    isolated deinit {
        worker.abandon()
    }

    func feed(_ output: TerminalOutput) async -> Data {
        await worker.feed(output.data)
    }

    /// Ends a sequence the lost output may have cut, so that what comes is not taken for its rest.
    func outputWasLost() async {
        _ = await worker.feed(Data([0x18]))
    }

    func ask(_ request: TerminalRequest, era: Int) -> Bool {
        worker.ask(request, era: era)
    }

    func forgetRequests() {
        worker.forgetRequests()
    }

    func resize(to size: Terminal.Size) {
        worker.resize(to: size)
    }

    func abandon() {
        worker.abandon()
        onFrame = nil
        onOutcome = nil
        onAnswer = nil
    }

    /// Time passed while the screen shows: an engine whose one call takes 2 s does not answer.
    func tick() {
        let (isCalling, finished) = worker.progress
        stuckTicks = isCalling && finished == seen ? stuckTicks + 1 : 0
        seen = finished
        let stalled = hasFailed || stuckTicks >= Self.stuckAfter
        if stalled != isStalled { isStalled = stalled }
    }

    private func apply(_ event: TerminalWorker.Event) async {
        switch event {
        case .frame:
            guard let frame = worker.takeFrame() else { return }
            self.frame = frame
            if columns != frame.size.columns { columns = frame.size.columns }
            if rows != frame.size.rows { rows = frame.size.rows }
            let selected = frame.screen.rows.contains { $0.selected != nil }
            if hasSelection != selected { hasSelection = selected }
            onFrame?(frame)
        case .outcome(let outcome, let era): await onOutcome?(outcome, era)
        case .answer(let bytes): await onAnswer?(bytes)
        case .failed:
            hasFailed = true
            isStalled = true
        }
    }
}

/// Holds nothing typed or shown in what a log or a dump prints.
extension EngineSurface: @MainActor CustomStringConvertible, @MainActor CustomReflectable {
    var description: String { "EngineSurface" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
