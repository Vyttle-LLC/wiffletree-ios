import SwiftUI

/// A host's tabs (design call 1). Each tab owns its navigation stack and its folder; they share
/// the host through the environment.
struct HostShell: View {
    enum Section: Hashable { case projects, inbox, usage, settings }

    let host: LiveHost
    let terminals: Terminals
    @State private var section = Section.projects
    @State private var projectsPath: [ProjectRoute] = []
    @State private var chatsOpened = 0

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
        .modifier(WithHumanMerges(
            host: host, isInboxOpen: section == .inbox, isHomeOpen: section == .projects && projectsPath.isEmpty))
        .environment(host)
        .environment(\.openChat, OpenChatAction(path: $projectsPath, section: $section, count: $chatsOpened))
        .environment(\.chatsOpened, chatsOpened)
        .environment(\.showSection, ShowSectionAction { [binding = $section] in binding.wrappedValue = $0 })
        // A recovery whose answer was lost, that a status later confirmed: told once, until the person says so.
        .sheet(isPresented: Binding(get: { host.control.map { $0.recovered != nil && !$0.recoveryShows } ?? false }, set: { _ in })) {
            NavigationStack {
                RecoveredView(hostName: host.name) { host.control?.destroyedCode() }
            }
            .interactiveDismissDisabled()
        }
    }
}

/// Gives the tabs the host's pull requests that only the human can merge, and tells it what shows.
struct WithHumanMerges: ViewModifier {
    let host: LiveHost
    let isInboxOpen: Bool
    let isHomeOpen: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var merges: HumanMerges

    init(host: LiveHost, isInboxOpen: Bool, isHomeOpen: Bool = false) {
        self.host = host
        self.isInboxOpen = isInboxOpen
        self.isHomeOpen = isHomeOpen
        _merges = State(initialValue: HumanMerges(host: host))
    }

    func body(content: Content) -> some View {
        content
            .environment(merges)
            // Pairing the shown Mac again puts a new host in its place, with the same id.
            .onChange(of: ObjectIdentifier(host)) { merges.host = host }
            .onChange(of: scenePhase, initial: true) { merges.isActive = scenePhase == .active }
            .onChange(of: isInboxOpen, initial: true) { merges.isInboxOpen = isInboxOpen }
            .onChange(of: isHomeOpen, initial: true) { merges.isHomeOpen = isHomeOpen }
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

extension OpenChatAction {
    /// Shows the chat in the Projects tab, and counts it for a screen that lies over the tabs.
    init(path: Binding<[ProjectRoute]>, section: Binding<HostShell.Section>, count: Binding<Int>) {
        self.init { projectID in
            count.wrappedValue += 1
            path.wrappedValue = [.chat(projectID: projectID)]
            section.wrappedValue = .projects
        }
    }
}

extension EnvironmentValues {
    /// How many chats `openChat` has opened.
    @Entry var chatsOpened = 0
    @Entry var openChat = OpenChatAction { _ in }
    @Entry var showSection = ShowSectionAction { _ in }
}
