import Foundation
import Synchronization

/// One prompt at a time for the phone, whatever connection or host it is for.
final class PromptTurn: Sendable {
    static let shared = PromptTurn()

    private struct State {
        var isTaken = false
        var waiting: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []
    }

    private let state = Mutex(State())

    /// Does `work` once the prompts before it have ended. Cancelled while it waits, it does nothing.
    func hold<Result: Sendable>(_ work: @Sendable () async throws -> Result) async throws -> Result {
        try await take()
        defer { give() }
        return try await work()
    }

    private func take() async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let ready = state.withLock { state -> Swift.Result<Void, any Error>? in
                    // Under the lock, which a cancellation after this waits for.
                    if Task.isCancelled { return .failure(CancellationError()) }
                    guard state.isTaken else {
                        state.isTaken = true
                        return .success(())
                    }
                    state.waiting.append((id, continuation))
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            let waiter = state.withLock { state in
                state.waiting.firstIndex { $0.id == id }.map { state.waiting.remove(at: $0) }
            }
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    private func give() {
        let next = state.withLock { state -> CheckedContinuation<Void, any Error>? in
            guard !state.waiting.isEmpty else {
                state.isTaken = false
                return nil
            }
            return state.waiting.removeFirst().continuation
        }
        next?.resume()
    }
}
