import Foundation
import Network
import Synchronization

/// Counts the connections a web page makes to this device, closing each.
final class LoopbackServer: Sendable {
    let port: UInt16
    private let listener: NWListener
    private let count: CountBox

    private final class CountBox: Sendable {
        let value = Mutex(0)
    }

    init() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let count = CountBox()
        listener.newConnectionHandler = { connection in
            count.value.withLock { $0 += 1 }
            connection.cancel()
        }
        let (ready, isReady) = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { isReady.finish() } }
        listener.start(queue: .global())
        for await _ in ready {}
        self.listener = listener
        self.count = count
        port = listener.port!.rawValue
    }

    var url: String { "http://127.0.0.1:\(port)" }

    var connections: Int { count.value.withLock { $0 } }

    deinit { listener.cancel() }
}
