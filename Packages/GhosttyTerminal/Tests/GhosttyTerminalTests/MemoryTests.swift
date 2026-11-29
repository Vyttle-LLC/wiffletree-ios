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
