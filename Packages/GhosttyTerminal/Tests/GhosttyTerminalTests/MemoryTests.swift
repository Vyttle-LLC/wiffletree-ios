import Darwin
import Foundation
import Testing

@testable import GhosttyTerminal

extension Tests.MemoryTests {
    @Test(arguments: [
        "\u{1b}_Gf=24,a=t;", "\u{1b}_25a1;r;", "\u{1b}_X", "\u{1b}Pq", "\u{1b}P+q", "\u{1b}]2;",
    ])
    func unfinishedSequencesAreNotKept(start: String) async throws {
        let terminal = try await make(start, size: phone)
        let piece = Data(repeating: UInt8(ascii: "A"), count: 1 << 20)
        let before = footprint()
        for _ in 0..<60 {
            try await terminal.run(piece)
        }
        #expect(footprint() - before < 16 << 20)
    }

    /// The kinds of OSC sequence the engine keeps in allocated memory.
    private static let allocatedKinds = [52, 66, 72, 99, 5522, 7501]

    @Test(arguments: allocatedKinds)
    func anOSCInAllocatedMemoryIsBoundedAndReplaced(kind: Int) async throws {
        let terminal = try await make("\u{1b}]\(kind);", size: phone)
        let piece = Data(repeating: UInt8(ascii: "A"), count: 1 << 20)
        let before = heap()
        var most = 0
        // Twice, because the second must replace the first.
        for _ in 0..<2 {
            for _ in 0..<64 {
                try await terminal.run(piece)
                most = max(most, heap() - before)
            }
            try await terminal.run("\u{1b}\\\u{1b}]\(kind);")
        }
        #expect(most > 1 << 20, "this kind is kept, so there is a bound to check")
        #expect(most <= 10 << 20)
        // The engine frees the last when the next starts.
        #expect(heap() - before < 1 << 20)
    }

    @Test func noOtherOSCIsInAllocatedMemory() async throws {
        let piece = Data(repeating: UInt8(ascii: "A"), count: 32 << 10)
        var kinds: [Int] = []
        for kind in 0..<10_000 {
            let terminal = try await make("\u{1b}]\(kind);", size: phone)
            let before = heap()
            try await terminal.run(piece)
            if heap() - before > piece.count / 2 { kinds.append(kind) }
        }
        #expect(kinds == Self.allocatedKinds)
    }
}

/// The memory the system charges this process with.
private func footprint() -> Int {
    var info = task_vm_info_data_t()
    let words = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(words)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: words) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS)
    return Int(info.phys_footprint)
}

/// What is allocated now. Unlike the footprint, it counts memory that is used again.
private func heap() -> Int {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return statistics.size_in_use
}
