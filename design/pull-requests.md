# Pull requests waiting for you

Approved by Michael, both parts. Part A is built: the rule is `HumanMergeList` and `PullRequestFacts` in WiffletreeKit. Part B is not. The screens are [page 12](mockups/pull-requests.html). Facts about the host were read in Vyttle-LLC/wiffletree at `8387168a`.

## The answer

**A pull request is ready only when its coordinator has said so, for its current commit and base, nothing has happened since that asks for another look, and no known fact contradicts it.** No existing fact can say "ready"; existing facts can only say "not yet". With no word from the coordinator the screen says "Not said", and never offers Merge.

The word must be a positive "ready", not only a "held" flag. With a flag alone, forgetting to set it shows a pull request as ready. With a positive mark, forgetting leaves it "Not said", which is safe.

Ship in this order:

1. **The phone, no host change (part A):** the "Only you can merge" list without the word ready, what is known to be stale, and the sheet's header. It shows no pull request's read time, because none is recorded.
2. **The host:** the coordinator's mark, each pull request's own read time, the rule worked out once, and use of it in the desktop too.
3. **The phone (part B):** Ready to merge, Held, the badge and the marks.
4. **Small host changes:** check GitHub on request, and tell the coordinator about accepted tickets' problems.

Don't ship part B's "Ready to merge" on part A's facts, even for a while.

## What the host already has

The desktop's Me lens has a "Merge on GitHub" group. It comes from `me_facts[project].merges` in the snapshot, whose rule is: the pull request is open, the latest review passed, and the base is protected. It ignores holds, drafts, failed checks, conflicts, the merge queue, new commits and stale checks, and it misses tickets whose blocked review was waived. **It must not become "Ready to merge" on the phone.** The same wrong claim is already on the desktop, so step 2 fixes both.

Two gaps make it more than a display change:

- **Accepted tickets leave the snapshot** (except one an unarchived agent works on). An accepted ticket with an open pull request is missing from `tickets`. `me_facts.merges` still gives its id, number and base, but no title, repository, address or checks. The `archive` command has the ticket, but part A doesn't read it (below). The pinned sheet's accepted "#212 open" row usually needs it too.
- **A successful check sends no event.** The phone's copy of `checked_at` ages although the Mac checks each minute. The phone must fetch the snapshot again when the Inbox opens, on returning to the app and each minute while the list shows, or fresh lists will look stale.

### Part A does not read the archive

A few hundred finished tickets make an archive of about 5.5 MB. The host writes one reply at a time on a connection, so the reply to a ping, or to anything in the chat, waits behind the whole of it. With a 6 MB reply paced on loopback, a ping sent just after the request outlasted its 10 seconds and dropped the connection at 1 and 4 Mbit/s, and was 0.4 seconds from doing so at 5. At one read in 5 minutes it would also cost about 66 MB an hour. So everything comes from the snapshot:

- **A finished ticket's open pull request** comes from `me_facts.merges`, which holds `ticket_id`, `number` and `base` and nothing else. It shows as "Pull request #34", with "Its ticket is finished; only its number is known here. Not said whether it's ready." It names no repository, so it has no GitHub button, and no known problem can put it under "Don't merge yet". A ticket an unarchived agent still works on is in the snapshot and shows whole.
- **What that misses:** `merges` is each open project's tickets with an open saved pull request, a latest review that **passed**, and a base the host knows to be protected. It leaves out a blocked review that was waived or published with your approval, a review that is running, blocked or was never made, a base whose protection the Mac couldn't read, and a pull request that was closed and reopened or never saved.
- **They are counted under the list:** `tickets_owned` less the coordinator's tickets in the snapshot, over the open projects' coordinators. "41 finished tickets aren't read here. One with a waived review, or one whose pull request isn't checked any more, may have an open pull request." It counts tickets, not pull requests, and doesn't claim that any has one. It misses those of a coordinator the snapshot leaves out, because another took its project over. Without the count, as from an older host, the line says that it isn't known.
- **While any aren't read,** the counts say "at least", and no rows read "not known" rather than "none saved".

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

**The coordinator's mark may make it ready**, when every other rule holds and the head is that review's own commit. You merge it yourself, so the merge is your second decision; the coordinator still can't merge one unasked elsewhere. The row keeps the desktop's line, in yellow, with the count of open findings, never "Passed". Approving the publish isn't a mark: with no word it reads "Not said". When the head is any other commit it is not yet, because the commit you approved isn't kept. The host should keep it (`approved_publish: {cycle, commit}`), and the rule would then allow that commit too.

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

**Until it exists** no pull request can be ready, and part A shows each one's time as unknown, never the repository's in its place.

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

9. **The coordinator forgets the mark.** "Not said", with Ask coordinator.
10. **A repository with no checks** never reads ready.
11. **A rule that requires your approval first** makes GitHub say blocked, so it reads "Not yet: blocked on GitHub". A repository whose merge state is unstable from an optional check reads not yet, too. So does a blocked review you approved publishing at a commit other than the reviewed one, and a branch name that forks use twice reads unknown.

And it can't list some at all:

12. **Pull requests that no ticket made,** from forks, or on a renamed branch; a second open pull request on one branch.
13. **Closed projects.** The host stops watching when the coordinator is archived, and the phone hides the project. Its open pull request disappears.
14. **Other Macs.** The Inbox is per host (call 2); the host menu's count has to include them.
15. **Repositories not on github.com** are never checked, and say so.
16. **A finished ticket's pull request that was closed and then reopened,** or that was never saved before the ticket was accepted or closed. The host no longer reads it. The list counts such tickets as not checked; it can't name which has one open.

Cases 12, 13 and 16 are why the list's foot says what it leaves out. In part A, cases 12 to 16 apply. Its rows can be out of date by any amount, a saved open pull request may have merged, and one that opened may be missing, so it says its times are unknown and never says "none found".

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

## Stale or unknown

| What happened | Part A shows | Part B shows |
| --- | --- | --- |
| The check failed | "Can't check tidepool on GitHub", when a check last worked, the error and the next try; rows "Last saved …, when is unknown" | The same; rows "#221 not read since 9:24" |
| Over 10 minutes old without an error, such as a GitHub rate limit | "tidepool not checked since 9:24"; rows as above | Rows "#221 not read since 9:24" |
| The check worked | "Oldest check of these repositories: 1 min ago. When each row was read is unknown." (below) | Each row's own read time. A row the check didn't read and save: "Not known: #221 wasn't read" |
| No check since the host started | "Not checked yet"; saved rows as above | The same |
| Not on github.com | "Not on GitHub, so never checked" | The same |
| The phone is disconnected | The list as of the last snapshot, with that time; no Approve and no Ask | The same, with each row's read time |
| No snapshot yet | "Not known until Studio Mac answers" | The same |
| Nothing saved | "None saved", the oldest check of the open tickets' repositories, and that one may have been missed. While finished tickets aren't read: "not known", and that some may be waiting | "None found" on the branches watched now, only when each has a fresh read that isn't a closed or merged pull request, with the finished tickets that aren't checked counted below it. No state says that nothing waits |

Ready is taken away, with Merge and its place in the badge, whenever a pull request's own read isn't fresh.

**Part A's check time is the repository's, and says so.** It is the oldest `checked_at` among the GitHub repositories of the rows and of the open projects' open tickets, in one line; which others are watched isn't known without the archive. When any of them has no `checked_at`, or a row's repository isn't known, no time is shown. A fresh check doesn't prove a fresh read, so the same line says that when each row was read is unknown, or, with none saved, that one may have been missed. It never stands on a row and never makes anything ready.

**"None found" speaks only for what is watched now.** The host never removes a repository's `PullRequestCheck`, so one it stopped watching keeps an ever older record, and `watched` means only "is on github.com". Such a record is ignored, in both parts. A ticket is watched while its coordinator isn't archived and it is open, or it is finished with its saved pull request open. Part A knows only the snapshot's tickets and sessions, so it never says what is watched. In part B the host sends it: `pull_request_reads` needs a companion list of the branches watched now, so that a missing read means unknown. An unwatched **repository's** old record means nothing, but an unwatched **ticket** is not proof of none: a finished ticket leaves the watch when its saved pull request is closed, or was never saved, and the host never reads it again. Every finished ticket of an open project, except those whose saved pull request is merged or is open and so watched, is counted as "Not checked", under the list; part A can count so only those in the snapshot, and counts the rest as not read. Many never had a pull request; the count doesn't claim that they do. A repository watched now with no check record counts as unknown.

 Times compare the host's clock with the phone's; a check that seems to be in the future counts as unknown.

## Failed checks and conflicts

**Recommendation: the coordinator's to act on.** The fix is code, it needs a new review before it is pushed, and the host already wakes the coordinator (once per head, three times per pull request) or lets the PR keeper try first. They show under "Don't merge yet", outside the badge. If the coordinator needs a decision it asks, and that question is in the Inbox.

Two holes to close in the host: an **accepted** ticket's pull request is only recorded, so a conflict there wakes no one; and after the third wake the rest are silent. Both should wake the coordinator or ask you. The snapshot doesn't show who was told: a wake may be used up, held for the keeper, or sent before the ticket was accepted. So no row says who was or wasn't told, or that anyone is working on it. It states the problem, and that the ticket is accepted if it is, and offers Ask coordinator.

## Buildable without the host, and not

| Without a host change (A) | Needs the host (B) |
| --- | --- |
| "Only you can merge": open, into a protected base, from `tickets` and `me_facts` | "Ready to merge" and Merge on GitHub as a claim |
| | Look again, when a head moves or a lift happens; hand checks as Inbox questions |
| Known problems: draft, checks, conflict, behind, blocked, queue, threads, review state, unreviewed commits | Held with its reason and what lifts it; "said ready at" |
| The oldest check of the rows' and the open tickets' repositories; failed and old checks, disconnected; each row's time as unknown | When each pull request was read and saved; "none found" |
| | Check GitHub now, on return from GitHub |
| Ask coordinator, as an unsent draft in the chat | Waking the coordinator for a word, and for accepted tickets |
| Home's quiet row | Counting in the Inbox badge, the Home card and project badges |
| The tickets sheet's header | "Needs you" on the tickets line and rows for these |

Part A gives no "needs you" mark or badge, on purpose: they would say "act now" about a pull request nobody has called ready. If you want a nudge before step 2, the quiet Home row is it.

A view-only phone shows everything but Ask coordinator.
