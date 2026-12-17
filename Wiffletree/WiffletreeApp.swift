import SwiftUI
import WiffletreeDesignSystem

@main
struct WiffletreeApp: App {
    @State private var app: AppModel
    private let terminals: Terminals

    init() {
        let terminals = Terminals.live()
        self.terminals = terminals
        _app = State(initialValue: AppModel(.live(terminals: terminals, controls: Controls())))
    }

    var body: some Scene {
        WindowGroup {
            RootView(terminals: terminals)
                .environment(app)
                .tint(Tidal.accent)
        }
    }
}
