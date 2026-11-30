import Foundation
import Observation
import WiffletreeKit

/// The shown host's "Only you can merge", and fetching its snapshot again while the list or Home's
/// row shows. A check of GitHub that worked sends no event, so without that the pull requests
/// would soon look unchecked. Nothing is fetched while the app isn't in front.
@MainActor
@Observable
final class HumanMerges {
    var host: LiveHost

    /// Whether the app is in front, the Inbox is the tab shown, the list is the half of it that
    /// is chosen, and Home is what shows.
    var isActive = false { didSet { if isActive != oldValue { visibilityChanged(opened: isActive) } } }
    var isInboxOpen = false { didSet { if isInboxOpen != oldValue { visibilityChanged(opened: isInboxOpen) } } }
    var isListChosen = false { didSet { if isListChosen != oldValue { visibilityChanged(opened: false) } } }
    var isHomeOpen = false { didSet { if isHomeOpen != oldValue { visibilityChanged(opened: isHomeOpen) } } }

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    static let refreshInterval = Duration.seconds(60)

    init(
        host: LiveHost, now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.host = host
        self.now = now
        self.sleep = sleep
    }

    /// Nothing of it shows any more.
    func stop() {
        isActive = false
        isInboxOpen = false
        isHomeOpen = false
    }

    var list: HumanMergeList { HumanMergeList(input) }

    /// What the Inbox says atop its last known items while the host is not connected.
    var disconnectedNotice: (title: String, text: String)? { HumanMergeList.disconnected(input) }

    /// When the shown snapshot is from, such as "9:25".
    var asOf: String? { host.snapshotAt.map(Self.time(now: now())) }

    /// Puts the row's question in its project's chat, unsent, after what is already typed there.
    /// Returns whether it did, so the chat can be opened.
    func ask(about row: HumanMergeList.Row) -> Bool {
        guard host.isConnected, host.level == .control else { return false }
        host.chat(of: row.projectID).addToDraft(row.question)
        return true
    }

    private var input: HumanMergeList.Input {
        let now = now()
        return HumanMergeList.Input(
            snapshot: host.snapshot, asOf: host.snapshotAt, hostName: host.name, isConnected: host.isConnected,
            isStopped: host.connectionNotice?.isRetrying == false, hasControl: host.level == .control, now: now,
            time: Self.time(now: now)
        )
    }

    /// The time alone on the day itself, else with its date.
    private static func time(now: Date) -> @Sendable (Date) -> String {
        { date in
            Calendar.current.isDate(date, inSameDayAs: now)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(date: .abbreviated, time: .shortened)
        }
    }

    /// - Parameter opened: The app came to the front, or the Inbox or Home opened, which fetch at
    ///   once.
    private func visibilityChanged(opened: Bool) {
        if opened && isActive { host.refresh() }
        let isShown = isActive && (isHomeOpen || isInboxOpen && isListChosen)
        if isShown, refreshing == nil {
            refreshing = Task { [weak self, sleep] in
                while (try? await sleep(Self.refreshInterval)) != nil, !Task.isCancelled {
                    self?.host.refresh()
                }
            }
        } else if !isShown {
            refreshing?.cancel()
            refreshing = nil
        }
    }
}
