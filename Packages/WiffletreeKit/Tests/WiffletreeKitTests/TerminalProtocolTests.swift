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
        #expect(unknown.terminalID == "t" && unknown.reason == .unknown && unknown.exitStatus == nil)
        let exited = try #require(try closed(#"{"terminal_closed":{"terminal_id":"t","reason":"exited","exit_status":130}}"#))
        #expect(exited.terminalID == "t" && exited.reason == .exited && exited.exitStatus == 130)
        #expect(try message(#"{"terminal_output":{"terminal_id":"t","offset":5,"bytes":"AQID","later":1}}"#)
            == .output(TerminalOutputMessage(terminalID: "t", offset: 5, bytes: TerminalBytes(Data([1, 2, 3])))))
    }

    @Test func nothingTypedShownOrSecretIsInADescription() {
        let secret = TerminalBytes(Data("hunter2".utf8))
        var queue = TerminalInputQueue()
        queue.append(secret.data)
        _ = queue.next()
        queue.append(secret.data)
        let values: [Any] = [
            secret,
            TerminalInputCommand(terminalID: "t", seq: 1, bytes: secret),
            TerminalOpenCommand(nonce: secret, signature: secret, cols: 1, rows: 1),
            TerminalAttachCommand(terminalID: "t", from: 0, size: TerminalSize(cols: 1, rows: 1), proof: .token(secret)),
            TerminalAttachCommand.Reply(from: 0, nextInput: 1, resumeToken: secret),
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
    @Test func aLongPasteIsSplitAndNumbered() {
        var queue = TerminalInputQueue()
        let paste = Data((0..<150_000).map { UInt8(truncatingIfNeeded: $0) })
        queue.append(paste)
        var sent: [TerminalInputQueue.Piece] = []
        while let piece = queue.next() {
            sent.append(piece)
            queue.hostExpects(piece.seq + 1)
        }
        #expect(sent.map(\.seq) == [1, 2, 3])
        #expect(sent.map(\.bytes.data.count) == [65_536, 65_536, 18_928])
        #expect(Data(sent.flatMap(\.bytes.data)) == paste)
    }

    @Test func anUnappliedPieceKeepsItsNumberAndBytes() {
        var queue = TerminalInputQueue()
        queue.append(Data("ab".utf8))
        let piece = queue.next()
        queue.append(Data("cd".utf8))
        queue.hostExpects(1)
        #expect(queue.next() == piece)
        queue.hostExpects(2)
        #expect(queue.next() == .init(seq: 2, bytes: TerminalBytes(Data("cd".utf8))))
    }
}
