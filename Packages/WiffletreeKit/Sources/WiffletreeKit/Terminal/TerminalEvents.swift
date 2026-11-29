import Synchronization

/// A session's events, each given once. Unlike an `AsyncStream` they outlast their reader: when
/// the task that reads them is cancelled, the next reader goes on with the next event.
///
/// One reader at a time. A new one takes over, and the one before it finds the events finished.
public struct TerminalEvents: AsyncSequence, Sendable {
    public typealias Element = TerminalSession.Event

    private let queue = Queue()

    public func makeAsyncIterator() -> Iterator {
        Iterator(queue: queue, reader: queue.newReader())
    }

    func yield(_ event: Element) {
        queue.yield(event)
    }

    /// Output not yet read that begins below `end` is a replay by the time it is.
    func markReplay(below end: UInt64) {
        queue.markReplay(below: end)
    }

    /// Lets go of the output not yet read.
    func dropOutput() {
        queue.dropOutput()
    }

    /// No more events; those not yet read still are.
    func finish() {
        queue.finish()
    }

    public struct Iterator: AsyncIteratorProtocol, Sendable {
        fileprivate let queue: Queue
        fileprivate let reader: Int

        public mutating func next() async -> Element? {
            await queue.next(reader)
        }
    }

    fileprivate final class Queue: Sendable {
        private struct State {
            var events: [Element] = []
            var isFinished = false
            /// The latest reader, the only one given events.
            var reader = 0
            var waiter: CheckedContinuation<Element?, Never>?
        }

        private let state = Mutex(State())

        func newReader() -> Int {
            let (reader, replaced) = state.withLock { state in
                state.reader += 1
                defer { state.waiter = nil }
                return (state.reader, state.waiter)
            }
            replaced?.resume(returning: nil)
            return reader
        }

        func yield(_ event: Element) {
            let waiter = state.withLock { state -> CheckedContinuation<Element?, Never>? in
                guard let waiter = state.waiter else {
                    state.events.append(event)
                    return nil
                }
                state.waiter = nil
                return waiter
            }
            waiter?.resume(returning: event)
        }

        func markReplay(below end: UInt64) {
            state.withLock { state in
                for (index, event) in state.events.enumerated() {
                    guard case .output(var output) = event, output.offset < end else { continue }
                    output.isReplay = true
                    state.events[index] = .output(output)
                }
            }
        }

        func dropOutput() {
            state.withLock { state in
                state.events.removeAll { if case .output = $0 { true } else { false } }
            }
        }

        func finish() {
            let waiter = state.withLock { state in
                state.isFinished = true
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume(returning: nil)
        }

        func next(_ reader: Int) async -> Element? {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let ready: Element?? = state.withLock { state in
                        // Checked under the lock `cancel` takes, so a cancelled reader takes nothing.
                        guard state.reader == reader, !Task.isCancelled else { return .some(nil) }
                        if !state.events.isEmpty { return state.events.removeFirst() }
                        if state.isFinished { return .some(nil) }
                        state.waiter = continuation
                        return nil
                    }
                    if let ready { continuation.resume(returning: ready) }
                }
            } onCancel: {
                cancel(reader)
            }
        }

        private func cancel(_ reader: Int) {
            let waiter = state.withLock { state -> CheckedContinuation<Element?, Never>? in
                guard state.reader == reader else { return nil }
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume(returning: nil)
        }
    }
}
