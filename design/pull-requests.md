# Pull requests waiting for you

Approved by Michael, both parts, and built. Part A's rule is `HumanMergeList` and `PullRequestFacts` in WiffletreeKit, for a host that doesn't send its answers (v0.26.0 and older). Part B's is `PullRequestAnswer` and `ReadyPullRequests`, for one that does; see [what part B shows](#what-part-b-shows). The screens are [page 12](mockups/pull-requests.html). Facts about the host were read in Vyttle-LLC/wiffletree at `8387168a`.

After using part A, Michael turned down its "Don't merge yet" section: it showed a pull request and said it wasn't ready. Their choice, "Show what passes", is [what part A shows](#what-part-a-shows) now. It holds for part B's Inbox too, which shows only what the host answers ready.

## The answer

**A pull request is ready only when its coordinator has said so, for its current commit and base, nothing has happened since that asks for another look, and no known fact contradicts it.** No existing fact can say "ready"; existing facts can only say "not yet". With no word from the coordinator no screen calls one ready.

The word must be a positive "ready", not only a "held" flag. With a flag alone, forgetting to set it shows a pull request as ready. With a positive mark, forgetting leaves it not said, which is safe.

Ship in this order:

1. **The phone, no host change (part A):** the "Only you can merge" list of what passes, without the word ready, and the sheet's header.
2. **The host:** the coordinator's mark, each pull request's own read time, the rule worked out once, and use of it in the desktop too.
3. **The phone (part B):** Ready to merge, the badge and the marks.
4. **Small host changes:** check GitHub on request, and tell the coordinator about accepted tickets' problems.

Don't ship part B's "Ready to merge" on part A's facts, even for a while.

## What part A shows

The Inbox shows a pull request only when all of these are known and true:

1. It is open and into a protected branch.
2. Its ticket's latest review passed. A blocked review doesn't count, though it was waived or published with your approval.
3. Its checks passed. None, pending and failed don't count.
4. No other fact [below](#what-existing-facts-can-decide-and-where-each-is-wrong) says "not yet": it is no draft and not in the merge queue, its merge state is clean, it has no unresolved thread, the keeper reports no unreviewed commit and no running try, its stacked parent holds nothing back, and its ticket isn't assigned, being verified or failed. This doesn't prove that a review checked every commit: part A doesn't compare the pull request's head with the reviewed commit, and one that passed with a waiver has commits no review checked.
5. The Mac reads it now, and its repository's last check worked, no more than 10 minutes ago.
6. The phone is connected.

Its card has the title, where it is, "Review passed, checks passed.", Ask coordinator and GitHub. A passed review with a waiver reads "Review passed with a waiver", because some commit wasn't reviewed. Nothing calls it ready, nothing is green and nothing adds to a badge. One the coordinator is holding can show, because such a host doesn't send its answers.

- **With none to show** it says "No pull request to show.", which doesn't claim that none waits.
- **Home** has "2 only you can merge" while there are rows. With none, it has the list's line when something can't be checked, and otherwise no row. Because the rows go by the last check, the phone fetches the snapshot while Home shows too.
- **"What this list leaves out"**, under the list, always opens a sheet: the rules above, what is left out, and why a check can't be used. It names no pull request as waiting. A failed check's answer is shown as plain text, never as markup.

## What part B shows

The contract is "Marks and answers" in the host's `docs/host-protocol.md`. A list in the snapshot, even an empty or unreadable one, is part B's; part A's list is never shown beside it.

- **The Inbox's "Ready to merge"** has a row only for `answer: ready` with a review that can be ready (`passed`, `waived` or `approved_blocked`), whose own `read_at` is under 10 minutes old and no more than a minute ahead of the phone's clock, while the phone is connected and that connection has answered: a snapshot from before it shows none, and a request for one that gets no answer is tried again. There is no row, section or count for any other answer, and no "none found". With none it says "No pull request to show."
- **A row** has the title, the repository and number, the review, "Coordinator said ready at 9:20" and "Open on GitHub", which is never "Merge": nothing merges from the phone. A waived review, or a blocked one you approved publishing, is in yellow with its open findings. The host's `url` opens only when it is that pull request's page on github.com; otherwise there is no button. "Opened 9:38" is only a note, kept while the app runs.
- **Counting** takes the same rows everywhere: the Inbox badge, Home's Need you card, the project's badge and the ticket's "needs you" mark. When a row's read grows too old, all of them drop it at once. A ready one of a finished ticket that isn't in the snapshot has its own row under done, from the host's list. Home's quiet row has only what can't be checked.
- **What can't be checked** keeps the lines below. A repository whose check works can still have a pull request that wasn't read: then it is "Some pull requests not checked since 9:24.", whose sheet says why by repository, without naming or counting one. A hold or a look that wasn't read says nothing: neither can be ready.
- **The tickets sheet and Ticket detail** say a ticket's own answer: Ready to merge, Held with its reason and what lifts it, Look again with what changed and what was said before, Not said, Not yet, or Not checked now. Only a ready one has the words "ready" and "merge", and it is green only when its review left nothing open, else yellow. The snapshot is taken again each minute while either shows. The host's reason for not yet or unknown isn't shown, since it may have them.
- **A hand check** is drawn from the item's `hand_check`, never from its `prompt`, in the Inbox, its Answered list and Home. Its text is the coordinator's, in the marked block agents' words have. The card says that dismissing it makes the coordinator look again too. One that leaves the Inbox may have been withdrawn, so it isn't called answered.

## Stale or unknown

A repository's pull requests are not shown while it can't be checked. One line says so for all such repositories:

| Which can't be checked | The line |
| --- | --- |
| The only one watched, or all of them | "Pull requests not checked since 8:20." |
| One of several | "Pull requests in tidepool not checked since 8:20." |
| Several, but not all | "Some pull requests not checked since 8:20." |

The time is the oldest of their last checks that worked. When any of them has none that is known, the line ends at "not checked". The sheet says why for each:

| What happened | The line | The sheet |
| --- | --- | --- |
| The check failed | As above | That it failed, when it last worked and tries again, and its answer |
| Over 10 minutes old without an error, such as a GitHub rate limit | As above | When it was last checked |
| No check since the host started | No time | That it hasn't checked since it started |
| The check is more than a minute ahead of the phone's clock | No time | That the clock is ahead |
| A host too old to say | No time | That its version doesn't say |
| Not on GitHub | None: it is never checked | That it isn't on GitHub |
| The phone is disconnected | The Inbox's "Not connected" notice; on Home, "Pull requests not checked: not connected." | That it isn't connected |
| No snapshot yet | "Pull requests not known until Studio Mac answers."; none once the Inbox's banner says "Not connected" | That it hasn't answered |

**The check time is the repository's.** It never stands on a row and never makes anything ready. A fresh check doesn't prove a fresh read, and the sheet says so. Times compare the host's clock with the phone's, and two clocks are rarely the same to the second, so a check up to a minute ahead counts as just now.

In part B, ready is taken away, with its place in the Inbox and the badge, whenever a pull request's own read isn't fresh.

**"None found" isn't built.** With only ready ones shown, one that isn't ready would take "none found" away, and so tell of itself. What it would have needed: the host never removes a repository's `PullRequestCheck`, so one it stopped watching keeps an ever older record, and `watched` means only "is on github.com". Such a record is ignored, in both parts. A ticket is watched while its coordinator isn't archived and it is open, or it is finished with its saved pull request open. Part A knows only the snapshot's tickets and sessions, so it never says what is watched. In part B the host sends it: `pull_request_reads` needs a companion list of the branches watched now, so that a missing read means unknown. An unwatched **repository's** old record means nothing, but an unwatched **ticket** is not proof of none: a finished ticket leaves the watch when its saved pull request is closed, or was never saved, and the host never reads it again. Every finished ticket of an open project, except those whose saved pull request is merged or is open and so watched, is counted as no longer checked; part A can count so only those in the snapshot, and counts the rest as not read. Many never had a pull request; the count doesn't claim that they do. A repository watched now with no check record counts as unknown.

## What the host already has

The desktop's Me lens has a "Merge on GitHub" group. It comes from `me_facts[project].merges` in the snapshot, whose rule is: the pull request is open, the latest review passed, and the base is protected. It ignores holds, drafts, failed checks, conflicts, the merge queue, new commits and stale checks, and it misses tickets whose blocked review was waived. **It must not become "Ready to merge" on the phone.** The same wrong claim is already on the desktop, so step 2 fixes both.

Two gaps make it more than a display change:

- **Accepted tickets leave the snapshot** (except one an unarchived agent works on). An accepted ticket with an open pull request is missing from `tickets`. `me_facts.merges` still gives its id, number and base, but no title, repository, address or checks. The `archive` command has the ticket, but part A doesn't read it (below). The pinned sheet's accepted "#212 open" row usually needs it too.
- **A successful check sends no event.** The phone's copy of `checked_at` ages although the Mac checks each minute. The phone must fetch the snapshot again when the Inbox or Home opens, on returning to the app and each minute while the list or Home shows, or fresh lists will look stale.

### Part A does not read the archive

A few hundred finished tickets make an archive of about 5.5 MB. The host writes one reply at a time on a connection, so the reply to a ping, or to anything in the chat, waits behind the whole of it. With a 6 MB reply paced on loopback, a ping sent just after the request outlasted its 10 seconds and dropped the connection at 1 and 4 Mbit/s, and was 0.4 seconds from doing so at 5. At one read in 5 minutes it would also cost about 66 MB an hour. So everything comes from the snapshot:

- **A finished ticket's open pull request** that is only on `me_facts.merges` is not shown. The list there holds `ticket_id`, `number` and `base` and nothing else, so nothing else can be known to pass. It still counts as the host's word that a base is protected. A ticket an unarchived agent still works on is in the snapshot and shows if it passes.
- **The sheet counts them:** `tickets_owned` less the coordinator's tickets in the snapshot, over the open projects' coordinators. "This iPhone doesn't read 41 finished tickets. One may have an open pull request." It counts tickets, not pull requests, and doesn't claim that any has one. It misses those of a coordinator the snapshot leaves out, because another took its project over. Without the count, as from an older host, the line says that it isn't known.

**Part B's list must be small and must not need the archive.** It holds everything a row shows, finished tickets included.

## What existing facts can decide, and where each is wrong

| Fact | Can say "not yet" when | Where it is wrong as "ready" |
| --- | --- | --- |
| Ticket state | verifying, assigned or failed | Passed is about the ticket's review, not about when to merge. Accepted can come before the merge. A blocked review published with a waiver or with your approval is stored as blocked, and the desktop reads it "In review" while its pull request is open without failed checks or conflicts. |
| Review (`verification`) | none, running, or blocked with neither a waiver nor your approval to publish | It passed one commit; the branch may have moved. It doesn't know about other tickets. |
| Waiver | | Says why a finding or commit was let through. It never says when to merge. |
| Draft | it is a draft | `publish_ticket` opens no drafts and agents may not change it, so a held pull request isn't one. |
| Base branch | not protected: the coordinator merges it | A stacked pull request moves to main when its parent merges, and then looks ready at once. A repository or ruleset the Mac couldn't read makes the answer unknown. |
| Stacking (`stacked_on`) | its parent is open | Covers only a stack on one branch of one repository, not "after that other change", and a retarget clears it. |
| Checks | failed, pending or none | Green means what ran passed: a skipped job counts as passed. They ran on the branch, perhaps not with today's main. None may be no CI or CI not started. |
| Merge state | conflicts, blocked, behind or unknown | Clean doesn't see a conflict in meaning. When GitHub answers unknown, the host keeps the last answer for that head, so a new conflict can read clean. Blocked may only mean that your own approval is required. |
| Unresolved threads | above 0 | Only the newest 50 threads, and no plain comments: "please don't merge" as a comment isn't a thread. |
| Merge queue | it is queued: nothing to do | Not being queued says nothing. |
| The description | | "Do not merge before …" is free text, isn't stored by the host, goes out of date, and an agent can word it any way. Don't parse it. |
| Keeper | it has unreviewed commits, or a try is running | Up to date means rebased, not reviewed with what it was rebased over. |

A stack shows the trap. Its upper pull requests open into another ticket's branch, so the base excludes them today, although their descriptions say "Do not merge before …" and none is a draft. When the parent merges they move to main, and the desktop's rule offers them before the rebase and new check have happened.

## The rule

Ready needs all of these. The host works it out and sends `ready`, `held`, `look_again`, `not_said`, `not_yet` with a reason, or `unknown`; the phone and desktop only show it.

1. The pull request is open, is not a draft and is not in a merge queue.
2. Its base is protected, and the Mac has read the repository's branches.
3. The coordinator's mark is ready, for **this pull request's number, head and base**. Held always wins.
4. The latest review passed, or ended blocked with a waiver or with your approval to publish (below), which the row then shows. No review runs, no commit is unreviewed, and the review stands on this head.
5. Checks are success, and the merge state is clean. Threads are 0. None, pending, unstable and unknown are not yet.
6. Its stacked parent, if any, has merged. No publish, retarget, merge or keeper try is under way.
7. **This pull request itself** was read from GitHub and saved less than 10 minutes ago, its repository's last check didn't fail, and the phone is connected. A read that isn't known to be fresh can't be ready: the answer is `unknown`.

Opening it on GitHub changes nothing. It stays ready, and in the badge, until a saved read says merged or closed, or another rule fails. The phone may note "Opened 9:38" on the row.

### A blocked review you approved publishing

**What the record shows:** the latest review's outcome is blocked, `waiver` is empty, and `published_cycle` is that review's cycle. Your approval itself isn't kept: `blocked_review_approved` is on the publish request, which is gone once it ends. The desktop infers it from the same fields, "Review blocked · published with your approval".

**The coordinator's mark may make it ready**, when every other rule holds and the head is that review's own commit. You merge it yourself, so the merge is your second decision; the coordinator still can't merge one unasked elsewhere. The row keeps the desktop's line, in yellow, with the count of open findings, never "Passed". Approving the publish isn't a mark: with no word the answer is `not_said`. When the head is any other commit it is not yet, because the commit you approved isn't kept. The host should keep it (`approved_publish: {cycle, commit}`), and the rule would then allow that commit too.

### When a pull request was read

The host records one time per repository, `PullRequestCheck.checked_at`, in memory. It is set **before** any pull request is saved, so it can say that a repository's rows are old, never that one row is current.

| Case | What the host records today | Enough to tell? |
| --- | --- | --- |
| The coordinator's queue holds 1,024 messages, so a change that needs a message isn't saved | `checked_at` now, no error; the old record | No |
| The branch name's two newest pull requests are from forks, so the ticket's own isn't in the answer | `checked_at` now, no error; the old record | No |
| Saving one ticket fails, which also skips the rest of that pass | `checked_at` now, no error; old records. Only the log says | No |
| GitHub answers "unknown" for the merge state | The new read, with the last merge state for that head | No: the read is fresh, that one fact isn't |
| The whole check fails, or is put off by a rate limit | An old `checked_at`, with the error if it failed | Yes, that the rows are old |
| The host restarted | No check record; the saved pull requests stay | Yes, that nothing is known to be fresh |

**The field it needs:** for each ticket branch watched now, in the snapshot,

```
pull_request_reads[ticket] = { found: number | none, read_at, merge_state_known }
```

- `read_at` is when the query was sent, not when its answer was handled. The entry is removed when a pass starts saving and set again only once that ticket's read is saved, or is equal to what is saved. The first three cases leave no entry, so the pull request is `unknown` at once, not after 10 minutes. A failed check leaves the entry to age, and its error already stops ready.
- `found: none` only when the answer proves it. Two pull requests from forks prove nothing, because more may follow, so that branch has no entry.
- **A `found` number that is closed or merged doesn't count towards "None found".** The query reads only a branch's two newest pull requests, so two newer ones can hide an older open one. For "None found" such a branch is not known, as if it had no read. Better, the query asks for a branch's open pull requests and reads past forks; then no open one is proof.
- `merge_state_known` is false when GitHub answered unknown; rule 5 then fails.
- It lives in memory, so a restart makes everything unknown until the first pass.

**Until it exists** no pull request can be ready, and part A shows no pull request's read time, never the repository's in its place.

### The mark goes stale loudly

A mark of either kind becomes **Look again** when:

- the head moves, for any reason, a host-made rebase of the same change included;
- the base changes, such as when a stack's parent merges;
- a new review ends;
- something that lifts it happens or becomes impossible, such as a pull request it waits for closing without merging.

Look again wakes the coordinator, once per cause, and shows what changed. It can't be merged and isn't in the badge. The old words show only as "Was: …", under the cause, so they never read as current. The mark never becomes ready by itself and never goes back to its old kind: the coordinator marks it again. With several lifts, the first one that happens asks for a look.

### What lifts a hold

A hold names at least one:

| Lift | Happens when | Who acts next |
| --- | --- | --- |
| A pull request merged | The host sees that pull request merge, in any project on this Mac | The coordinator looks again |
| A re-check passed | A review of the named ticket ends passed on a head that contains the named commit, such as the tip it must be rebased over | The coordinator looks again |
| A human hand check | You answer the question the host puts in your Inbox | The coordinator looks again, with your answer |

- **A merge that already happened can't lift anything.** The host refuses it and asks for a re-check on a head containing that merge.
- **A hand check needs you, so it is an Inbox question and counts in the badge**, where a hold alone doesn't. The host asks when a hold's only lift is the hand check, so you aren't asked to try something about to change: with other lifts, the coordinator looks again as each happens and then holds for the hand check alone. A head that moves after you answer asks for a new look and, if it still applies, a new question. Today a coordinator can ask with `ask_user`, with nothing tying the question to the pull request.
- **"So that main never carries half a feature" isn't lifted by a merge.** The other half is stacked on this one and can't merge into main first, so waiting for it to merge would never end. It is lifted by the other half's re-check. Even then main carries half between your two merges. To avoid that, the upper pull request merges into the lower one's branch first, and you merge one.
- **A hold also stops `merge_ticket`.** A stacked pull request opens into an unprotected branch, which its coordinator can merge without you. The host should refuse while the mark is held or look again.

### Still wrong

With the mark in place, "Ready to merge" can still mislead in these cases:

1. **The coordinator is mistaken,** or learns something later and doesn't withdraw the mark.
2. **Another project's work matters.** A coordinator doesn't see another project's pull requests, such as a security fix that should land first. Only a person or a shared note can tell it.
3. **Two ready pull requests that each pass alone and break together.** Merging one doesn't clear the other's mark unless it conflicts.
4. **Up to 10 minutes late.** A push, merge, failure or comment since this pull request's last saved read isn't known. Normally it is 1 minute, 5 when only accepted tickets are left. The bound holds only with the per-pull-request read time; a repository's check time doesn't give it.
5. **A lift can be the wrong one.** The host sees that a re-check passed, not that it covered the reason for the hold; and a hand check is only as good as the hand.
6. **Skipped or optional checks** look green, and an optional job that never started isn't missed.
7. **A plain comment asking you to wait,** or a thread beyond the newest 50, isn't seen.
8. **A waived review** is a coordinator's judgement. The row shows the waiver so that it can be yours. A blocked review you approved publishing is the same: you approved publishing it, perhaps to look at it on GitHub, not merging it.

It can also fail to say ready when it could:

9. **The coordinator forgets the mark.** The answer is `not_said`, so part B's Inbox doesn't show it.
10. **A repository with no checks** never reads ready.
11. **A rule that requires your approval first** makes GitHub say blocked, so it reads "Not yet: blocked on GitHub". A repository whose merge state is unstable from an optional check reads not yet, too. So does a blocked review you approved publishing at a commit other than the reviewed one, and a branch name that forks use twice reads unknown.

And it can't list some at all:

12. **Pull requests that no ticket made,** from forks, or on a renamed branch; a second open pull request on one branch.
13. **Closed projects.** The host stops watching when the coordinator is archived, and the phone hides the project. Its open pull request disappears.
14. **Other Macs.** The Inbox is per host (call 2); the host menu's count has to include them.
15. **Repositories not on github.com** are never checked, and say so.
16. **A finished ticket's pull request that was closed and then reopened,** or that was never saved before the ticket was accepted or closed. The host no longer reads it. The list counts such tickets as not checked; it can't name which has one open.

Cases 12, 13 and 16 are why the sheet under the list says what it leaves out. In part A, cases 12 to 16 apply, and with no word at all, a pull request its coordinator holds can show. A row's repository was checked in the last 10 minutes, but the row may not have been read since: a saved open pull request may have merged, and one that opened may be missing. The sheet says so, and no screen says that none waits.

## The host field

On the ticket, set by the coordinator alone through one workspace tool:

```
merge_word: { kind: "ready" | "held", number, head, base, reason, at,
              lifts: [ {merged: repository#number}
                     | {recheck: ticket, contains?: commit}
                     | {hand_check: what to try} ],
              look_again?: {cause, at} }
```

- The host refuses ready while rule 1, 2, 4, 5 or 6 fails, or its own read isn't fresh, and names which. Held needs a reason of one line and at least one lift. Any open pull request of the coordinator's can be held, a stacked one too; a hold is kept when its base becomes protected, as Look again.
- A hold's reason is the coordinator's own text, so it never goes into a notification (call 9).
- When a pull request into a protected base first meets every other rule and has no word, the host wakes the coordinator once per head: "say ready or held". Without this the mark would be forgotten. Marking on every new head costs a coordinator turn; a keeper that rebases often makes that frequent, and it is the price of no mark outliving its commit.
- Held is advice. Wiffletree can't stop a merge on GitHub, and the screen doesn't claim to.
- Its own list in the snapshot holds accepted tickets too, with title, repository, number, address, answer, reason and its own read time. Widen `me_facts.merges` or add beside it, so older clients keep working; the desktop's group must use the new answer.

## Failed checks and conflicts

**Recommendation: the coordinator's to act on.** The fix is code, it needs a new review before it is pushed, and the host already wakes the coordinator (once per head, three times per pull request) or lets the PR keeper try first. The Inbox doesn't show them: they stay on their project's tickets, outside the badge. If the coordinator needs a decision it asks, and that question is in the Inbox.

Two holes to close in the host: an **accepted** ticket's pull request is only recorded, so a conflict there wakes no one; and after the third wake the rest are silent. Both should wake the coordinator or ask you.

## Buildable without the host, and not

| Without a host change (A) | Needs the host (B) |
| --- | --- |
| "Only you can merge": what passes, from `tickets`, with `me_facts` for a protected base | "Ready to merge" as a claim |
| | Look again, when a head moves or a lift happens; hand checks as Inbox questions |
| Leaving out what the facts say isn't passing | Holding one back for its coordinator's hold, with its reason and what lifts it; "said ready at" |
| One line for what can't be checked; the sheet says why, and what is left out | When each pull request was read and saved |
| | Check GitHub now, on return from GitHub |
| Ask coordinator, as an unsent draft in the chat | Waking the coordinator for a word, and for accepted tickets |
| Home's quiet row | Counting in the Inbox badge, the Home card and project badges |
| The tickets sheet's header | "Needs you" on the tickets line and rows for these |

Part A gives no "needs you" mark or badge, on purpose: they would say "act now" about a pull request nobody has called ready. If you want a nudge before step 2, the quiet Home row is it.

A view-only phone shows everything but Ask coordinator, and answers no hand check.
