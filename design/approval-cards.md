# Approval cards

A proposal; nothing here is built. The screens are [page 13](mockups/approval-cards.html). Facts about the host were read in Vyttle-LLC/wiffletree at `987de327`.

## The answer

**The host sends each item's question, reason, risks and choices as a small structured field, `card`, written when it asks. The phone and the Mac draw that same field.** Agents' words are in their own part of it and are always marked, so an agent can't write the reason or a consequence.

Ship in this order:

1. **The phone alone.** A publish's or merge's first line is the ask, and the rest of the prompt goes in the marked block whole, because it mixes host's and agents' words and the phone can't separate them. The first line of a retarget has the ticket's title, a permission's has the agent's tool name and a repository's has a name the agent picked, so for those the ask is the kind ("Permission request") and the whole prompt is marked. The title and description can be read. The buttons keep today's words: a blocked review's stored step is a push, but approving also opens or edits the pull request. It's small and it fixes the wall of bold, so it's worth shipping first. It does **not** answer "why am I asked" for a publish.
2. **The host's field**, for publish, merge and retarget, with the reason frozen. Then permission, repository, evaluators and Wiffletree's own notes.
3. **Both apps draw it.** The phone keeps step 1's card for a host without the field.

## Rules for the words

- **Host's words** are fixed sentences chosen by a stored fact. They may contain numbers, owners, repositories and branches, shown as data. A publish, merge or retarget always names its repository, and whether it's public, outside Details. A push says how many commits it sends, from the host's own count, so the wrong size below must be fixed first. Nothing is worked out by reading a prompt, a title or a brief.
- **Agents' words** are ticket and pull request titles, descriptions, waivers, findings, reasons for a repository, notes, questions with their choices, and a permission's tool name and input. Each is plain text in the marked block, under who wrote it, with control and bidirectional characters removed as for device names. The ask never contains a title.
- **No stored sentence says in plain words what a change does.** The ticket has a title and a long brief, the request a title and a description. The card quotes the two titles. Taking the brief's first sentence would be parsing prose.
- Deny's button says what it refuses, and the answer sent is still `denied`. After a publish, merge or repository request is denied the agent is told not to do it another way, and a new call asks again; the card only says the second part. A retarget says only that nothing changed. Nothing stops an agent from asking again at once.

## Every item that reaches the phone

| Item | Reason the host has | Button that acts | What Deny leaves |
| --- | --- | --- | --- |
| Publish: push | not allowed; always ask | Push once | nothing sent |
| Publish: open | not allowed; always ask; earlier pull request ended | Open pull request | the branch is already pushed |
| Publish: edit words or base | not allowed; always ask | Update, or Move pull request | the new commit is already pushed |
| Publish: blocked review | blocked, not waived; one answer covers every step | Publish or Update anyway | nothing sent |
| Merge | review blocked, or commits no review checked | Merge (it also accepts the ticket) | open, not accepted |
| Merge, base since protected | the host merges nothing there | Open on GitHub, which answers nothing | open |
| Retarget | `asks`: protected; not allowed; always ask | Move pull request | old base |
| Permission | none stored: the agent called `request_permission` | Allow, which only tells the agent yes | the agent is told no; expires with the turn |
| Repository | the agent's one-line reason | Add to this project | nothing |
| Evaluators: allow | the project has no answer yet | App only, Full desktop, Not in this project | Ask me later starts nothing |
| Evaluators: start | it's next for the screen | Start now, Later, Skip these runs | Later keeps it first in line |
| Question | none stored | its choices, or own words | Dismiss answers nothing |
| Note: leftover process | a process may still be the agent's | It isn't the agent's | until then, no turns |
| Other notes | turn count, long turn, held log entries, kept worktree, builds held, failed delete | OK | nothing |

- "Not allowed" is four stored reasons: the owner, a fork, a base that isn't on GitHub, or GitHub hasn't answered. `not_allowed_reason` picks one.
- "Earlier pull request ended" comes only when opening. A push before it ran without asking. If the review is also blocked, the blocked card is the one that asks, so it must carry the earlier pull request as a risk.
- **There is no compile approval in the Inbox.** A brain compile raises no item. Conflicts, held entries, held files, scan alerts, paused settings and issue starts are other fields of the desktop's Inbox, and a job's Share and the Assistant's cards are answered in its chat. None reaches the phone's Inbox and none uses `Attention`, so they are out of scope here.
- **A permission promises nothing.** Providers run with their prompts off and nothing passes `--permission-prompt-tool`, so the item is an agent's own call, with any tool name and input. The host runs nothing; it returns allow or deny to the agent. The card says only that.
- A merge into a protected branch is refused before anything is asked. The protected card is for a base protected while the item waited; the host's next pass ends it.

## The case in the screenshot

The card can say "#41 was merged into tide-client, not main" because `ticket.pull_request` has its number, state and base and the request has the new base. It knows the branch is on GitHub because `pushed` is the request's commit. Two refinements:

- **"It's the same change #41 merged"** only if #41's stored head is the reviewed commit (`verified_commit`) and this commit is that one or has the same patch. Otherwise it says "Review passed for this change."
- **Base the same as before:** "was already merged into main", with the warning that main may already have some of it.

It must not claim that the merge was a mistake, why it went there, who did it (unless `merged_by_host`), that main lacks the change (the other branch may have been merged since), or that this is only the second pull request, as the ticket keeps the latest one.

## What is missing today

The prompt is not all the snapshot has. It already carries each listed ticket's whole `publishing`, `merging` and `retargeting` request, with the title, description, step, bases, waiver, `always_ask` and the retarget's reason, as well as `pull_request`, `verification`, `ledger`, `repository_request`, the repositories' facts and `allowed_owners`. The phone decodes few of them. Really missing:

- **The reason of a publish.** It's worked out and dropped. The phone could repeat `publish_ask` from the snapshot, but that is a second copy of the host's rule and gives the reason *now*, not when it asked. Don't.
- **What each answer does.** `note` and `approve` are in `ApprovalCard`, but `text()` leaves both out. `merge_card`'s note is added to its prompt; publish's isn't.
- **Whose words they are.** The phone puts Wiffletree's own notes under "Coordinator".
- **When it was asked.** `Attention` has no time, so the card shows none.

The reason also needs freezing for a second cause. `waiting_card` works it out again at each draw, and where nothing asks any more it falls back to `EndedPullRequest`: allow an owner while a push waits and the Mac's card calls it an allowed owner. `answer_publish` too decides at the answer whether the approval covers every step. If the owner was allowed meanwhile and the review is blocked, approving a card that promised to ask again covers the pull request as well. With consequences on the card, the request must store its reason, the answer must use it, and a later step must ask afresh.

## The host's field

On `Attention`, optional, beside an unchanged `prompt`:

```json
"card": {
  "ask": "Open another pull request in harbor-labs/tidepool, into main?",
  "why": "This ticket’s pull request #41 was merged into tide-client, not main. Wiffletree asks before it opens another for the same ticket.",
  "ticket_id": "…",
  "words": [{ "label": "For this ticket", "by": "coordinator", "text": "Tide screen and setup" }],
  "facts": [
    { "tone": "good", "text": "Review passed. It’s the same change #41 merged." },
    { "tone": "caution", "text": "Anyone can read harbor-labs/tidepool." },
    { "tone": "unknown", "text": "Not known: why #41 went there, or whether main already has this change." }
  ],
  "choices": [
    { "answer": "denied", "label": "Don’t open", "does": "opens nothing. The branch stays on GitHub. The agent can ask again." },
    { "answer": "approved", "label": "Open pull request", "does": "opens one into main from the branch already on GitHub. Nothing is merged.", "primary": true }
  ],
  "details": [{ "label": "Branches", "value": "wiffletree/tide-screen → main" }]
}
```

- `ask`, `why`, `facts` and `choices` are host's words; only `words` and some `details` hold an agent's, and a detail that does has `by`. An unknown `tone` draws as plain text.
- Details are today's `ApprovalCard.rows`, so `ApprovalCard` gains `why`, `facts` and `choices` and is what's stored. `text()` doesn't change, so `prompt` doesn't either.
- The title and description are not copied: a description can be 64 KB. The app reads them from the ticket whose `publishing.waiting` is this item. `words` has room for the rest within 4 KB. A finding or waiver that is cut says so with `"cut": true`, and opens in the ledger.
- **Choices that are the item's own, such as an evaluator's, are the same list.** An empty answer means Dismiss. An app sends `answer` as it is and never makes one up.
- **Old app, new host:** the Swift app ignores the key, and serde does too, so no capability is needed. **New app, old host or an old item:** no `card`, so step 1's card. An old desktop rebuilds its own card as now.
- It's written once, in the transaction that raises the item, and never updated. GitHub's checks on a merge card are "last read", and a head that moves ends the request. If a rule changes while it waits, the card still says why it asked.
- A permission's whole input must be kept. Today the prompt has 3,000 characters and approving returns a yes to all of it. Until then a cut one is drawn without Allow. `words` takes the input as a special case, read by id rather than sent in the snapshot if it's long.

Privacy: no new data leaves the Mac. A view-only device sees the card with no buttons, as it sees the prompt today. Notifications stay generic.

## The Mac

The desktop draws the stored `card` with the same function for every kind and falls back to `waiting_card`, `merge_card` and its permission and repository cards for an older item. The reason is first instead of absent, the rows fold under Details, and the description stays in full above the buttons, as now. Retarget and permission lose the raw paragraph and "Approve once". The evaluator and disk cards keep their own drawing until they have `card`.

Two of the host's own texts disagree and need one wording: the Allow prompt says Full desktop "can see your whole screen and click any app you approve", while the desktop's card and the Start prompt say only the apps a run names. Page 13 uses the second.

## The wrong size on a publish card

Reported, not fixed. A stacked ticket's card can count its parent's change as its own, after the parent's pull request was squash-merged and the ticket was rebased onto its base.

- `size` is computed once, in `commit_size` (`workspace-host/src/publish.rs`), and frozen in the request. With no earlier push that is an ancestor, as after any rebase, it measures from `merge_base(measured, commit)`.
- `measured` is `Base::measured()` (`stacks.rs`). For a stacked ticket that is the **parent's branch**, even after the parent merged. A squash merge leaves that branch unmerged in Git's eyes, so its merge-base with the rebased commit is where the parent started, before its own change.
- **It isn't a stale fetch.** `origin/main` was at the new base before the rebase onto it, which was before the card. The ticket's branch was made from the parent's, by its reflog. In the reported case the parent's branch gives merge-base `2277bd9`, so 35 commits, 92 files, +13813 −104; `origin/main` gives `9dd1e40`, so 34, 79, +10044 −146, as GitHub has. The extra commit is the parent's squash merge.
- **Review is right.** `diff_lines` (`verification.rs`) uses `Base::built_on`, which was made for this case, and so does the same-patch comparison.
- **The Mac's publish card draws the same stored `size`.** Its changed-files view has the same fault separately: `files.rs` takes `measured()`. So does the commit range in `memory.rs`.
- The likely fix is `built_on(worktree, commit)` in those three places, with a test of a squash-merged parent and a rebased child. Overlap warnings use `lands_on` and are not affected.

## For Michael to decide

Each has a drawn default.

1. **A permission too long to show has no Allow.** Today both apps approve what can't be read.
2. **Deny's word is the action's: "Don't open".** The alternative is "Deny" everywhere.
3. **Opening the description isn't required before approving.** It's one tap away, not a gate.
