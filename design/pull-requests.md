# Pull requests waiting for you

A proposal; nothing here is built. The screens are [page 12](mockups/pull-requests.html). Facts about the host were read in Vyttle-LLC/wiffletree at `8387168a`.

## The answer

**A pull request is ready only when its coordinator has said so, for its current commit and base, and no known fact contradicts it.** No existing fact can say "ready"; existing facts can only say "not yet". With no word from the coordinator the screen says "Not said", and never offers Merge.

The word must be a positive "ready", not only a "held" flag. With a flag alone, forgetting to set it shows a pull request as ready. With a positive mark, forgetting leaves it "Not said", which is safe.

Ship in this order:

1. **The phone, no host change (part A):** the "Only you can merge" list without the word ready, when GitHub was checked, and the sheet's header.
2. **The host:** the coordinator's mark, the rule worked out once, and use of it in the desktop too.
3. **The phone (part B):** Ready to merge, Held, the badge and the marks.
4. **Small host changes:** check GitHub on request, and tell the coordinator about accepted tickets' problems.

Don't ship part B's "Ready to merge" on part A's facts, even for a while.

## What the host already has

The desktop's Me lens has a "Merge on GitHub" group. It comes from `me_facts[project].merges` in the snapshot, whose rule is: the pull request is open, the latest review passed, and the base is protected. It ignores holds, drafts, failed checks, conflicts, the merge queue, new commits and stale checks, and it misses tickets whose blocked review was waived. **It must not become "Ready to merge" on the phone.** The same wrong claim is already on the desktop, so step 2 fixes both.

Two gaps make it more than a display change:

- **Accepted tickets leave the snapshot** (except one an unarchived agent works on). An accepted ticket with an open pull request is missing from `tickets`. `me_facts.merges` still gives its id, number and base, but no title, address or checks; the `archive` command has the ticket. Part A needs both, and the pinned sheet's accepted "#212 open" row usually needs it too.
- **A successful check sends no event.** The phone's copy of `checked_at` ages although the Mac checks each minute. The phone must fetch the snapshot again when the Inbox opens, on returning to the app and each minute while the list shows, or fresh lists will look stale.

## What existing facts can decide, and where each is wrong

| Fact | Can say "not yet" when | Where it is wrong as "ready" |
| --- | --- | --- |
| Ticket state | verifying, assigned or failed | Passed is about the ticket's review, not about when to merge. Accepted can come before the merge. A waived blocked review stays Blocked although it may be mergeable. |
| Review (`verification`) | none, running, or blocked without a waiver | It passed one commit; the branch may have moved. It doesn't know about other tickets. |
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

Ready needs all of these. The host works it out and sends `ready`, `held`, `not_said`, `not_yet` with a reason, or `unknown`; the phone and desktop only show it.

1. The pull request is open, is not a draft and is not in a merge queue.
2. Its base is protected, and the Mac has read the repository's branches.
3. The coordinator's mark is ready, for **this head and this base**. Held always wins.
4. The latest review passed, or ended blocked with a waiver, which the row then shows. No review runs, no commit is unreviewed, and the review stands on this head.
5. Checks are success, and the merge state is clean. Threads are 0. None, pending, unstable and unknown are not yet.
6. Its stacked parent, if any, has merged. No publish, retarget, merge or keeper try is under way.
7. GitHub was checked less than 10 minutes ago without an error, and the phone is connected.

A new head, another base, or a new review clears the mark to "Not said", except a host-made rebase with the same change, which carries it. `Held` may name what it waits for. When that merges or closes, the mark becomes "Not said · #221 merged" and the coordinator is woken. It never becomes ready by itself.

### Still wrong

With the mark in place, "Ready to merge" can still mislead in these cases:

1. **The coordinator is mistaken,** or learns something later and doesn't withdraw the mark.
2. **Another project's work matters.** A coordinator doesn't see another project's pull requests, such as a security fix that should land first. Only a person or a shared note can tell it.
3. **Two ready pull requests that each pass alone and break together.** Merging one doesn't clear the other's mark unless it conflicts.
4. **Up to 10 minutes late.** A push, merge, failure or comment since the last check isn't known. Normally it is 1 minute, 5 when only accepted tickets are left.
5. **A same-change rebase keeps the mark,** although what it now sits on is new.
6. **Skipped or optional checks** look green, and a new conflict can read clean while GitHub is still working it out (see the table).
7. **A plain comment asking you to wait,** or a thread beyond the newest 50, isn't seen.
8. **A waived review** is a coordinator's judgement. The row shows the waiver so that it can be yours.

It can also fail to say ready when it could:

9. **The coordinator forgets the mark.** "Not said", with Ask coordinator.
10. **A repository with no checks** never reads ready.
11. **A rule that requires your approval first** makes GitHub say blocked, so it reads "Not yet: blocked on GitHub". A repository whose merge state is unstable from an optional check reads not yet, too.

And it can't list some at all:

12. **Pull requests that no ticket made,** from forks, or on a renamed branch; a second open pull request on one branch.
13. **Closed projects.** The host stops watching when the coordinator is archived, and the phone hides the project. Its open pull request disappears.
14. **Other Macs.** The Inbox is per host (call 2); the host menu's count has to include them.
15. **Repositories not on github.com** are never checked, and say so.

Cases 12 and 13 are why the list's foot says what it leaves out. In part A, cases 4 and 12 to 15 apply, and the "known problem" lines can be out of date in the same way.

## The host field

On the ticket, set by the coordinator alone through one workspace tool:

```
merge_word: { kind: "ready" | "held", head, base, reason?, waits_for?: [ticket or repository#number], at }
```

- The host refuses ready while rule 1, 2, 4, 5 or 6 fails, and names which; held is always accepted and needs a reason.
- A hold's reason is the coordinator's own text, so it never goes into a notification (call 9).
- When a pull request into a protected base first meets every other rule and has no word, the host wakes the coordinator once per head: "say ready or held". Without this the mark would be forgotten.
- Held is advice. Wiffletree can't stop a merge on GitHub, and the screen doesn't claim to.
- Its own list in the snapshot holds accepted tickets too, with title, repository, number, address, answer, reason and checked time. Widen `me_facts.merges` or add beside it, so older clients keep working; the desktop's group must use the new answer.

## Stale or unknown

| What happened | Shown |
| --- | --- |
| The check failed | "Can't check tidepool on GitHub", the time it last worked, the error, and the next try; rows "as of 9:12" |
| Over 10 minutes old without an error, such as a GitHub rate limit | "Not checked since 9:12"; rows as of then |
| No check since the host started (checks are kept in memory) | "Not checked yet", with any recorded rows as "last known", no time |
| Not watched | "Not on GitHub, so never checked" |
| The phone is disconnected | The list as of the last snapshot, with that time and GitHub's; no Approve and no Ask |
| No snapshot yet | "Not known until Studio Mac answers" |
| Every watched repository fresh, none open | "None", with the time. The only state that says nothing waits |

Ready is taken away, with Merge and its place in the badge, in every row but the last. The host must not forget a repository's failed check: a repository with no check record counts as unknown while it has a listed pull request or an open ticket. Times compare the host's clock with the phone's; a check that seems to be in the future counts as unknown.

## Failed checks and conflicts

**Recommendation: the coordinator's to act on.** The fix is code, it needs a new review before it is pushed, and the host already wakes the coordinator (once per head, three times per pull request) or lets the PR keeper try first. They show under "Don't merge yet", outside the badge. If the coordinator needs a decision it asks, and that question is in the Inbox.

Two holes to close in the host: an **accepted** ticket's pull request is only recorded, so a conflict there wakes no one; and after the third wake the rest are silent. Both should wake the coordinator or ask you. Until then the phone says "no agent was told" for an accepted ticket, and offers Ask coordinator. For an open ticket it says who is told and doesn't claim that work has begun.

## Buildable without the host, and not

| Without a host change (A) | Needs the host (B) |
| --- | --- |
| "Only you can merge": open, into a protected base, from `tickets`, `me_facts` and `archive` | "Ready to merge" and Merge on GitHub as a claim |
| Known problems: draft, checks, conflict, behind, blocked, queue, threads, review state, unreviewed commits | Held with its reason; "said ready at" |
| When GitHub was checked; stale, unknown and disconnected | Check GitHub now, on return from GitHub |
| Ask coordinator, as an unsent draft in the chat | Waking the coordinator for a word, and for accepted tickets |
| Home's quiet row | Counting in the Inbox badge, the Home card and project badges |
| The tickets sheet's header | "Needs you" on the tickets line and rows for these |

Part A gives no "needs you" mark or badge, on purpose: they would say "act now" about a pull request nobody has called ready. If you want a nudge before step 2, the quiet Home row is it.

A view-only phone shows everything but Ask coordinator.
