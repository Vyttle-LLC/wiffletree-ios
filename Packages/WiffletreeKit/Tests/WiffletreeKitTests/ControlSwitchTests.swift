import Foundation
import Testing
@testable import WiffletreeKit

/// Section 13's table, as the pure function: what is kept, the answer, the level and `welcome`.
struct SwitchJudgementTests {
    /// A change id of the contract's length.
    private static func id(_ pair: String) -> String { String(repeating: pair, count: 16) }

    private static func record(_ required: Bool, _ number: UInt64, _ change: String?, said: Bool = false) -> SwitchRecord {
        SwitchRecord(required: required, number: number, change: change.map(id), saidNotOffered: said, askedAt: 100)
    }

    private func judge(
        _ kept: SwitchRecord?, _ answer: ControlStatus?, level: AccessLevel = .control, offers: Bool = true
    ) -> (kept: SwitchRecord?, warnings: [SwitchWarning]) {
        SwitchRecord.judged(kept, answer: answer, level: level, offersCheck: offers, at: 200)
    }

    /// One row of the table, for every kind of number and change id.
    struct Row: Sendable, CustomTestStringConvertible {
        let number: (kept: UInt64, now: UInt64)
        let change: (kept: String?, now: String?)
        let isOlderOrDifferent: Bool

        var testDescription: String { "\(number) \(change)" }
    }

    private static let rows: [Row] = [
        Row(number: (7, 7), change: ("aa", "aa"), isOlderOrDifferent: false),
        Row(number: (7, 8), change: ("aa", "bb"), isOlderOrDifferent: false),
        Row(number: (7, 8), change: ("aa", "aa"), isOlderOrDifferent: false),
        Row(number: (7, 70), change: ("aa", "bb"), isOlderOrDifferent: false),
        Row(number: (7, 6), change: ("aa", "bb"), isOlderOrDifferent: true),
        Row(number: (7, 6), change: ("aa", "aa"), isOlderOrDifferent: true),
        // As text each of these two is the other way round.
        Row(number: (9, 10), change: ("aa", "bb"), isOlderOrDifferent: false),
        Row(number: (10, 9), change: ("aa", "bb"), isOlderOrDifferent: true),
        Row(number: (7, 7), change: ("aa", "bb"), isOlderOrDifferent: true),
        Row(number: (7, 7), change: ("aa", nil), isOlderOrDifferent: true),
        Row(number: (7, 7), change: (nil, "aa"), isOlderOrDifferent: true),
        Row(number: (7, 7), change: (nil, nil), isOlderOrDifferent: false),
        Row(number: (7, 0), change: ("aa", nil), isOlderOrDifferent: true),
        Row(number: (0, 7), change: (nil, "aa"), isOlderOrDifferent: false),
        Row(number: (0, 0), change: (nil, nil), isOlderOrDifferent: false),
        // 0 is none, whatever id comes with it.
        Row(number: (0, 0), change: (nil, "aa"), isOlderOrDifferent: false),
        Row(number: (1, 1 << 63), change: ("aa", "bb"), isOlderOrDifferent: false),
        Row(number: (1 << 63, 1), change: ("aa", "bb"), isOlderOrDifferent: true),
        Row(number: (.max, .max), change: ("aa", "aa"), isOlderOrDifferent: false)
    ]

    @Test(arguments: rows, [(true, true), (true, false), (false, true), (false, false)] as [(kept: Bool, now: Bool)])
    func eachRow(_ row: Row, _ required: (kept: Bool, now: Bool)) throws {
        let kept = Self.record(required.kept, row.number.kept, row.change.kept)
        let answer = try controlStatus(required: required.now, number: row.number.now, change: row.change.now)
        let (new, warnings) = judge(kept, answer)
        var expected: [SwitchWarning] = []
        if required.kept, !required.now { expected.append(.off(wasOnAt: 100)) }
        if row.isOlderOrDifferent { expected.append(.olderOrDifferent(seenAt: 100)) }
        #expect(warnings == expected)
        // Each answer takes the record's place, whatever it gave.
        let change = row.number.now == 0 ? nil : row.change.now.map(Self.id)
        #expect(new == SwitchRecord(required: required.now, number: row.number.now, change: change, askedAt: 200))
        // So the same answer again gives nothing.
        let again = judge(new, answer)
        #expect(again.warnings.isEmpty && again.kept == new)
    }

    @Test(arguments: [true, false], [0, 7] as [UInt64])
    func theFirstAnswerGivesNothing(_ required: Bool, _ number: UInt64) throws {
        let (new, warnings) = judge(nil, try controlStatus(required: required, number: number))
        #expect(warnings.isEmpty)
        #expect(new?.required == required)
        #expect(new?.number == number)
    }

    /// The limit it is: off, something done, and today's row put back before the phone asks.
    @Test func offAndBackWithTheSameNumberAndChangeIsNotSeen() throws {
        let kept = Self.record(true, 7, "aa")
        #expect(judge(kept, try controlStatus(required: true, number: 7, change: "aa")).warnings.isEmpty)
    }

    /// Off, then on, with the same number and another id.
    @Test func offAndBackWithAnotherChangeIsDifferent() throws {
        let kept = Self.record(true, 7, "aa")
        #expect(judge(kept, try controlStatus(required: true, number: 7, change: "bb")).warnings == [.olderOrDifferent(seenAt: 100)])
    }

    /// A restored backup: older, and off as it was then.
    @Test func aRestoredBackupGivesBoth() throws {
        let kept = Self.record(true, 7, "aa")
        let (_, warnings) = judge(kept, try controlStatus(required: false, number: 3, change: "cc"))
        #expect(warnings == [.off(wasOnAt: 100), .olderOrDifferent(seenAt: 100)])
    }

    /// Absent is none and 0 is none, on a host that offers the check.
    @Test func aStatusWithoutTheTwoFieldsIsNone() throws {
        let absent = try controlStatus(required: true, number: nil, change: nil)
        #expect(absent.switchNumber == 0 && absent.switchChange == nil)
        #expect(judge(Self.record(true, 0, nil), absent).warnings.isEmpty)
        #expect(judge(Self.record(true, 7, "aa"), absent).warnings == [.olderOrDifferent(seenAt: 100)])
        #expect(judge(judge(nil, absent).kept, try controlStatus(required: true, number: 1)).warnings.isEmpty)
    }

    // MARK: - An error, or no answer

    @Test(arguments: [nil, record(true, 7, "aa"), record(false, 7, "aa"), record(true, 0, nil)] as [SwitchRecord?])
    func noAnswerGivesNothingAndWhatIsKeptStays(_ kept: SwitchRecord?) {
        let (new, warnings) = judge(kept, nil)
        #expect(warnings.isEmpty && new == kept)
    }

    // MARK: - Warning 3

    @Test func aHostThatStoppedOfferingIsSaidOnceUntilItOffersAgain() throws {
        var kept: SwitchRecord? = Self.record(true, 7, "aa")
        for connection in 0..<10 {
            let (new, warnings) = judge(kept, nil, offers: false)
            #expect(warnings == (connection == 0 ? [.notOffered(wasOnAt: 100)] : []))
            // What is kept stays, its time too.
            #expect(new == Self.record(true, 7, "aa", said: true))
            kept = new
        }
        // It offers the check again, though its status fails.
        kept = judge(kept, nil).kept
        #expect(kept == Self.record(true, 7, "aa"))
        #expect(judge(kept, nil, offers: false).warnings == [.notOffered(wasOnAt: 100)])
    }

    @Test func anAnswerLetsItBeSaidAgain() throws {
        let kept = Self.record(true, 7, "aa", said: true)
        let (new, warnings) = judge(kept, try controlStatus())
        #expect(warnings.isEmpty && new?.saidNotOffered == false)
        #expect(judge(new, nil, offers: false).warnings == [.notOffered(wasOnAt: 200)])
    }

    @Test(arguments: [nil, record(false, 7, "aa"), record(false, 0, nil)] as [SwitchRecord?])
    func aHostThatWasOffOrNeverSeenIsNotMissed(_ kept: SwitchRecord?) {
        let (new, warnings) = judge(kept, nil, offers: false)
        #expect(warnings.isEmpty && new == kept)
    }

    /// Its status says nothing, and is not kept, whatever it says: H1, or v0.27.0.
    @Test(arguments: [true, false])
    func anAnswerOfAHostThatDoesNotOfferTheCheckIsNeitherComparedNorKept(_ required: Bool) throws {
        let kept = Self.record(true, 7, "aa")
        let answer = try controlStatus(required: required, number: nil, change: nil)
        let (new, warnings) = judge(kept, answer, offers: false)
        #expect(warnings == [.notOffered(wasOnAt: 100)] && new == Self.record(true, 7, "aa", said: true))
        #expect(judge(nil, answer, offers: false).kept == nil)
    }

    @Test(arguments: [true, false])
    func aViewOnlyDeviceIsNeverWarnedAndKeepsWhatItHas(_ offers: Bool) throws {
        let kept = Self.record(true, 7, "aa")
        for answer in [nil, try controlStatus(required: false, number: 1)] {
            let (new, warnings) = judge(kept, answer, level: .viewOnly, offers: offers)
            #expect(warnings.isEmpty && new == kept)
        }
        #expect(judge(nil, try controlStatus(), level: .viewOnly, offers: offers).kept == nil)
    }

    @Test func aRecordIsReadAsItWasWritten() throws {
        for record in [Self.record(true, .max, "aa", said: true), Self.record(false, 0, nil)] {
            #expect(try JSONDecoder().decode(SwitchRecord.self, from: JSONEncoder().encode(record)) == record)
        }
        for warning in [SwitchWarning.off(wasOnAt: 1), .olderOrDifferent(seenAt: 2), .notOffered(wasOnAt: 3)] {
            #expect(try JSONDecoder().decode(SwitchWarning.self, from: JSONEncoder().encode(warning)) == warning)
        }
    }
}

/// The same over connections: when it is asked, whose answer is kept, and what is raised.
@Suite(.timeLimit(.minutes(1)))
struct ControlSwitchTests: Sendable {
    private let bench = ControlBench()

    private func on() async throws -> RemoteHostConnection {
        await bench.host.setControl { $0.required = true; $0.number = 7 }
        let connection = await bench.connect()
        try await eventually { bench.records.kept(of: bench.hostID) != nil }
        return connection
    }

    private var warnings: [SwitchWarning] { bench.records.warnings(of: bench.hostID) }
    private var kept: SwitchRecord? { bench.records.kept(of: bench.hostID) }

    /// The next connection. Whether its status was compared yet is for the test to wait for.
    private func reconnect(_ connection: RemoteHostConnection) async throws {
        try await bench.reconnect(connection)
    }

    /// The next connection, on which nothing is to happen, and time for it to happen.
    private func reconnectInVain(_ connection: RemoteHostConnection) async throws {
        try await bench.reconnect(connection)
        try await Task.sleep(for: .milliseconds(20))
    }

    @Test func everyNewConnectionAsksAndKeepsTheAnswer() async throws {
        let connection = try await on()
        defer { connection.close() }
        #expect(kept == SwitchRecord(required: true, number: 7, change: String(repeating: "a1", count: 16), askedAt: 1_795_000_000_000))
        bench.clock.advance(.seconds(60))
        try await reconnect(connection)
        try await eventually { kept?.askedAt == 1_795_000_060_000 }
        #expect(await bench.count("control_status") == 2)
        #expect(warnings.isEmpty)
    }

    @Test func turnedOffWhileAwayIsSaidWithWhenItWasLastSeenOn() async throws {
        let connection = try await on()
        defer { connection.close() }
        await bench.host.turnSwitch(false)
        bench.clock.advance(.seconds(60))
        try await reconnect(connection)
        try await eventually { warnings == [.off(wasOnAt: 1_795_000_000_000)] }
        #expect(kept?.required == false && kept?.number == 8)
        try await reconnectInVain(connection)
        #expect(warnings.count == 1)
    }

    @Test func settingsOpenedAsksToo() async throws {
        let connection = try await on()
        defer { connection.close() }
        await bench.host.turnSwitch(true, number: 6)
        _ = try await bench.access.status()
        #expect(warnings == [.olderOrDifferent(seenAt: 1_795_000_000_000)])
    }

    /// Dismissing changes nothing kept, so the same answer says nothing and a later change does.
    @Test func dismissedThenTheSameAnswerAgainIsNothing() async throws {
        let connection = try await on()
        defer { connection.close() }
        await bench.host.turnSwitch(false)
        try await reconnect(connection)
        try await eventually { !warnings.isEmpty }
        bench.records.dismiss(of: bench.hostID)
        try await reconnectInVain(connection)
        #expect(warnings.isEmpty)
        await bench.host.turnSwitch(true, number: 2)
        try await reconnect(connection)
        try await eventually { warnings == [.olderOrDifferent(seenAt: 1_795_000_000_000)] }
    }

    @Test(arguments: [FakeControl.Fault.refuse("The store could not be read", code: nil), .garble, .ignore, .dropAfter, .answer("{}")])
    func anErrorOrNoAnswerChangesNothing(_ fault: FakeControl.Fault) async throws {
        let connection = try await on()
        defer { connection.close() }
        let before = kept
        let writes = bench.records.writes
        await bench.host.turnSwitch(false)
        bench.clock.advance(.seconds(60))
        // A dropped connection asks again, so it meets the fault each time.
        await bench.host.fault("control_status", fault)
        if case .dropAfter = fault { for _ in 0..<200 { await bench.host.fault("control_status", fault) } }
        await bench.host.dropConnections()
        try await eventually { await bench.count("control_status") >= 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(kept == before)
        #expect(warnings.isEmpty)
        #expect(bench.records.writes == writes)
    }

    /// An unreadable record is not a first answer: it is not written over.
    @Test func anUnreadableRecordIsNeitherComparedNorReplaced() async throws {
        let connection = try await on()
        defer { connection.close() }
        let before = kept
        bench.records.setUnreadable(true)
        await bench.host.turnSwitch(false)
        try await reconnectInVain(connection)
        bench.records.setUnreadable(false)
        #expect(kept == before && warnings.isEmpty)
        try await reconnect(connection)
        try await eventually { warnings == [.off(wasOnAt: 1_795_000_000_000)] }
    }

    @Test func aHostWithoutTheCheckIsSaidOnceOverManyConnectionsAndAgainAfterItOfferedIt() async throws {
        let connection = try await on()
        defer { connection.close() }
        let before = kept
        await bench.host.setCapabilities(["events"])
        // As an H1 host would answer, were it asked.
        await bench.host.setControl { $0.sendsSwitch = false; $0.required = false }
        for _ in 0..<4 { try await reconnectInVain(connection) }
        try await eventually { warnings == [.notOffered(wasOnAt: 1_795_000_000_000)] }
        #expect(await bench.count("control_status") == 1)
        #expect(kept?.required == true)
        #expect(kept?.number == before?.number)
        #expect(kept?.askedAt == before?.askedAt)
        _ = try? await bench.access.status()
        #expect(warnings.count == 1)

        await bench.host.setCapabilities(["events", "control-check"])
        await bench.host.setControl { $0.sendsSwitch = true; $0.required = true }
        try await reconnect(connection)
        try await eventually { kept?.saidNotOffered == false }
        #expect(warnings.count == 1)
        await bench.host.setCapabilities(["events"])
        try await reconnect(connection)
        try await eventually { warnings.count == 2 }
    }

    @Test func aViewOnlyDeviceIsNotWarned() async throws {
        let connection = try await on()
        defer { connection.close() }
        await bench.host.setControl { $0.level = "view_only" }
        try await reconnectInVain(connection)
        #expect(warnings.isEmpty)
        #expect(kept?.required == true)
        #expect(kept?.saidNotOffered == false)
    }

    @Test func aHostThatKeptOffIsNotMissed() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        try await eventually { kept != nil }
        await bench.host.setCapabilities(["events"])
        try await reconnectInVain(connection)
        #expect(warnings.isEmpty && kept?.saidNotOffered == false)
    }

    /// Two hosts and one store: each is compared with its own record alone.
    @Test func twoHostsNeverMix() async throws {
        let other = ControlBench(records: bench.records)
        let first = try await on()
        defer { first.close() }
        await other.host.setControl { $0.required = false; $0.number = 2 }
        let second = await other.connect()
        defer { second.close() }
        try await eventually { bench.records.kept(of: other.hostID) != nil }
        #expect(warnings.isEmpty)
        #expect(bench.records.warnings(of: other.hostID).isEmpty)
        #expect(kept?.number == 7)
        #expect(bench.records.kept(of: other.hostID)?.number == 2)

        await bench.host.turnSwitch(false)
        try await reconnect(first)
        try await other.reconnect(second)
        try await eventually { warnings == [.off(wasOnAt: 1_795_000_000_000)] }
        #expect(bench.records.warnings(of: other.hostID).isEmpty)

        await other.host.setCapabilities(["events"])
        try await other.reconnect(second)
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.records.warnings(of: other.hostID).isEmpty)
        await other.host.setCapabilities(["events", "control-check"])
        await other.host.turnSwitch(true, number: 1)
        try await other.reconnect(second)
        try await eventually { !bench.records.warnings(of: other.hostID).isEmpty }
        #expect(bench.records.warnings(of: other.hostID) == [.olderOrDifferent(seenAt: 1_795_000_000_000)])
        #expect(warnings.count == 1)
    }

    /// Pairing again makes a new access and connection, with another device key.
    @Test func pairingAgainWithTheSameHostKeyKeepsTheRecord() async throws {
        let connection = try await on()
        connection.close()
        await bench.host.turnSwitch(false)
        let device = DeviceKey()
        await bench.host.pairDevice(device)
        let access = ControlAccess(keyring: SoftwareKeyring(), records: bench.records)
        let paired = PairedHost(name: "Renamed", publicKey: bench.host.publicKey, addresses: [HostAddress(host: "studio.local")], level: .control)
        let again = RemoteHostConnection(
            host: paired, deviceKey: device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .answer], host: bench.host), control: access)
        defer { again.close() }
        try await eventually { !warnings.isEmpty }
        #expect(warnings == [.off(wasOnAt: 1_795_000_000_000)])
    }

    /// A host whose key is another is another host, whatever its name and address.
    @Test func aHostWithAnotherKeyIsAnotherHost() async throws {
        let connection = try await on()
        connection.close()
        let other = ControlBench(records: bench.records)
        let second = await other.connect()
        defer { second.close() }
        try await eventually { bench.records.kept(of: other.hostID) != nil }
        #expect(warnings.isEmpty)
        #expect(bench.records.warnings(of: other.hostID).isEmpty)
        #expect(kept?.required == true)
    }

    /// As with the demo, which takes no access and so can keep nothing.
    @Test func anAccessWithoutAConnectionKeepsNothing() async throws {
        await #expect(throws: ConnectionError.notConnected) { _ = try await bench.access.status() }
        #expect(bench.records.writes == 0)
    }

    /// Two askings side by side, the earlier one's answer taken in last: no false warning.
    @Test func anAnswerAskedForEarlierIsNotComparedWithALaterOne() async throws {
        let connection = try await on()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_status", .late(gate))
        async let early = bench.access.status()
        defer { hold.finish() }
        try await eventually { await bench.count("control_status") == 2 }
        bench.clock.advance(.seconds(1))
        await bench.host.turnSwitch(true)
        _ = try await bench.access.status()
        #expect(kept?.number == 8)
        hold.finish()
        _ = try await early
        #expect(kept?.number == 8 && warnings.isEmpty)
    }
}

/// Control's notes in the Inbox.
struct ControlNoteTests {
    private func snapshot(_ json: String) -> String {
        #"{"projects": [{"id": "p", "name": "Open"}], "sessions": [], "attention": [], "workspace_notes": [\#(json)]}"#
    }

    private func notes(_ json: String) throws -> [WorkspaceNote] {
        try HostJSON.controlDecoder.decode(Snapshot.self, from: Data(snapshot(json).utf8)).workspaceNotes
    }

    /// Without `control-check` in `welcome`, or for a View only device, a note is of no kind.
    @Test(arguments: [(["events"], .control, false), (["events", "control-check"], .control, true), (["events", "control-check"], .viewOnly, false)]
        as [([String], AccessLevel, Bool)])
    func aNoteIsReadOnlyFromAHostThatOffersTheCheck(_ capabilities: [String], _ level: AccessLevel, _ isRead: Bool) async throws {
        let bench = ControlBench()
        let connection = await bench.connect(capabilities: capabilities, level: level)
        defer { connection.close() }
        await bench.host.fault("snapshot", .answer(snapshot(note(kind: "recovered"))))
        let read = try await connection.request(SnapshotCommand()).workspaceNotes
        guard isRead else {
            #expect(read == [.unknown("control")])
            return
        }
        guard case .control(let note)? = read.first else {
            Issue.record("not read")
            return
        }
        #expect(note.kind == .recovered)
    }

    private func note(kind: String, fields: String = "", more: String = "null") -> String {
        """
        {"note": "control", "id": "\(kind):6d23aaa2", "kind": "\(kind)", "device_name": "iPhone", "short_id": "6d23aaa2",
         "at": 1795980000000, "more": \(more)\(fields)}
        """
    }

    @Test(arguments: [
        ("recovered", .recovered), ("key_allowed", .keyAllowed), ("exempted", .exempted), ("required_off", .requiredOff),
        ("switch_lost", .switchLost), ("not_allowed", .notAllowed), ("not_saved", .notSaved), ("from_the_future", .unknown), ("", .unknown)
    ] as [(String, ControlNote.Kind)])
    func eachKindIsRead(_ kind: String, _ read: ControlNote.Kind) throws {
        #expect(try notes(note(kind: kind)) == [
            .control(ControlNote(id: "\(kind):6d23aaa2", kind: read, deviceName: "iPhone", shortID: "6d23aaa2", at: 1_795_980_000_000, more: nil))
        ])
    }

    @Test func aNoteWithAFieldMoreAndHowManyMoreIsRead() throws {
        guard case .control(let read)? = try notes(note(kind: "not_allowed", fields: #", "later": [{}]"#, more: "12")).first else {
            Issue.record("not read")
            return
        }
        #expect(read.kind == .notAllowed && read.more == 12)
    }

    /// One that can't be read costs neither the snapshot nor the notes beside it.
    @Test(arguments: [
        #"{"note": "control"}"#, #"{"note": "control", "id": 7, "kind": "recovered", "device_name": "x", "short_id": "x", "at": 1}"#,
        #"{"note": "control", "id": "n", "kind": null, "device_name": "x", "short_id": "x", "at": 1}"#,
        #"{"note": "control", "id": "n", "kind": "recovered", "device_name": "x", "short_id": "x", "at": "now"}"#
    ])
    func anOddNoteCostsNothingElse(_ odd: String) throws {
        let good = note(kind: "recovered")
        let read = try notes("\(good), \(odd), \(good)")
        try #require(read.count == 3)
        #expect(read[0] == read[2])
        #expect(read[1] == WorkspaceNote.unknown("control"))
    }

    @Test func notesAndWhatTheyHoldAreLimited() throws {
        let long = String(repeating: "n", count: 10_000)
        let one = #"{"note": "control", "id": "\#(long)", "kind": "\#(long)", "device_name": "\#(long)", "short_id": "\#(long)", "at": -1}"#
        let read = try notes(Array(repeating: #"\#(one), {"note": "device_paired"}"#, count: 300).joined(separator: ","))
        let controls = read.compactMap { if case .control(let note) = $0 { note } else { nil } }
        #expect(controls.count == WorkspaceNote.limit)
        #expect(read.count == 2 * WorkspaceNote.limit)
        for note in controls {
            #expect(note.id.count == 256)
            #expect(note.deviceName.count == 256)
            #expect(note.shortID.count == 256)
            #expect(note.at == 0)
        }
    }

    /// Terminal's notes are not Control's.
    @Test func aNoteIsOfItsOwnUse() throws {
        guard case .terminal? = try notes(#"{"note": "terminal", "id": "n", "device_name": "x", "at": 1, "kind": "key_allowed"}"#).first else {
            Issue.record("not Terminal's")
            return
        }
    }
}
