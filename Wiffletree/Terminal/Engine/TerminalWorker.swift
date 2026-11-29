import Foundation
import GhosttyTerminal
import Synchronization

/// Owns one terminal's engine: makes every call on it, one at a time and off the main thread, and
/// publishes the latest finished copy of the screen. Nothing that asks something of it waits for
/// it. One that does not come back is abandoned, with whatever it was doing.
final class TerminalWorker: Sendable {
    enum Event: Sendable, Equatable {
        /// A frame waits to be taken.
        case frame
        /// What a request asked in an era led to.
        case outcome(TerminalOutcome, era: Int)
        /// What the engine answers to having been resized.
        case answer(Data)
        /// The engine failed, so nothing more will come.
        case failed
    }

    typealias MakeEngine = @Sendable (Terminal.Size) async throws -> any TerminalEngine

    private struct Feed {
        var rest: Data
        var answers = Data()
        let done: CheckedContinuation<Data, Never>
    }

    private struct State {
        var requests: [(request: TerminalRequest, era: Int)] = []
        var size: Terminal.Size?
        var feed: Feed?
        var frame: TerminalFrame?
        var isFrameTaken = true
        var wantsFrame = true
        var framedAt = ContinuousClock.now - .seconds(1)
        /// Counts finished calls, to tell a slow engine from one that does not answer.
        var finished = 0
        var isCalling = false
        var isOver = false
    }

    private enum Step {
        case resize(Terminal.Size)
        case apply(TerminalRequest, era: Int)
        case frame
        case feed(Data)
    }

    let events: AsyncStream<Event>
    private let sink: AsyncStream<Event>.Continuation
    private let wakes: AsyncStream<Void>
    private let wake: AsyncStream<Void>.Continuation
    private let state = Mutex(State())

    /// More than a person types or scrolls while an engine is busy.
    static let requestLimit = 256
    /// Between frames while output is still coming.
    private static let frameInterval = Duration.milliseconds(16)

    init(size: Terminal.Size, make: @escaping MakeEngine) {
        (events, sink) = AsyncStream.makeStream()
        (wakes, wake) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        Task.detached { [self] in await run(size, make) }
    }

    // MARK: - Asked of it

    /// Applies output, and returns the engine's answers once it is applied or was given up.
    func feed(_ output: Data) async -> Data {
        guard !output.isEmpty else { return Data() }
        return await withCheckedContinuation { continuation in
            let isOver = state.withLock { state in
                if !state.isOver { state.feed = Feed(rest: output, done: continuation) }
                return state.isOver
            }
            if isOver { continuation.resume(returning: Data()) } else { wake.yield() }
        }
    }

    /// False, taking nothing, when too much waits already.
    func ask(_ request: TerminalRequest, era: Int) -> Bool {
        let isTaken = state.withLock { state in
            guard !state.isOver else { return false }
            switch (request, state.requests.last?.request) {
            // These come faster than an engine needs to hear of them.
            case (.scroll(let rows, let x, let y), .scroll(let waiting, _, _)) where state.requests.last?.era == era:
                state.requests[state.requests.count - 1].request = .scroll(rows + waiting, x: x, y: y)
            case (.extendSelection, .extendSelection):
                state.requests[state.requests.count - 1].request = request
            default:
                guard state.requests.count < Self.requestLimit else { return false }
                state.requests.append((request, era))
            }
            return true
        }
        wake.yield()
        return isTaken
    }

    /// Lets go of what was asked and not begun: whoever comes back did not ask it.
    func forgetRequests() {
        state.withLock { $0.requests = [] }
    }

    func resize(to size: Terminal.Size) {
        state.withLock { $0.size = size }
        wake.yield()
    }

    /// The frame published last, once.
    func takeFrame() -> TerminalFrame? {
        let frame = state.withLock { state in
            state.isFrameTaken = true
            defer { state.frame = nil }
            return state.frame
        }
        wake.yield()
        return frame
    }

    /// Whether a call is under way, and how many have finished.
    var progress: (isCalling: Bool, finished: Int) { state.withLock { ($0.isCalling, $0.finished) } }

    /// Lets go of the engine, whether or not it ever comes back. Nothing more is published.
    func abandon() {
        let feed = state.withLock { state in
            state.isOver = true
            state.requests = []
            state.frame = nil
            defer { state.feed = nil }
            return state.feed
        }
        feed?.done.resume(returning: Data())
        sink.finish()
        wake.finish()
    }

    // MARK: - The worker

    private func run(_ size: Terminal.Size, _ make: MakeEngine) async {
        do {
            state.withLock { $0.isCalling = true }
            let engine = try await make(size)
            called()
            repeat {
                while let step = next() {
                    try await take(step, on: engine)
                    called()
                }
                var iterator = wakes.makeAsyncIterator()
                guard await iterator.next() != nil else { return }
            } while true
        } catch {
            called()
            sink.yield(.failed)
            abandon()
        }
    }

    private func called() {
        state.withLock { state in
            state.isCalling = false
            state.finished += 1
        }
    }

    /// A person's typing goes before output, so that a flood of it can be interrupted.
    private func next() -> Step? {
        state.withLock { state in
            guard !state.isOver else { return nil }
            var step: Step?
            if let size = state.size {
                state.size = nil
                step = .resize(size)
            } else if !state.requests.isEmpty {
                let (request, era) = state.requests.removeFirst()
                step = .apply(request, era: era)
            } else if state.wantsFrame, state.isFrameTaken,
                      state.feed == nil || ContinuousClock.now - state.framedAt >= Self.frameInterval {
                state.wantsFrame = false
                step = .frame
            } else if let feed = state.feed {
                step = .feed(feed.rest)
            }
            state.isCalling = step != nil
            return step
        }
    }

    private func take(_ step: Step, on engine: any TerminalEngine) async throws {
        switch step {
        case .resize(let size):
            let answer = try await engine.resize(size)
            state.withLock { $0.wantsFrame = true }
            if !answer.isEmpty { sink.yield(.answer(answer)) }
        case .apply(let request, let era):
            let outcome = try await engine.apply(request)
            state.withLock { $0.wantsFrame = true }
            if outcome != .nothing { sink.yield(.outcome(outcome, era: era)) }
        case .frame:
            let frame = try await engine.frame()
            let isPublished = state.withLock { state in
                state.framedAt = .now
                guard !state.isOver else { return false }
                state.frame = frame
                state.isFrameTaken = false
                return true
            }
            if isPublished { sink.yield(.frame) }
        case .feed(let output):
            let (consumed, replies) = try await engine.feed(output)
            let done = state.withLock { state -> Feed? in
                guard var feed = state.feed else { return nil }
                state.wantsFrame = true
                feed.rest = Data(feed.rest.dropFirst(consumed))
                // As the engine bounds one call's: a program that asks for more loses the later ones.
                if feed.answers.count + replies.count <= Limits.replyBytes { feed.answers += replies }
                state.feed = feed.rest.isEmpty ? nil : feed
                return feed.rest.isEmpty ? feed : nil
            }
            done?.done.resume(returning: done?.answers ?? Data())
        }
    }
}

/// Holds nothing typed or shown in what a log or a dump prints.
extension TerminalWorker: CustomStringConvertible, CustomReflectable {
    var description: String { "TerminalWorker" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

extension TerminalWorker.Event: CustomStringConvertible, CustomReflectable {
    var description: String { "TerminalWorker.Event" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
