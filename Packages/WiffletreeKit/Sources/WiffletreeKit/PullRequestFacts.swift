import Foundation

// What the host's facts say about a pull request: "not yet", or nothing. None of them can say
// that it should be merged now. The rule is in `design/pull-requests.md`.

/// Why a pull request should not be merged yet, as far as the host's facts tell.
enum PullRequestProblem: Hashable, Sendable {
    case conflicts(base: String)
    case draft
    case checksFailed, checksRunning, noChecks, checksUnknown
    case reviewRunning, reviewBlocked, notReviewed, reviewUnknown
    case ticketAssigned, ticketVerifying, ticketFailed
    case unreviewedCommits(Int)
    case keeperTrying
    case stacked(on: Int?), stackParentUnknown
    case behind(base: String)
    case blockedOnGitHub, unstableOnGitHub, mergeStateUnknown
    case unresolvedThreads(Int)
    case inMergeQueue

    /// Such as "checks failed", for the middle of a sentence.
    var phrase: String {
        switch self {
        case .conflicts(let base): "conflicts with \(base)"
        case .draft: "it's a draft"
        case .checksFailed: "checks failed"
        case .checksRunning: "checks are running"
        case .noChecks: "no checks have run"
        case .checksUnknown: "its checks aren't known"
        case .reviewRunning: "its review is running"
        case .reviewBlocked: "its review is blocked"
        case .notReviewed: "not reviewed"
        case .reviewUnknown: "its review's outcome isn't known"
        case .ticketAssigned: "its ticket is still assigned"
        case .ticketVerifying: "its ticket is being verified"
        case .ticketFailed: "its ticket failed"
        case .unreviewedCommits(let count): count == 1 ? "1 commit not reviewed" : "\(count) commits not reviewed"
        case .keeperTrying: "a PR keeper try is running"
        case .stacked(let parent?): "stacked on #\(parent), which is open"
        case .stacked(nil): "stacked on a ticket that is open"
        case .stackParentUnknown: "whether the ticket it's stacked on is open isn't known"
        case .behind(let base): "behind \(base)"
        case .blockedOnGitHub: "blocked on GitHub"
        case .unstableOnGitHub: "unstable on GitHub"
        case .mergeStateUnknown: "whether it conflicts isn't known"
        case .unresolvedThreads(let count): count == 1 ? "1 unresolved thread" : "\(count) unresolved threads"
        case .inMergeQueue: "already in the merge queue"
        }
    }

    /// Whether it is about the checks, which a row states anyway.
    var isAboutChecks: Bool {
        switch self {
        case .checksFailed, .checksRunning, .noChecks, .checksUnknown: true
        default: false
        }
    }
}

extension Ticket {
    /// What speaks against merging the ticket's open pull request now, most telling first.
    ///
    /// - Parameter stackParent: The ticket it is stacked on, when it is known.
    func problems(of pullRequest: PullRequest, stackParent: Ticket?) -> [PullRequestProblem] {
        var problems: [PullRequestProblem] = []
        if pullRequest.mergeState == "dirty" { problems.append(.conflicts(base: pullRequest.base)) }
        if pullRequest.draft { problems.append(.draft) }
        switch pullRequest.checks {
        case .success: break
        case .failure: problems.append(.checksFailed)
        case .pending: problems.append(.checksRunning)
        case .none: problems.append(.noChecks)
        default: problems.append(.checksUnknown)
        }
        if let problem = reviewProblem { problems.append(problem) }
        switch state {
        case .assigned: problems.append(.ticketAssigned)
        case .verifying where verification?.outcome != .running: problems.append(.ticketVerifying)
        case .failed: problems.append(.ticketFailed)
        default: break
        }
        if let commits = keeper?.unreviewed?.commits { problems.append(.unreviewedCommits(commits)) }
        if keeper?.tries?.last?.isRunning == true { problems.append(.keeperTrying) }
        if stackedOn != nil, let problem = stackProblem(stackParent) { problems.append(problem) }
        switch pullRequest.mergeState {
        case "clean", "has_hooks", "dirty": break
        case "behind": problems.append(.behind(base: pullRequest.base))
        case "blocked": problems.append(.blockedOnGitHub)
        case "unstable": problems.append(.unstableOnGitHub)
        default: problems.append(.mergeStateUnknown)
        }
        if let threads = pullRequest.unresolvedThreads, threads > 0 { problems.append(.unresolvedThreads(threads)) }
        if pullRequest.inMergeQueue == true { problems.append(.inMergeQueue) }
        return problems
    }

    /// "Review passed", or what let a blocked review through, for a pull request without problems.
    var reviewWords: String {
        guard let verification else { return "Not reviewed" }
        switch verification.outcome {
        case .blocked where waiver != nil: return "Review waived"
        case .blocked: return "Review blocked · published with your approval"
        case .passed where waiver != nil: return "Review passed with a waiver"
        default: return "Review passed"
        }
    }

    /// A blocked review stops nothing once it was waived, or published with the human's approval.
    private var reviewProblem: PullRequestProblem? {
        guard let verification else { return .notReviewed }
        return switch verification.outcome {
        case .passed: nil
        case .running: .reviewRunning
        case .blocked: waiver == nil && publishedCycle != verification.cycle ? .reviewBlocked : nil
        default: .reviewUnknown
        }
    }

    private func stackProblem(_ parent: Ticket?) -> PullRequestProblem? {
        guard let parent else { return .stackParentUnknown }
        guard let pullRequest = parent.pullRequest else { return parent.isOpen ? .stacked(on: nil) : nil }
        return pullRequest.state == .open ? .stacked(on: pullRequest.number) : nil
    }
}

extension PullRequest {
    /// Where the pull request opens: its page on github.com, spelled exactly as GitHub does, and
    /// nothing else the saved address may hold.
    var githubURL: URL? {
        let page = /https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\/pull\/(?<number>[0-9]+)/
        guard let match = url.wholeMatch(of: page), Int(match.number) == number else { return nil }
        return URL(string: url)
    }

    /// Such as "checks passed".
    var checksPhrase: String {
        switch checks {
        case .success: "checks passed"
        case .failure: "checks failed"
        case .pending: "checks running"
        case .none: "no checks"
        default: "checks unknown"
        }
    }
}

extension String {
    var uppercasingFirst: String { prefix(1).uppercased() + dropFirst() }
}
