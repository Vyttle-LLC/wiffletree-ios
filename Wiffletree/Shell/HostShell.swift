import SwiftUI

/// A host's tabs (design call 1). Each tab owns its navigation stack and its folder; they share
/// the host through the environment.
struct HostShell: View {
    enum Section: Hashable { case projects, inbox, usage, settings }

    let host: LiveHost
    let terminals: Terminals
    @State private var section = Section.projects
    @State private var projectsPath: [ProjectRoute] = []

    var body: some View {
        TabView(selection: $section) {
            Tab("Projects", systemImage: "square.grid.2x2", value: .projects) {
                ProjectsTab(terminals: terminals, path: $projectsPath)
            }
            Tab("Inbox", systemImage: "tray", value: .inbox) {
                InboxTab(terminals: terminals)
            }
            .badge(host.inboxCount)
            Tab("Usage", systemImage: "gauge.with.dots.needle.33percent", value: .usage) {
                UsageTab()
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsTab(terminals: terminals)
            }
        }
        .modifier(WithHumanMerges(host: host, isInboxOpen: section == .inbox))
        .environment(host)
        .environment(\.openChat, OpenChatAction { [path = $projectsPath, section = $section] projectID in
            path.wrappedValue = [.chat(projectID: projectID)]
            section.wrappedValue = .projects
        })
        .environment(\.showSection, ShowSectionAction { [binding = $section] in binding.wrappedValue = $0 })
    }
}

/// Gives the tabs the host's "Only you can merge", and tells it what shows.
struct WithHumanMerges: ViewModifier {
    let host: LiveHost
    let isInboxOpen: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var merges: HumanMerges

    init(host: LiveHost, isInboxOpen: Bool) {
        self.host = host
        self.isInboxOpen = isInboxOpen
        _merges = State(initialValue: HumanMerges(host: host))
    }

    func body(content: Content) -> some View {
        content
            .environment(merges)
            // Pairing the shown Mac again puts a new host in its place, with the same id.
            .onChange(of: ObjectIdentifier(host)) { merges.host = host }
            .onChange(of: scenePhase, initial: true) { merges.isActive = scenePhase == .active }
            .onChange(of: isInboxOpen, initial: true) { merges.isInboxOpen = isInboxOpen }
            .onDisappear { merges.stop() }
    }
}

/// Moves to another of the host's tabs, for a screen that leads there, such as Home's "Need you"
/// card leading to the Inbox.
struct ShowSectionAction: Sendable {
    let show: @MainActor @Sendable (HostShell.Section) -> Void

    @MainActor func callAsFunction(_ section: HostShell.Section) {
        show(section)
    }
}

/// Opens a project's chat, for a screen of another tab, such as the Inbox's Ask coordinator.
struct OpenChatAction: Sendable {
    let open: @MainActor @Sendable (_ projectID: String) -> Void

    @MainActor func callAsFunction(_ projectID: String) {
        open(projectID)
    }
}

extension EnvironmentValues {
    @Entry var openChat = OpenChatAction { _ in }
    @Entry var showSection = ShowSectionAction { _ in }
}
