// It runs the human's steps as processes, which only a Mac can.
#if os(macOS)
import Foundation
import Testing
import WiffletreeKit

/// Pairs with a real host and lists its projects over the network. `scripts/e2e/host-e2e.sh`
/// starts the host and runs this with the QR code's payload; without it, it is skipped.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WIFFLETREE_E2E_QR"] != nil), .timeLimit(.minutes(1)))
struct EndToEndTests {
    @Test func pairsByQRCodeAndListsProjects() async throws {
        let environment = ProcessInfo.processInfo.environment
        let payload = try QRPayload(scanned: try #require(environment["WIFFLETREE_E2E_QR"]))
        let store = InMemoryPairedHostStore()
        let device = DeviceKey()

        let host = try await HostPairer(store: store).pair(payload, deviceKey: device, deviceName: "WiffletreeKit end-to-end")
        #expect(host.id == payload.hostID)

        let connection = RemoteHostConnection(host: host, deviceKey: device, store: store, appVersion: "e2e")
        defer { connection.close() }
        let snapshot = try await connection.request(SnapshotCommand())
        print("Connected at \(connection.host.addresses[0]); projects: \(snapshot.projects.map(\.name))")
        #expect(snapshot.projects.contains { $0.name == environment["WIFFLETREE_E2E_PROJECT"] })
        _ = try await connection.request(PingCommand())
        connection.close()

        try await runEcho(on: host, as: device, store: store)
    }

    /// Sets Terminal up as a phone and the human at the host would, and runs a command in one.
    private func runEcho(on host: PairedHost, as device: DeviceKey, store: InMemoryPairedHostStore) async throws {
        let signer = SoftwareSigner()
        let code = try human("terminal-code", device.id.hex)
        let terminals = TerminalAccess()
        // After the level is set, which closes the device's connections.
        let connection = RemoteHostConnection(host: host, deviceKey: device, store: store, appVersion: "e2e", terminals: terminals)
        defer { connection.close() }
        #expect(try await terminals.enroll(scanned: code, publicKey: signer.publicKey) == .waiting)
        let key = KeyID(publicKey: signer.publicKey)
        #expect(try await terminals.status().pendingKeyID == key)
        _ = try human("terminal-allow", device.id.hex, key.hex)

        let session = try await terminals.open(signer: signer, size: TerminalSize(cols: 80, rows: 24))
        #expect(signer.messages.count == 1)
        // The answer is not in what is typed, so the shell's own echo of it can't pass for it.
        try await session.send(Data(" echo wt-$((6*7))-e2e\r".utf8))
        var shown = ""
        for await event in session.events {
            guard case .output(let output) = event else { continue }
            shown += String(decoding: output.data, as: UTF8.self)
            await session.drew(upTo: output.end)
            if shown.contains("wt-42-e2e") { break }
        }
        #expect(shown.contains("wt-42-e2e"))
        try await session.close()
        try await terminals.forget()
        #expect(try await !terminals.status().enabled)
    }

    /// A step of `scripts/e2e/host_socket.py`, which the human would do at the host.
    private func human(_ step: String...) throws -> String {
        let environment = ProcessInfo.processInfo.environment
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = try ["python3", "-I"] + ["SOCKET_SCRIPT", "DATA", "CREDENTIAL"].map {
            try #require(environment["WIFFLETREE_E2E_\($0)"])
        } + step
        process.standardOutput = output
        try process.run()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return String(decoding: printed, as: UTF8.self)
    }
}
#endif
