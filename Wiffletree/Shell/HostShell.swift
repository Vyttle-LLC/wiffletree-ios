import SwiftUI

/// A host's tabs (design call 1). Each tab owns its navigation stack and its folder; they share
/// the host through the environment.
struct HostShell: View {
    enum Section: Hashable { case projects, inbox, usage, settings }

    let host: LiveHost
    @Environment(\.scenePhase) private var scenePhase
    @State private var section = Section.projects
    @State private var projectsPath: [ProjectRoute] = []
    @State private var merges: HumanMerges

    init(host: LiveHost) {
        self.host = host
        _merges = State(initialValue: HumanMerges(host: host))
    }

    var body: some View {
        TabView(selection: $section) {
            Tab("Projects", systemImage: "square.grid.2x2", value: .projects) {
                ProjectsTab(path: $projectsPath)
            }
            Tab("Inbox", systemImage: "tray", value: .inbox) {
                InboxTab()
            }
            .badge(host.openAttentionCount)
            Tab("Usage", systemImage: "gauge.with.dots.needle.33percent", value: .usage) {
                UsageTab()
            }
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                SettingsTab()
            }
        }
        .environment(host)
        .environment(merges)
        .environment(\.openChat, OpenChatAction { [path = $projectsPath, section = $section] projectID in
            path.wrappedValue = [.chat(projectID: projectID)]
            section.wrappedValue = .projects
        })
        .onDisappear { merges.stop() }
        .onChange(of: scenePhase, initial: true) { merges.isActive = scenePhase == .active }
        .onChange(of: section, initial: true) { merges.isInboxOpen = section == .inbox }
        .environment(\.showSection, ShowSectionAction { [binding = $section] in binding.wrappedValue = $0 })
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
