import Foundation

// What the host's facts say about a pull request: "not yet", or nothing. None of them can say
// that it should be merged now. The rule is in `design/pull-requests.md`.

extension Ticket {
    /// Whether the ticket's latest review and its open pull request's checks passed, and no other
    /// fact the host gives speaks against merging it now.
    ///
    /// - Parameter stackParent: The ticket it is stacked on, when it is known.
    func nothingSpeaksAgainstMerging(_ pullRequest: PullRequest, stackParent: Ticket?) -> Bool {
        guard verification?.outcome == .passed, pullRequest.checks == .success else { return false }
        guard !pullRequest.draft, ["clean", "has_hooks"].contains(pullRequest.mergeState) else { return false }
        guard pullRequest.unresolvedThreads ?? 0 == 0, pullRequest.inMergeQueue != true else { return false }
        guard ![.assigned, .verifying, .failed].contains(state) else { return false }
        guard keeper?.unreviewed == nil, keeper?.tries?.last?.isRunning != true else { return false }
        return stackedOn == nil || hasEnded(stackParent)
    }

    /// Whether a stack's parent is known to hold nothing back: its pull request ended, or it
    /// finished without one.
    private func hasEnded(_ stackParent: Ticket?) -> Bool {
        guard let stackParent else { return false }
        guard let pullRequest = stackParent.pullRequest else { return !stackParent.isOpen }
        return pullRequest.state != .open
    }
}

extension PullRequest {
    /// Where the pull request opens: its page on github.com, spelled exactly as GitHub does, and
    /// nothing else the saved address may hold.
    var githubURL: URL? { URL(gitHubPage: url, of: number) }
}

extension URL {
    /// A pull request's page on github.com, spelled exactly as GitHub does; nil for anything else.
    init?(gitHubPage url: String, of number: Int) {
        let page = /https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\/pull\/(?<number>[0-9]+)/
        guard let match = url.wholeMatch(of: page), Int(match.number) == number else { return nil }
        self.init(string: url)
    }
}
