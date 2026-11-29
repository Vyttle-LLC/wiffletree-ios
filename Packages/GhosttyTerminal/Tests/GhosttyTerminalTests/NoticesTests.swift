import GhosttyTerminal
import Testing

extension Tests.NoticesTests {
    @Test func everyNoticeHasItsText() throws {
        #expect(Notice.all.count == 8)
        for notice in Notice.all {
            #expect(try notice.text.count > 300, "\(notice.project)")
        }
    }
}
