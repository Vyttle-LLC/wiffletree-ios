import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// Home's one row for the terminals this iPhone has open, with how long they have left.
struct TerminalHomeRow: View {
    let terminal: HostTerminal
    let host: LiveHost
    @State private var opened: TerminalScreenModel?

    var body: some View {
        // A container, so what it presents stays when the row goes.
        VStack(spacing: 0) {
            if terminal.canOpen, !terminal.sessions.isEmpty {
                RowGroup {
                    Button { opened = terminal.openScreen() } label: {
                        HStack(spacing: 12) {
                            TerminalTile()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Terminal · \(terminal.sessions.count) open").foregroundStyle(Tidal.text)
                                TimelineView(.periodic(from: .now, by: 30)) { context in
                                    Text(terminal.sessions.compactMap { $0.away(at: context.date) }.first ?? "Connected")
                                        .font(.subheadline)
                                        .foregroundStyle(Tidal.subtle)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 12)
            }
        }
        .task {
            while !Task.isCancelled {
                await terminal.refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .terminalScreen($opened, of: terminal, on: host)
    }
}
