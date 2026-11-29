import Foundation
import Testing

@testable import GhosttyTerminal

/// One test at a time, because some measure the whole process's memory, or time.
@Suite(.serialized) enum Tests {
    struct ScreenTests {}
    struct InputTests {}
    struct SelectionTests {}
    struct LinkTests {}
    struct LimitsTests {}
    struct HostileOutputTests {}
    struct MemoryTests {}
    struct NoticesTests {}
}

let size = Terminal.Size(columns: 20, rows: 5, cellWidth: 10, cellHeight: 20)
let phone = Terminal.Size(columns: 80, rows: 24, cellWidth: 8, cellHeight: 16)

func make(_ output: String = "", size: Terminal.Size = size) async throws -> Terminal {
    let terminal = try Terminal(size: size)
    _ = try await terminal.run(output)
    return terminal
}

extension Terminal {
    /// Feeds all of the output, and returns all that was answered.
    @discardableResult
    func run(_ output: Data) throws -> Data {
        var (rest, replies) = (output[...], Data())
        while !rest.isEmpty {
            let fed = try feed(rest)
            replies += fed.replies
            rest = rest.dropFirst(fed.consumed)
        }
        return replies
    }

    @discardableResult
    func run(_ output: String) throws -> Data {
        try run(Data(output.utf8))
    }

    func lines() throws -> [String] {
        try snapshot().rows.map(\.text)
    }

    func resident() throws -> Int {
        try Int(engine.residentBytes())
    }
}

extension Data {
    init(_ text: String) {
        self.init(text.utf8)
    }

    var text: String {
        String(decoding: self, as: UTF8.self)
    }
}

/// The same numbers every run.
struct Repeatable: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }
}
