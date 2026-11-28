import Foundation
import Testing
@testable import WiffletreeKit

struct TerminalProtocolTests {
    private let hostID = KeyID(publicKey: Data("host".utf8))
    private let deviceID = KeyID(publicKey: Data("device".utf8))
    private let nonce = Data((0..<32).map { UInt8($0) })

    private func json(_ command: some HostCommand) throws -> [String: AnyHashable] {
        let line = try HostJSON.encoder.encode(RequestLine(version: 2, id: "1", command: command))
        let request = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
        return try #require(request["command"] as? [String: AnyHashable])
    }

    @Test func theSignedBytesAreTheLabelThenEachFieldBehindItsLength() {
        var rest = TerminalSignature.message(action: .attach, nonce: nonce, hostID: hostID, deviceID: deviceID, terminalID: "térm-1")
        func take(_ count: Int) -> Data {
            defer { rest = Data(rest.dropFirst(count)) }
            return Data(rest.prefix(count))
        }
        #expect(take(22) == Data("wiffletree-terminal-v1".utf8))
        #expect(take(4) == Data([0, 0, 0, 6]))
        #expect(take(6) == Data("attach".utf8))
        #expect(take(4) == Data([0, 0, 0, 32]))
        #expect(take(32) == nonce)
        #expect(take(4) == Data([0, 0, 0, 32]))
        #expect(take(32) == hostID.bytes)
        #expect(take(4) == Data([0, 0, 0, 32]))
        #expect(take(32) == deviceID.bytes)
        #expect(take(4) == Data([0, 0, 0, 7]))
        #expect(take(7) == Data("térm-1".utf8))
        #expect(rest.isEmpty)
    }

    @Test func openSignsAnEmptyTerminalID() {
        let message = TerminalSignature.message(action: .open, nonce: nonce, hostID: hostID, deviceID: deviceID)
        #expect(message.suffix(4) == Data([0, 0, 0, 0]))
        #expect(message.count == 22 + (4 + 4) + 3 * (4 + 32) + 4)
    }

    @Test func aKeyIsNamedByItsFirstEightCharacters() throws {
        let id = try #require(KeyID(hex: "3f2a91c0" + String(repeating: "0", count: 56)))
        #expect(id.terminalKeyName == "3f2a·91c0")
    }

    @Test func commandsEncodeAsTheContractNamesThem() throws {
        let bytes = TerminalBytes(Data([1, 2, 3]))
        #expect(try json(TerminalStatusCommand()) == ["type": "terminal_status"])
        #expect(try json(TerminalEnrollCommand(publicKey: bytes)) == ["type": "terminal_enroll", "public_key": "AQID"])
        #expect(try json(TerminalForgetCommand()) == ["type": "terminal_forget"])
        #expect(try json(TerminalNonceCommand()) == ["type": "terminal_nonce"])
        #expect(try json(TerminalOpenCommand(nonce: bytes, signature: bytes, cols: 80, rows: 24))
            == ["type": "terminal_open", "nonce": "AQID", "signature": "AQID", "cols": 80, "rows": 24])
        let size = TerminalSize(cols: 80, rows: 24)
        #expect(try json(TerminalAttachCommand(terminalID: "t", from: 7, size: size, proof: .token(bytes)))
            == ["type": "terminal_attach", "terminal_id": "t", "from": 7, "cols": 80, "rows": 24, "resume_token": "AQID"])
        #expect(try json(TerminalAttachCommand(terminalID: "t", from: 7, size: size, proof: .signature(bytes, nonce: bytes)))
            == ["type": "terminal_attach", "terminal_id": "t", "from": 7, "cols": 80, "rows": 24, "nonce": "AQID", "signature": "AQID"])
        #expect(try json(TerminalInputCommand(terminalID: "t", seq: 2, bytes: bytes))
            == ["type": "terminal_input", "terminal_id": "t", "seq": 2, "bytes": "AQID"])
        #expect(try json(TerminalResizeCommand(terminalID: "t", cols: 80, rows: 24))
            == ["type": "terminal_resize", "terminal_id": "t", "cols": 80, "rows": 24])
        #expect(try json(TerminalAckCommand(terminalID: "t", offset: 9)) == ["type": "terminal_ack", "terminal_id": "t", "offset": 9])
        #expect(try json(TerminalCloseCommand(terminalID: "t")) == ["type": "terminal_close", "terminal_id": "t"])
        #expect(try json(TerminalDevicesCommand()) == ["type": "terminal_devices"])
        #expect(try json(TerminalTurnOffCommand(deviceID: deviceID, terminalID: "t"))
            == ["type": "terminal_turn_off", "device_id": AnyHashable(deviceID.hex), "terminal_id": "t"])
        #expect(try json(TerminalTurnOffCommand(deviceID: deviceID, terminalID: nil))
            == ["type": "terminal_turn_off", "device_id": AnyHashable(deviceID.hex), "terminal_id": NSNull()])
    }

    @Test func openAndAttachAnswerWithOneNamedResult() throws {
        func attach(_ json: String) throws -> TerminalAttachCommand.Reply {
            try HostJSON.decoder.decode(TerminalAttachCommand.Reply.self, from: Data(json.utf8))
        }
        func open(_ json: String) throws -> TerminalOpenCommand.Reply {
            try HostJSON.decoder.decode(TerminalOpenCommand.Reply.self, from: Data(json.utf8))
        }
        guard case .attached(let attached) = try attach(#"{"attached":{"from":7,"next_input":3,"resume_token":"AQID","later":1}}"#),
              case .ended(let end) = try attach(#"{"ended":{"reason":"from_the_future","exit_status":2}}"#),
              case .faceIDNeeded = try attach(#"{"face_id_needed":{}}"#),
              case .opened(let opened) = try open(#"{"opened":{"terminal_id":"t","resume_token":"AQID"}}"#),
              case .faceIDNeeded = try open(#"{"face_id_needed":{}}"#)
        else { throw ConnectionError.unexpectedMessage("another result") }
        #expect(attached.from == 7 && attached.nextInput == 3)
        #expect(end.reason == .unknown && end.exitStatus == 2)
        #expect(opened.terminalID == "t")
        #expect(throws: DecodingError.self) { try attach("{}") }
        #expect(throws: DecodingError.self) { try open("{}") }
    }

    @Test func sizesStayWithinWhatTheHostAccepts() {
        #expect(TerminalSize(cols: 0, rows: 5000) == TerminalSize(cols: 1, rows: 1000))
    }

    @Test func unknownReasonsAndFieldsAreTolerated() throws {
        func message(_ json: String) throws -> TerminalMessage? {
            try HostJSON.decoder.decode(InboundFrame.self, from: Data(json.utf8)).terminalMessage
        }
        func closed(_ json: String) throws -> TerminalClosedMessage? {
            if case .closed(let closed) = try message(json) { closed } else { nil }
        }
        let unknown = try #require(try closed(#"{"terminal_closed":{"terminal_id":"t","reason":"swallowed_by_a_whale","exit_status":null,"later":1}}"#))
        #expect(unknown.terminalID == "t" && unknown.end.reason == .unknown && unknown.end.exitStatus == nil)
        let exited = try #require(try closed(#"{"terminal_closed":{"terminal_id":"t","reason":"exited","exit_status":130}}"#))
        #expect(exited.terminalID == "t" && exited.end.reason == .exited && exited.end.exitStatus == 130)
        #expect(try message(#"{"terminal_output":{"terminal_id":"t","offset":5,"bytes":"AQID","later":1}}"#)
            == .output(TerminalOutputMessage(terminalID: "t", offset: 5, bytes: TerminalBytes(Data([1, 2, 3])))))
    }

    @Test func nothingTypedShownOrSecretIsInADescription() throws {
        let secret = TerminalBytes(Data("hunter2".utf8))
        var queue = TerminalInputQueue()
        try queue.append(secret.data)
        _ = queue.next()
        try queue.append(secret.data)
        let values: [Any] = [
            secret,
            TerminalInputCommand(terminalID: "t", seq: 1, bytes: secret),
            TerminalOpenCommand(nonce: secret, signature: secret, cols: 1, rows: 1),
            TerminalAttachCommand(terminalID: "t", from: 0, size: TerminalSize(cols: 1, rows: 1), proof: .token(secret)),
            TerminalAttachCommand.Reply.attached(.init(from: 0, nextInput: 1, resumeToken: secret)),
            TerminalOpenCommand.Reply.opened(.init(terminalID: "t", resumeToken: secret)),
            TerminalSession.Event.output(TerminalOutput(offset: 0, bytes: secret)),
            queue
        ]
        for value in values { expectNothing(of: "hunter2", in: value) }
    }
}

/// Checks no way of printing `value` shows `text`, as text, base64, hex or a list of bytes.
func expectNothing(of text: String, in value: Any) {
    let bytes = Data(text.utf8)
    var dumped = ""
    dump(value, to: &dumped)
    for printed in ["\(value)", String(reflecting: value), dumped] {
        for form in [text, bytes.base64EncodedString(), bytes.hex, bytes.map(String.init).joined(separator: ", ")] {
            #expect(!printed.contains(form))
        }
    }
    // `dump` lists bytes one to a line.
    let lines = dumped.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -")) }
    #expect(!lines.joined(separator: ",").contains(bytes.map(String.init).joined(separator: ",")))
}

struct TerminalInputQueueTests {
    @Test func aLongPasteIsSplitAndNumbered() throws {
        var queue = TerminalInputQueue()
        let paste = Data((0..<150_000).map { UInt8(truncatingIfNeeded: $0) })
        try queue.append(paste)
        var sent: [TerminalInputQueue.Piece] = []
        while let piece = queue.next() {
            sent.append(piece)
            try queue.hostExpects(piece.seq + 1)
        }
        #expect(sent.map(\.seq) == [1, 2, 3])
        #expect(sent.map(\.bytes.data.count) == [65_536, 65_536, 18_928])
        #expect(Data(sent.flatMap(\.bytes.data)) == paste)
    }

    @Test func aPieceOnceNumberedKeepsItsNumberAndBytes() throws {
        var queue = TerminalInputQueue()
        try queue.append(Data("ab".utf8))
        let piece = queue.next()
        try queue.append(Data("cd".utf8))
        try queue.hostExpects(1)
        #expect(queue.next() == piece)
        try queue.hostExpects(2)
        #expect(queue.next() == .init(seq: 2, bytes: TerminalBytes(Data("cd".utf8))))
        // A host that lost what it applied would have other bytes under a number already used.
        #expect(throws: ConnectionError.self) { try queue.hostExpects(1) }
    }

    @Test func atMostOneMebibyteWaitsThePieceWithTheHostIncluded() throws {
        var queue = TerminalInputQueue()
        try queue.append(Data(count: TerminalInputQueue.limit - 1))
        _ = queue.next()
        #expect(throws: TerminalError.inputFull) { try queue.append(Data(count: 2)) }
        try queue.append(Data(count: 1))
        #expect(throws: TerminalError.inputFull) { try queue.append(Data(count: 1)) }
        try queue.hostExpects(2)
        try queue.append(Data(count: TerminalInputQueue.pieceLimit))
    }
}
