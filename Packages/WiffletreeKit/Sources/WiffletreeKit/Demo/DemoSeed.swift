import Foundation

/// Everything the demo host holds, and changes as the human uses it.
struct DemoWorkspace: Sendable {
    var projects: [Project]
    var spaces: [Space]
    var sessions: [Session]
    var runtimes: [SessionRuntime]
    /// Oldest first, answered ones included, as the host keeps them.
    var attention: [Attention]
    var tickets: [Ticket]
    var repositories: [Repository]
    var messages: [Message]
    /// The week's tokens by project and model, which `usage` adds up for its scope.
    var usage: [DemoUsage]
    var quotas: [QuotaReading]
}

/// One project's tokens on one model over the demo's week.
struct DemoUsage: Sendable {
    let projectID: String
    let usage: ModelUsage
}

/// The ids the demo's behaviour and its tests refer to.
enum DemoID {
    static let tideAlerts = "demo-tide-alerts"
    static let stationMap = "demo-station-map"
    static let flakySyncTest = "demo-flaky-sync-test"
    static let legacyImporter = "demo-legacy-importer"

    static let tideCoordinator = "demo-tide-coordinator"
    static let stationCoordinator = "demo-station-coordinator"
    static let flakyCoordinator = "demo-flaky-coordinator"

    static let mapTilesQuestion = "demo-attention-map-tiles"
    static let publishApproval = "demo-attention-publish-thresholds"
    static let mergeApproval = "demo-attention-merge-212"

    static let thresholdsTicket = "demo-ticket-thresholds"
    static let alertCommandTicket = "demo-ticket-alert-command"
    static let stationPageTicket = "demo-ticket-station-page"
    static let drawStationsTicket = "demo-ticket-draw-stations"
    static let syncRetryTicket = "demo-ticket-sync-retry"
    static let lockLogTicket = "demo-ticket-lock-log"

    static let tidepool = "demo-repository-tidepool"
    static let space = "demo-space"
}

/// The demo's starting workspace: the story the approved mockups in `design/mockups/` tell,
/// on a Mac called "Demo Mac". Times count back from `now`, so the demo always looks current.
enum DemoSeed {
    static func workspace(at now: Date) -> DemoWorkspace {
        let clock = SeedClock(now: now)
        return DemoWorkspace(
            projects: projects,
            spaces: [Space(id: DemoID.space, name: "Sample Space")],
            sessions: sessions,
            runtimes: runtimes,
            attention: attention,
            tickets: tickets,
            repositories: repositories,
            messages: messages(clock),
            usage: usage,
            quotas: quotas(clock)
        )
    }

    /// Every project works in tidepool, whose `main` only the human merges into.
    private static let repositories = [
        Repository(
            id: DemoID.tidepool, name: "tidepool", base: "origin/main",
            github: GitHubRepository(facts: .init(branches: .init(defaultBranch: "main", rulesets: [], protectionRules: [])))
        ),
    ]

    private static let projects = [
        Project(id: DemoID.tideAlerts, name: "Tide alerts", space: DemoID.space),
        Project(id: DemoID.stationMap, name: "Station map", space: DemoID.space),
        Project(id: DemoID.flakySyncTest, name: "Flaky sync test", space: DemoID.space),
        // Closed: the host's snapshot leaves its archived coordinator out, so it has no sessions.
        Project(id: DemoID.legacyImporter, name: "Legacy importer", space: DemoID.space),
    ]

    /// Four agents working: Tide alerts' reviewer and station-page implementer, Station map's
    /// implementer and Flaky sync test's tester. Station map's coordinator waits for the human.
    private static let sessions = [
        Session(id: DemoID.tideCoordinator, projectID: DemoID.tideAlerts, parentID: nil, name: "Tide alerts", role: .projectOrchestrator, provider: "claude", status: .ready),
        Session(id: "demo-tide-alert-implementer", projectID: DemoID.tideAlerts, parentID: DemoID.tideCoordinator, name: "Implementer", role: .implementer, provider: "claude", status: .ready),
        Session(id: "demo-tide-alert-reviewer", projectID: DemoID.tideAlerts, parentID: DemoID.tideCoordinator, name: "Reviewer · Correctness", role: .reviewer, provider: "codex", status: .working),
        Session(id: "demo-tide-station-page-implementer", projectID: DemoID.tideAlerts, parentID: DemoID.tideCoordinator, name: "Implementer", role: .implementer, provider: "claude", status: .working),
        Session(id: DemoID.stationCoordinator, projectID: DemoID.stationMap, parentID: nil, name: "Station map", role: .projectOrchestrator, provider: "claude", status: .blocked),
        Session(id: "demo-station-implementer", projectID: DemoID.stationMap, parentID: DemoID.stationCoordinator, name: "Implementer", role: .implementer, provider: "claude", status: .working),
        Session(id: DemoID.flakyCoordinator, projectID: DemoID.flakySyncTest, parentID: nil, name: "Flaky sync test", role: .projectOrchestrator, provider: "claude", status: .ready),
        Session(id: "demo-flaky-tester", projectID: DemoID.flakySyncTest, parentID: DemoID.flakyCoordinator, name: "Tester", role: .tester, provider: "codex", status: .working),
        Session(id: "demo-sync-retry-implementer", projectID: DemoID.flakySyncTest, parentID: DemoID.flakyCoordinator, name: "Implementer", role: .implementer, provider: "claude", status: .done, archived: true),
        Session(id: "demo-sync-retry-tester", projectID: DemoID.flakySyncTest, parentID: DemoID.flakyCoordinator, name: "Tester", role: .tester, provider: "codex", status: .done, archived: true),
    ]

    /// Which ticket each ticket agent works on, and its model.
    private static let runtimes: [SessionRuntime] = {
        let opus = SessionRuntime.Profile(provider: "claude", model: "opus")
        let sonnet = SessionRuntime.Profile(provider: "claude", model: "sonnet")
        let codex = SessionRuntime.Profile(provider: "codex", model: "gpt-5-codex")
        return [
            SessionRuntime(sessionID: DemoID.tideCoordinator, ticketID: nil, profile: opus),
            SessionRuntime(sessionID: "demo-tide-alert-implementer", ticketID: DemoID.alertCommandTicket, profile: opus),
            SessionRuntime(sessionID: "demo-tide-alert-reviewer", ticketID: DemoID.alertCommandTicket, profile: codex),
            SessionRuntime(sessionID: "demo-tide-station-page-implementer", ticketID: DemoID.stationPageTicket, profile: opus),
            SessionRuntime(sessionID: DemoID.stationCoordinator, ticketID: nil, profile: opus, directory: DemoFiles.tidepool),
            SessionRuntime(sessionID: "demo-station-implementer", ticketID: DemoID.drawStationsTicket, profile: sonnet),
            SessionRuntime(sessionID: DemoID.flakyCoordinator, ticketID: nil, profile: opus),
            SessionRuntime(sessionID: "demo-flaky-tester", ticketID: DemoID.lockLogTicket, profile: codex),
            SessionRuntime(sessionID: "demo-sync-retry-implementer", ticketID: DemoID.syncRetryTicket, profile: opus),
            SessionRuntime(sessionID: "demo-sync-retry-tester", ticketID: DemoID.syncRetryTicket, profile: codex),
        ]
    }()

    /// Three items need the human, one per project; the answered ones are the Inbox's history.
    private static let attention = [
        Attention(
            id: "demo-attention-allow-evaluators", projectID: DemoID.stationMap, sessionID: DemoID.stationCoordinator,
            operationID: "allow-evaluators", prompt: "Allow UI evaluators in this project?",
            options: ["In this project", "Not in this project"], answer: "Not in this project"
        ),
        Attention(
            id: "demo-attention-rename-table", projectID: DemoID.stationMap, sessionID: DemoID.stationCoordinator,
            operationID: "rename-stations-table", prompt: "Rename the stations table?",
            answer: "Dismissed by the human"
        ),
        Attention(
            id: "demo-attention-old-format", projectID: DemoID.tideAlerts, sessionID: DemoID.tideCoordinator,
            operationID: "old-alert-format", prompt: "Keep the old alert format for a release?",
            options: ["Keep it for a release", "Drop it now"], answer: "Keep it for a release"
        ),
        Attention(
            id: DemoID.mergeApproval, projectID: DemoID.flakySyncTest, sessionID: DemoID.flakyCoordinator,
            operationID: "merge:demo-merge-212",
            prompt: """
                Merge PR #212 into feature/sync-retry over commits no review checked?
                Repository: Vyttle-LLC/tidepool · public · Vyttle-LLC is an allowed owner
                Branches: wiffletree/retry-sync-on-lost-lock → feature/sync-retry · not protected
                Method: Squash · head e07c1b8 · GitHub last read: checks passed, no conflict
                Review: Cycle 1 · Full passed at 5d2a9f4 · Tests, Correctness, Regressions
                Waiver: “The last commit only fixes a comment.” · the coordinator
                Unreviewed commits: e07c1b8
                Wiffletree asks because the merge takes commits no review checked. Approving merges this head only. If the head moves, the checks fail or the base becomes protected before the merge, nothing is merged.
                """
        ),
        Attention(
            id: DemoID.publishApproval, projectID: DemoID.tideAlerts, sessionID: DemoID.tideCoordinator,
            operationID: "publish:demo-publish-thresholds:pull_request",
            prompt: """
                Open this pull request in Vyttle-LLC/tidepool?
                Repository: Vyttle-LLC/tidepool · public · Vyttle-LLC is allowed, but its Publishing Behavior is “Always ask first”
                Branches: wiffletree/store-alert-thresholds → main
                Commit: a91d07b · 3 commits · 6 files changed, 214 insertions(+), 12 deletions(-)
                Title: Keep a threshold for each station
                Review: Cycle 1 · Full passed at this commit · Tests, Correctness, Regressions
                """
        ),
        Attention(
            id: DemoID.mapTilesQuestion, projectID: DemoID.stationMap, sessionID: DemoID.stationCoordinator,
            operationID: "map-tiles",
            prompt: "Which map tiles should the station page use?\n\nBoth are free for this volume. Apple Maps needs no key on iOS; the web page would need a token.",
            options: ["OpenStreetMap", "Apple Maps"]
        ),
    ]

    private static let tickets = [
        Ticket(
            id: DemoID.thresholdsTicket, coordinatorID: DemoID.tideCoordinator, repositoryID: DemoID.tidepool,
            title: "Store alert thresholds per station",
            brief: "Keep a threshold per station in a `thresholds` table, set and listed with `tidepool threshold`.",
            branch: "wiffletree/store-alert-thresholds", state: .accepted,
            verification: fullReview(outcome: .passed, rounds: [
                round(1, commit: "a91d07b", tests: .passed, correctness: .passed, regressions: .passed, prefix: "demo-thresholds"),
            ]),
            publishing: PublishRequest(
                caller: DemoID.tideCoordinator,
                title: "Keep a threshold for each station",
                body: """
                    Stations had one shared alert threshold. Each now keeps its own, in the unit its feed uses.

                    - Adds a thresholds table with `tidepool threshold set`.
                    - Migrates the stored threshold to every station.

                    Not in this change: editing a threshold on the phone.
                    """,
                waiting: DemoID.publishApproval
            )
        ),
        Ticket(
            id: DemoID.alertCommandTicket, coordinatorID: DemoID.tideCoordinator, repositoryID: DemoID.tidepool,
            title: "Add the tidepool alert command",
            brief: "`tidepool alert` checks each station against its threshold and sends one alert per crossing.",
            branch: "wiffletree/add-tidepool-alert", state: .verifying,
            verification: fullReview(outcome: .running, rounds: [
                round(1, commit: "8be41a9", tests: .passed, correctness: .failed, regressions: .passed, prefix: "demo-alert"),
                VerificationRound(round: 2, commit: "3f1c2e0", verifiers: [
                    VerifierRun(sessionID: "demo-tide-alert-reviewer", role: .reviewer, focus: "Correctness", result: .pending),
                ]),
            ]),
            ledger: [
                LedgerEntry(
                    id: "F1", severity: .blocking, location: "src/alert.rs:88",
                    summary: "Alert fires twice when a station has two thresholds",
                    focus: "Correctness", cycle: 1, round: 1, status: .open
                ),
            ]
        ),
        Ticket(
            id: DemoID.stationPageTicket, coordinatorID: DemoID.tideCoordinator, repositoryID: DemoID.tidepool,
            title: "Show thresholds on the station page",
            brief: "Show each station's threshold and its last alert on the station page, under the map.",
            branch: "wiffletree/show-thresholds-on-station-page", state: .assigned
        ),
        Ticket(
            id: DemoID.drawStationsTicket, coordinatorID: DemoID.stationCoordinator, repositoryID: DemoID.tidepool,
            title: "Draw stations on the map",
            brief: "Put a pin for every station on the station page's map.",
            branch: "wiffletree/draw-stations-on-the-map", state: .assigned
        ),
        Ticket(
            id: "demo-ticket-station-pins", coordinatorID: DemoID.stationCoordinator, repositoryID: DemoID.tidepool,
            title: "Open a station's page from its pin",
            brief: "Tapping a station's pin opens its page.",
            branch: "wiffletree/open-station-from-pin", state: .planned
        ),
        Ticket(
            id: DemoID.syncRetryTicket, coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Retry the sync on a lost lock",
            brief: "When the sync lock times out mid-sync, retry once instead of starting a second sync.",
            branch: "wiffletree/retry-sync-on-lost-lock", state: .accepted,
            verification: fullReview(outcome: .passed, rounds: [
                round(1, commit: "5d2a9f4", tests: .passed, correctness: .passed, regressions: .passed, prefix: "demo-sync-retry"),
            ]),
            pullRequest: pullRequest(212, state: .open, base: "feature/sync-retry", checks: .success),
            merging: MergeRequest(
                number: 212, base: "feature/sync-retry",
                stage: MergeRequest.Stage(kind: .waitingForHuman, item: DemoID.mergeApproval)
            )
        ),
        Ticket(
            id: DemoID.lockLogTicket, coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Log who holds the sync lock",
            brief: "Log the lock's holder and age when a sync waits on it, so the next flake is easy to read.",
            branch: "wiffletree/log-sync-lock-holder", state: .verifying,
            verification: fullReview(outcome: .running, rounds: [
                VerificationRound(round: 1, commit: "c40e9d2", verifiers: [
                    VerifierRun(sessionID: "demo-flaky-tester", role: .tester, focus: "Tests", result: .pending),
                ]),
            ]),
            pullRequest: pullRequest(215, state: .open, base: "feature/sync-retry", checks: .pending)
        ),
        Ticket(
            id: "demo-ticket-lock-holder-status", coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Show the lock holder in sync status",
            brief: "`tidepool sync status` names the lock's holder and how long it has held it.",
            branch: "wiffletree/show-lock-holder-in-status", state: .readyForTesting
        ),
        Ticket(
            id: "demo-ticket-sync-timeout", coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Time out a stuck sync after 30 s",
            brief: "A sync that holds the lock for 30 seconds without progress gives it up and fails.",
            branch: "wiffletree/time-out-stuck-sync", state: .assigned
        ),
        Ticket(
            id: "demo-ticket-reproduce-flake", coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Reproduce the flake in CI",
            brief: "Run the sync test in a loop in CI until it fails, and keep the failing run's log.",
            branch: "wiffletree/reproduce-sync-flake", state: .accepted,
            pullRequest: pullRequest(207, state: .merged, base: "main", checks: .success)
        ),
        Ticket(
            id: "demo-ticket-pin-test-clock", coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Pin the test clock",
            brief: "The sync test reads a fixed clock, so lock timeouts happen at the same step every run.",
            branch: "wiffletree/pin-test-clock", state: .accepted,
            pullRequest: pullRequest(205, state: .merged, base: "main", checks: .success)
        ),
        Ticket(
            id: "demo-ticket-quarantine-test", coordinatorID: DemoID.flakyCoordinator, repositoryID: DemoID.tidepool,
            title: "Quarantine the flaky test",
            brief: "Skip the sync test in CI until the flake is fixed.",
            branch: "wiffletree/quarantine-sync-test", state: .closed,
            pullRequest: pullRequest(203, state: .closed, base: "main", checks: .success)
        ),
    ]

    private static func pullRequest(_ number: Int, state: PullRequest.State, base: String, checks: PullRequest.Checks) -> PullRequest {
        PullRequest(
            number: number, url: "https://github.com/Vyttle-LLC/tidepool/pull/\(number)", state: state, draft: false,
            base: base, mergeState: "clean", checks: checks
        )
    }

    private static func fullReview(outcome: Verification.Outcome, rounds: [VerificationRound]) -> Verification {
        Verification(cycle: 1, level: CycleLevel(name: "Full", kind: .fullReview), maxRounds: 3, outcome: outcome, rounds: rounds)
    }

    /// A round of the demo's three verifiers: Tests, Correctness and Regressions.
    private static func round(
        _ number: Int, commit: String,
        tests: VerifierRun.Result, correctness: VerifierRun.Result, regressions: VerifierRun.Result,
        prefix: String
    ) -> VerificationRound {
        VerificationRound(round: number, commit: commit, verifiers: [
            VerifierRun(sessionID: "\(prefix)-tester", role: .tester, focus: "Tests", result: tests),
            VerifierRun(sessionID: "\(prefix)-correctness", role: .reviewer, focus: "Correctness", result: correctness),
            VerifierRun(sessionID: "\(prefix)-regressions", role: .reviewer, focus: "Regressions", result: regressions),
        ])
    }

    /// The coordinators' conversations, written as the host writes them: a coordinator's own
    /// words are its turns' replies, messages it sends itself under `output:<run>`; Wiffletree's
    /// notices have no sender and an id that names their kind.
    private static func messages(_ clock: SeedClock) -> [Message] {
        let lines: [(minutesAgo: Int, from: SeedSender, recipient: String, body: String)] = [
            (190, .human, DemoID.flakyCoordinator, "The sync test fails about one run in ten. Find out why."),
            (178, .coordinator, DemoID.flakyCoordinator, """
                It's a lost lock: when the lock times out mid-sync, a second sync starts and the test sees both. The test is quarantined, the flake reproduces in CI and the test clock is pinned. Next:

                - **Retry the sync on a lost lock**
                - **Log who holds the sync lock**, so the next flake is easy to read
                - **Show the lock holder in sync status**
                - **Time out a stuck sync after 30 s**
                """),
            (80, .coordinator, DemoID.flakyCoordinator, """
                **Retry the sync on a lost lock** is accepted and published as #212 into `feature/sync-retry`; checks passed. Its last commit, a comment, came after the review.

                Merging it waits for you in the Inbox.
                """),
            (65, .coordinator, DemoID.tideCoordinator, """
                Welcome to the demo. I'm the coordinator for Tide alerts: I plan tickets, hand them to agents and ask you when a decision is yours.

                Try it: answer a question in the **Inbox**, or reply here.
                """),
            (55, .human, DemoID.stationCoordinator, "Let's put the stations on a map on the station page."),
            (50, .coordinator, DemoID.stationCoordinator, """
                I've planned two tickets, **Draw stations on the map** and **Open a station's page from its pin**. The implementer has started on the first.

                It works to this layout: [station-page.html](\(DemoFiles.mockup)). Its first pass at the pins is in `design/station-map.png`.
                """),
            (40, .coordinator, DemoID.tideCoordinator, """
                **Store alert thresholds per station** passed its Full review, and I've accepted it.

                - **Change:** a thresholds table with `tidepool threshold set`, and a migration for existing stores.
                - **Tests:** 14 passed; thresholds set and listed against a scratch store.

                Its branch is pushed; opening the pull request waits for you in the Inbox.
                """),
            (33, .wiffletree("verification:"), DemoID.tideCoordinator, "Add the tidepool alert command: round 1 failed with 1 blocking finding."),
            (32, .agent("demo-tide-alert-implementer"), DemoID.tideCoordinator, "Ready for testing: Add the tidepool alert command at 3f1c2e0, which fixes the double alert."),
            (31, .agent("demo-tide-alert-reviewer"), DemoID.tideCoordinator, "Round 2 started: checking 3f1c2e0 for F1."),
            (28, .human, DemoID.tideCoordinator, "Good. Can the alert also go to the station page?"),
            (22, .coordinator, DemoID.tideCoordinator, """
                Yes. I'll fold it into **Show thresholds on the station page** rather than open a new ticket, and tell its implementer now.
                """),
            (12, .coordinator, DemoID.stationCoordinator, """
                One decision before the map goes further: which map tiles? I've put the choice in your Inbox.
                """),
        ]
        return lines.enumerated().map { index, line in
            let number = index + 1
            let (id, sender): (String, String?) = switch line.from {
            case .human: ("demo-message-\(number)", nil)
            case .coordinator: (Message.replyPrefix + "demo-seed-run-\(number)", line.recipient)
            case .agent(let id): ("demo-message-\(number)", id)
            case .wiffletree(let prefix): ("\(prefix)demo-message-\(number)", nil)
            }
            return Message(
                id: id,
                sequence: Int64(number),
                projectID: sessions.first { $0.id == line.recipient }!.projectID,
                sender: sender,
                recipient: line.recipient,
                body: line.body,
                receipt: "completed",
                createdAt: clock.milliseconds(minutesAgo: line.minutesAgo)
            )
        }
    }

    /// The last week: 8.8M tokens in 127 requests across the three projects. Station map's
    /// team runs only on Claude.
    private static let usage: [DemoUsage] = [
        spent(on: .opus, in: DemoID.tideAlerts, uncached: 700_000, cacheRead: 2_050_000, cacheWrite: 150_000, output: 210_000, requests: 46),
        spent(on: .codex, in: DemoID.tideAlerts, uncached: 420_000, cacheRead: 960_000, cacheWrite: 54_000, output: 114_000, requests: 21),
        spent(on: .opus, in: DemoID.stationMap, uncached: 420_000, cacheRead: 1_230_000, cacheWrite: 90_000, output: 126_000, requests: 28),
        spent(on: .opus, in: DemoID.flakySyncTest, uncached: 280_000, cacheRead: 820_000, cacheWrite: 60_000, output: 84_000, requests: 18),
        spent(on: .codex, in: DemoID.flakySyncTest, uncached: 280_000, cacheRead: 640_000, cacheWrite: 36_000, output: 76_000, requests: 14),
    ]

    private static func spent(
        on model: PricedModel, in projectID: String,
        uncached: UInt64, cacheRead: UInt64, cacheWrite: UInt64, output: UInt64, requests: UInt64
    ) -> DemoUsage {
        let counts = TokenTotals(input: uncached + cacheRead + cacheWrite, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite, requests: requests)
        let perToken = 1e-6
        let cost = Cost(
            input: Double(uncached) * model.input * perToken,
            cacheRead: Double(cacheRead) * model.cacheRead * perToken,
            cacheWrite: Double(cacheWrite) * model.cacheWrite * perToken,
            output: Double(output) * model.output * perToken
        )
        return DemoUsage(projectID: projectID, usage: ModelUsage(provider: model.provider, model: model.name, counts: counts, cost: cost))
    }

    /// A model with its list prices per million tokens.
    private struct PricedModel {
        let provider: String
        let name: String
        let input, cacheRead, cacheWrite, output: Double

        static let opus = Self(provider: "claude", name: "claude-opus-5-5", input: 15, cacheRead: 1.5, cacheWrite: 18.75, output: 75)
        static let codex = Self(provider: "codex", name: "gpt-5-codex", input: 1.25, cacheRead: 0.125, cacheWrite: 0, output: 10)
    }

    /// Claude has 58% of its 5-hour window left; Codex's week is nearly spent.
    private static func quotas(_ clock: SeedClock) -> [QuotaReading] {
        let observed = clock.milliseconds(minutesAgo: 1)
        let week: UInt64 = 7 * 24 * 60
        return [
            QuotaReading(provider: "claude", account: nil, observedAt: observed, windows: [
                QuotaWindow(key: "five_hour", label: "5 hours", usedPercent: 42, observedAt: observed, durationMinutes: 300, resetsAt: clock.milliseconds(minutesAgo: -118)),
                QuotaWindow(key: "weekly", label: "Weekly", usedPercent: 61, observedAt: observed, durationMinutes: week, resetsAt: clock.milliseconds(minutesAgo: -2 * 24 * 60)),
            ], error: nil),
            QuotaReading(provider: "codex", account: nil, observedAt: observed, windows: [
                QuotaWindow(key: "five_hour", label: "5 hours", usedPercent: 18, observedAt: observed, durationMinutes: 300, resetsAt: clock.milliseconds(minutesAgo: -178)),
                QuotaWindow(key: "weekly", label: "Weekly", usedPercent: 88, observedAt: observed, durationMinutes: week, resetsAt: clock.milliseconds(minutesAgo: -4 * 24 * 60)),
            ], error: nil),
        ]
    }
}

/// Who wrote a line of the seed's conversations.
private enum SeedSender {
    case human
    /// The conversation's own coordinator, at the end of a turn.
    case coordinator
    case agent(String)
    /// A Wiffletree notice, with the id prefix that names its kind.
    case wiffletree(String)
}

/// Times relative to when the demo starts.
private struct SeedClock {
    let now: Date

    /// Milliseconds since the epoch; a negative count is in the future.
    func milliseconds(minutesAgo minutes: Int) -> Int64 {
        Int64((now.timeIntervalSince1970 - Double(minutes * 60)) * 1000)
    }
}
