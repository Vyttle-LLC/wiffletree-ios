# Approval cards

Approved by Michael on 29 Nov 2026, the phone's part and the host's, the phone's first. [Step 1](#step-1-as-built) is built: `ApprovalText` and `PublishWords` in WiffletreeKit. Steps 2 and 3 are not. The screens are [page 13](mockups/approval-cards.html). Facts about the host were read in Vyttle-LLC/wiffletree at `987de327`.

## The answer

**The host sends each item's question, reason, risks and choices as a small structured field, `card`, made from stored facts. The phone and the Mac draw that field and nothing else.** Agents' words are in their own part of it and are always marked, so an agent can't write the reason or a consequence.

Ship in this order:

1. **The phone alone.** A publish's or merge's first line is the ask, and the rest of the prompt goes in the marked block whole, because it mixes host's and agents' words and the phone can't separate them. The first line of a retarget has the ticket's title, a permission's has the agent's tool name and a repository's has a name the agent picked, so for those the ask is the kind ("Permission request") and the whole prompt is marked. The title and description can be read. The buttons keep today's words: a blocked review's stored step is a push, but approving also opens or edits the pull request. It's small and it fixes the wall of bold, so it's worth shipping first. It does **not** answer "why am I asked" for a publish.
2. **The host's field**, for publish, merge and retarget, with the reason frozen. Then permission, repository, evaluators and Wiffletree's own notes.
3. **Both apps draw it.** The phone keeps step 1's card for a host without the field.

### Step 1, as built

- A publish or merge whose first line is blank has no ask to show, so its ask is the kind too and the whole prompt is marked. A block that holds the whole prompt is labelled "The request. It includes agents’ words". Any line break ends the ask, such as U+2028, which a branch's name can hold.
- `publishing` has the title and description from the push on, so a push's card offers them as well. An edit has only what it changes, and the row says which: "Title", "Description" or both. Moving a base or pushing to an open pull request has neither, so there is no row.
- With no `publishing` whose `waiting` is the item, the card says: "Your Mac didn’t send the request this item asks about, so there’s no description to read here."
- Text is shown as the Mac's app shows device names: without controls, direction marks and what draws as nothing, and with at most four marks on a letter. It keeps its lines and tabs. Emoji lose their joiners and variation selectors.
- The sheet's text scrolls under its note and beside its edge, which stay in view.
- Answered keeps an approval's marked block, under its ask, as it kept the prompt before.
- Evaluators, Wiffletree's notes and questions keep the card they had.
- The host cuts a publish's or merge's prompt at 4,000 bytes and a permission's input at 3,000 characters. The phone shows what it gets, and can't show the rest.

## Rules for the words

- **Host's words** are fixed sentences chosen by a stored fact, all listed [below](#every-fixed-sentence). They may contain numbers, owners, repositories and branches, shown as data. A publish, merge or retarget always names its repository, and whether it's public, outside Details. A push says how many commits it sends, from the host's own count, so the wrong size below must be fixed first. Nothing is worked out by reading a prompt, a title or a brief.
- **Agents' words** are ticket and pull request titles, descriptions, waivers, findings, reasons for a repository with its name, path and origin, notes with the parent project's name, questions with their choices, and a permission's tool name and input. Each is plain text in the marked block, with who wrote it where that is stored: a title or description by `request.caller`'s role, a repository's reason, a question with its choices and a permission by the item's session. A ticket's title, a finding, a waiver and a parent's note say "an agent's words": their writer isn't stored, or only a verifier's name is. They have control and bidirectional characters removed as for device names. The ask never contains a title.
- **No stored sentence says in plain words what a change does.** The ticket has a title and a long brief, the request a title and a description. The card quotes the two titles. Taking the brief's first sentence would be parsing prose.
- Deny's button says what it refuses, and the answer sent is still `denied`. After a publish, merge or repository request is denied the agent is told not to do it another way, and a new call asks again; the card only says the second part. A retarget says only that nothing changed. Nothing stops an agent from asking again at once.

## Every item that reaches the phone

| Item | Reason the host has | Button that acts | What Deny leaves |
| --- | --- | --- | --- |
| Publish: push | not allowed; always ask | Push once | nothing sent |
| Publish: open | not allowed; always ask; earlier pull request ended | Open pull request | the branch is already pushed |
| Publish: edit words or base | not allowed; always ask | Update, or Move | the branch on GitHub already has the commit, pushed now or before |
| Publish: blocked review | blocked, not waived; one answer covers every step | Publish or Update anyway | nothing sent |
| Merge | review blocked, or commits no review checked | Merge, which then accepts the ticket if it can and moves each stacked child's pull request | open, not accepted |
| Merge, base since protected | the host merges nothing there | Open on GitHub, which answers nothing | open |
| Retarget | `asks`: protected; not allowed; always ask | Move | old base |
| Permission | none stored: the agent called `request_permission` | Allow, which only tells the agent yes | the agent is told no; expires with the turn |
| Repository | the agent's one-line reason | Add | nothing |
| Evaluators: allow | the project has no answer yet | App only, Full desktop, Not in this project | Ask me later starts nothing |
| Evaluators: start | it's next for the screen | Start now, Later, Skip these runs | Later keeps it first in line |
| Question | none stored | its choices, or own words | Dismiss answers nothing |
| Note: leftover process | a process may still be the agent's | It isn't the agent's | until then, no turns |
| Other notes | turn count, long turn, held log entries, kept worktree, builds held, failed delete | OK | nothing |
| Note: approved, but it didn't happen (new) | how the host's check ended it | OK | it can be asked again |

- "Not allowed" is four stored reasons: the owner, a fork, a base that isn't on GitHub, or GitHub hasn't answered. `not_allowed_reason` picks one.
- "Earlier pull request ended" comes only when opening. A push before it ran without asking. If the review is also blocked, the blocked card is the one that asks, so it carries the earlier pull request as a risk (p12).
- Not allowed and Always ask first come before the review, so their cards carry a blocked review and its findings as risks (p11).
- The evaluator start card keeps the host's warning for each sensitive app, and shows the bundle ids stored in `run.apps`, not app names, which only the Mac's app looks up.
- **There is no compile approval in the Inbox.** A brain compile raises no item. Conflicts, held entries, held files, scan alerts, paused settings and issue starts are other fields of the desktop's Inbox, and a job's Share and the Assistant's cards are answered in its chat. None reaches the phone's Inbox and none uses `Attention`, so they are out of scope here.
- **A permission promises nothing.** Providers run with their prompts off and nothing passes `--permission-prompt-tool`, so the item is an agent's own call, with any tool name and input. The host runs nothing; it returns allow or deny to the agent. The card says only that.
- A merge into a protected branch is refused before anything is asked. The protected card is for a base protected while the item waited; the host's next pass ends it.

## The case in the screenshot

The card can say "#41 was merged into tide-client, not main" because `ticket.pull_request` has its number, state and base and the request has the new base. It knows the branch is on GitHub because `pushed` is the request's commit. Two refinements:

- **"It's the same change #41 merged"** only if #41's stored head is the reviewed commit (`verified_commit`) and this commit is that one or has the same patch. Otherwise it says "Review passed for this change."
- **Base the same as before:** "was already merged into main", and that it isn't known whether main already has this change.

It must not claim that the merge was a mistake, why it went there, who did it (unless `merged_by_host`), that main lacks the change (the other branch may have been merged since), or that this is only the second pull request, as the ticket keeps the latest one.

## What is missing today

The prompt is not all the snapshot has. It already carries each listed ticket's whole `publishing`, `merging` and `retargeting` request, with the title, description, step, bases, waiver, `always_ask` and the retarget's reason, as well as `pull_request`, `verification`, `ledger`, `repository_request`, the repositories' facts and `allowed_owners`. The phone decodes few of them. Really missing:

- **The reason of a publish.** It's worked out and dropped. The phone could repeat `publish_ask` from the snapshot, but that is a second copy of the host's rule and gives the reason *now*, not when it asked. Don't.
- **What each answer does.** `note` and `approve` are in `ApprovalCard`, but `text()` leaves both out. `merge_card`'s note is added to its prompt; publish's isn't.
- **Whose words they are.** The phone puts Wiffletree's own notes under "Coordinator".
- **When it was asked.** `Attention` has no time, so the card shows none.

The reason also needs freezing for a second cause. `waiting_card` works it out again at each draw, and where nothing asks any more it falls back to `EndedPullRequest`: allow an owner while a push waits and the Mac's card calls it an allowed owner. `answer_publish` too decides at the answer whether the approval covers every step. If the owner was allowed meanwhile and the review is blocked, approving a card that promised to ask again covers the pull request as well. With consequences on the card, the request must store its reason, the answer must use it, and a later step must ask afresh.

## The host's field

`card` on `Attention`, optional, beside an unchanged `prompt`. Page 13 draws every card from it and from the item it belongs to, and section 8 shows four as sent: the screenshot's card (1,301 bytes), the blocked review (1,287), a permission (777) and a question (369).

| Key | What it is | Whose words |
| --- | --- | --- |
| `revision` | a hash of everything drawn, with the texts that `from` points to | host |
| `kind` | publish, merge, retarget, permission, repository, evaluators, question, note. The app has its glyph and header | host |
| `ask`, `why` | plain text; no `why` where no reason is stored | host |
| `body` | in order, each a fact (`tone`, `text`) or words (`by`, `label`, and `text` or `from`). `tone` is good, info, unknown, caution or danger and gives the glyph. `code` is for a permission's input | facts host's, words an agent's |
| `choices` | in the buttons' order: `label`, `does` and one of `answer`, `dismiss` or `url`; one may be `primary`. The app opens a `url` only on github.com, and it answers nothing | host |
| `own_words` | a free answer is allowed | |
| `read` | the title and description can be opened: `by`, `label`, `from` | an agent's |
| `details` | today's rows as `label` and `value`. The Title, Waiver and findings rows are left out, as `body` has them | host |

- `from` is `prompt`, `options`, `publishing.title` or `publishing`, so nothing long is sent twice: a description can be 64 KB. The rest is kept to 4 KB. A finding or waiver cut to fit has `"cut": true` and opens in the ledger.
- An unknown `tone` or `kind` draws as plain text under "Approval". A choice the app doesn't understand isn't drawn, and an app never makes one up.
- The host makes it from `ApprovalCard`, which gains the sentences. `text()` doesn't change, so `prompt` doesn't either.
- **What it needs stored:** the publish's reason (`request.ask`); the size's numbers beside its text, and whether they are since the last push, as a number is never read out of a sentence; and `same_as_ended`, worked out with Git when asked, not at each snapshot.
- **Old app, new host:** it ignores the key, so no capability is needed. **New app, old host:** no `card`, so step 1's card. An old desktop rebuilds its own card as now.
- A permission's whole input must be kept. Until then a cut one is drawn without Allow.

### When the facts change

**An approval's card isn't stored. The host makes it again for each snapshot, and the answer names the revision that was on the screen.** `ResolveAttention` gains an optional `revision`. Before it resolves anything, in the same turn, the host makes the card once more:

- **The same revision:** the answer is taken, and then the host's own checks run as today.
- **Another revision:** refused with "This changed since you read it", nothing is resolved, and the app shows the new card. Denying is never refused: it stops something whatever the card said.
- **No revision**, from an old app: as today. That app drew no card that could be wrong.

| What changes while it waits | What happens |
| --- | --- |
| The review: a new cycle starts or ends | A merge request is withdrawn. A publish's card loses its button that acts, says "A newer review started" and can only be denied, as the host would refuse it. Today the item just stays |
| A push or commit moves the branch | Other changes: the card loses its button that acts and says "The branch changed since this was asked". The same patch rebased: the frozen commit is still what is sent, so the card stands. This is checked by the same code as the answer's, off the host thread, when the worktree's head moves |
| The pull request's head moves | A merge request ends with its item |
| The base becomes protected | A merge card becomes m3, with no Merge. A retarget's or edit's card gains "main is protected, so afterwards only you can merge #88." |
| An owner is allowed or no longer allowed, or Publishing changes | `request.ask` stays, so what the button does stays. The card gains "This wouldn't ask now." or the reason that came since |
| GitHub's checks are read again | The merge card's line changes, and so its revision |
| Findings, waiver, children, visibility | The card follows, and so its revision |

- **The answer may never do more than the card said.** `answer_publish` uses `request.ask` to decide whether it covers every step, and a step whose reason differs asks again.
- **A check after the answer can still end it.** Some run off the host thread, and GitHub is read again before anything is sent. Today only the agent hears. The host then raises a note, n3, that it was approved and didn't happen, with the cause in a marked block, because it can hold Git's or a hook's text. Where a step was stopped at its deadline the note says it may or may not have happened.
- **Notes and questions keep the card they were raised with.** The facts in it are of that moment, and the host settles the note itself when they end.

### Every fixed sentence

A sentence is shown only while its facts are known and true; otherwise it is left out, or the row says what is shown instead. `{…}` is a stored value, drawn as plain text. The button's label is the sentence's subject in "what it does".

| Ask | Shown when |
| --- | --- |
| `Open another pull request in {repo}, into {base}?` | step is open; `pull_request` is closed or merged |
| `Open a pull request in {repo}, into {base}?` | step is open; otherwise |
| `Push this ticket’s branch to {repo}?` | step is push; no open pull request |
| `Push to #{n} in {repo}?` | step is push; `pull_request` #n is open |
| `Change the {fields} of #{n} in {repo}?` | step is edit; `title` or `body` is set; fields from `edited_fields` |
| `Move #{n} from {base} to {base} in {repo}?` | a retarget that moves #n, or an edit that only retargets |
| `Publish to {repo} although the review ended blocked?` | `request.ask` is BlockedReview; no open pull request |
| `Update #{n} in {repo} although the review ended blocked?` | the same; #n is open |
| `Merge #{n} into {base} although the review ended blocked?` | merge; `verification.outcome` is blocked |
| `Merge #{n} into {base}?` | merge; otherwise |
| `Only you can merge #{n} now` | merge; `ProtectedBranches` protects its base |
| `Answer an {role}’s request for permission?` | a permission; the session's role |
| `Add a repository to this project?` | `repository_request` with a `repository_id`. Its name is in a marked block: it can come from a folder |
| `Add a folder to the workspace and this project?` | the same without one. The path and origin are in a marked block: an agent can make and name the folder |
| `Allow UI evaluators in this project?` | an evaluation allow card |
| `Let an evaluator use your screen now?` | an evaluation start card |
| `The coordinator asks you a question` | `ask_user`; the session is a coordinator |
| `Is this process the agent’s?` | a leftover-process note |
| `{n} turns since you stepped in` | a turn-count note; n when raised |
| `Nothing was opened in {repo}` | an approved open ended with nothing sent; "pushed", "changed", "moved", "merged" for the others |

| Why | Shown when |
| --- | --- |
| `{owner} isn’t an owner you let Wiffletree publish to without asking.` | `request.ask` is NotAllowed and the owner isn't in `allowed_owners` |
| `{fork} is a fork you haven’t allowed.` | NotAllowed; the entry is a fork |
| `GitHub hasn’t answered for this repository.` | NotAllowed; no facts are stored |
| `Its base {base} isn’t on origin.` | NotAllowed; `origin_branch` is empty |
| `You approved the push; opening is a separate step.` | step is open; `request.approvals` is 1 or more |
| `Publishing is set to “Always ask first” here.` | `request.ask` is AlwaysAsk; for a retarget, its `asks` says it |
| `The review ended blocked and nothing waives it.` | `request.ask` is BlockedReview; `request.waived` is empty |
| `This ticket’s pull request #{n} was merged into {base}, not {base}.` | EndedPullRequest; merged; its base isn't `request.base` |
| `This ticket’s pull request #{n} was already merged into {base}.` | EndedPullRequest; merged; the same base |
| `This ticket’s pull request #{n} was closed without merging.` | closed. With another reason it is a caution in `body`, as are the two above |
| `Wiffletree asks before it opens another for the same ticket.` | EndedPullRequest |
| `The review ended blocked.` | a merge; the outcome is blocked. In `body` for any publish whose reason isn't the review |
| `A merge then needs you even when it’s waived.` | the same; `coordinator_waiver` isn't empty |
| `It has {n} commits no review checked.` | a merge that isn't blocked; `unreviewed` isn't empty. In `body` for a blocked merge, and for a publish with a blocked review and any reason, when `request.waived.commits` isn't empty |
| `{base} is protected, and Wiffletree never merges into a protected branch.` | m3 |
| `{base} is protected: it’s this repository’s base.` | a retarget's `asks`, the host's own sentence, for this and its other causes |
| `It asked Wiffletree for your permission.` | a permission |
| `Wiffletree doesn’t know why and can’t check what it says.` | a permission; always true |
| `This project’s coordinator asked for it.` | a repository request; the item's session is its coordinator |
| `The coordinator wants to start one, on {provider}.` | a run waits for the answer. Several: "some" and no provider |
| `This project has no answer yet.` | `evaluator_permission` is unset |
| `A full-desktop run is next in line, and nothing touches your screen until you say so.` | the run holds the screen and has no session |
| `Its parent project sent it on to you.` | `route` is escalated. The project's name is in the note's marked block: a coordinator can name a project |
| `A provider process from an interrupted turn still runs on your Mac.` | the record is the provider's and hasn't ended. Other process: "A process from its work still runs on your Mac." |
| `The agent starts no turn while it runs.` | the record is the provider's |
| `Wiffletree tells you every {n} turns.` | `checkin_human_turns` |
| `The coordinator keeps running.` | a turn-count note |
| `You approved it, but it changed before Wiffletree could do it.` | a check refused it. Other ends: "You approved it, but Git or GitHub refused it." and "You approved it, but it was stopped, and may or may not have happened." with the ask to match |

| Fact | Shown when |
| --- | --- |
| `Review passed for this change.` | the outcome is passed, no waived commits |
| `Review passed.` | the same, with the next line |
| `It’s the same change #{n} merged.` | `request.same_as_ended` |
| `Review passed, except {n} commit no review checked.` | passed; `request.waived.commits` isn't empty |
| `{n} problem still open.` | `open_findings`; "problems" for more. None: "No problem is listed." |
| `{verifier} didn’t check it.` | `unchecked()` isn't empty |
| `Anyone can read {repo}.` | facts say public |
| `{repo} is private.` | facts say it isn't public. No facts: "Whether {repo} is public isn't known." |
| `First push by Wiffletree for this ticket.` | `pushed` and `pull_request` are empty. An agent may have pushed the branch itself, so it doesn't say the branch isn't there |
| `{base} is protected, so afterwards only you can merge #{n}.` | a retarget, or any publish with `request.retargets`, blocked review or not; `ProtectedBranches` protects the new base |
| `It moves #{n} from {base} to {base}.` | a publish with `request.retargets` whose ask doesn't name both bases: an edit of words too, or a blocked review. `pull_request.base` and `request.base` |
| `Not known: why #{n} went there, or whether {base} already has this change.` | EndedPullRequest; merged elsewhere; nothing stores either |
| `Not known: whether {base} already has this change.` | merged into the same base |
| `Not known: who closed #{n}, or why.` | closed |
| `GitHub, last read: {checks}.` | `merging.read`; the host's words for checks and conflict |
| `A newer review started.` | a publish; the ticket's latest cycle isn't `request.cycle`. The acting button is gone |
| `The branch changed since this was asked.` | a publish; the answer's own check found other changes at the worktree's head. The acting button is gone |
| `This wouldn’t ask now.` | a publish; `publish_ask` gives no reason now, though `request.ask` has one |
| `Wiffletree runs nothing here, and your answer doesn’t hold the agent to what’s shown.` | a permission; always true |
| `It’s longer than {n} characters, and the rest can’t be read here or on the Mac.` | the input was cut |
| `This project’s agents can use it at once.` | a repository request; always true of adding one |
| `No Space lists it.` | no Space's list names its identity; else "{Space} lists it." |
| `It wasn’t in Wiffletree when it was asked for.` | no `repository_id` |
| `Kept until you change it or close the project.` | evaluators; always true |
| `A coordinator can’t change it.` | evaluators; always true |
| `It may use {app}, {reason}.` | `sensitive_app` of one of `run.apps`, one line each, in the host's words |
| `It may see and use only these: {apps}.` | `run.apps` |
| `Nobody may use the Mac until it ends.` | a start card |
| `Your answer goes to it at once.` | a question; the session isn't archived |
| `If it’s the agent’s, stop it on the Mac first.` | a leftover-process note |

| What a button does | Shown when |
| --- | --- |
| `sends nothing.` | step is push |
| `opens nothing.` | step is open |
| `The branch stays on GitHub.` | step is open or edit: the push step ended, so `pushed` is the commit |
| `The branch on GitHub already has this commit.` | step is edit, for the same reason |
| `leaves #{n}’s words alone.` | an edit of the words |
| `leaves #{n} on {base}.` | a move |
| `#{n} stays as it is.` | a push to an open pull request |
| `leaves #{n} open and the ticket not accepted.` | a merge |
| `It can be asked again.` | nothing in the host stops a new call |
| `puts the branch on GitHub at this commit: {n} commits, {n} files since its base.` | a push without an open pull request; the numbers are stored, else it ends at "commit" |
| `You’re asked again before a pull request opens.` | `after_push` is open, and `request.ask` is NotAllowed or AlwaysAsk, or the earlier pull request ended |
| `updates #{n} to this commit: {n} commits, {n} files since the last push.` | a push to an open pull request; numbers since `pushed`, else "since its base" |
| `updates #{n} to this commit: {n} commits, {n} files since the last push, and changes its {fields}, without asking again.` | BlockedReview; `request.edits` |
| `pushes {n} commits, {n} files since its base and opens a pull request into {base}, without asking again.` | BlockedReview; `title` is set and no open pull request |
| `opens one from the branch on GitHub.` | step is open |
| `posts the title and description.` | step is open |
| `replaces the {fields} on GitHub.` | an edit of words; the title, the description or both, by which are set |
| `#{n} opens into {base} from then on.` | the same cases as "It moves #{n}" |
| `leaves #{n}’s words and base alone.` | an edit of words and base |
| `opens #{n} into {base} from then on.` | a move |
| `Its reviews then compare with {base}.` | a retarget, which also sets the ticket's base |
| `Nothing is merged.` | every publish and retarget; the host merges only in a merge |
| `merges #{n} and accepts the ticket if it still can.` | a merge. Acceptance runs after it and may refuse |
| `Then moves #{n}, stacked on it, to {base}.` | one for each open ticket `stacked_on` this one whose open pull request's base is its branch. A child that can't be moved is left and reported |
| `If the head, checks or review change first, nothing is merged.` | a merge: "change" is a moved head, failed checks or a new cycle |
| `shows #{n} there.` | `pull_request.url` is on github.com |
| `It answers nothing here.` | the same |
| `tells the agent yes.` | a permission |
| `tells the agent no.` | a permission |
| `If its turn ends first, this expires.` | a permission |
| `changes nothing.` | a repository request |
| `adds it to this project only.` | with a `repository_id` |
| `adds the folder to the workspace and to this project.` | without one |
| `No Space’s list changes.` | adding one never changes a Space |
| `drives a separate copy of the app under test.` | evaluators |
| `You can keep working.` | evaluators |
| `sees and clicks only the apps a run names, on your screen.` | evaluators |
| `Each run waits for your Start.` | evaluators |
| `stops the waiting runs and tells the coordinator evaluators are off.` | evaluators |
| `starts nothing.` | evaluators |
| `The next run asks again.` | dismissing the allow card |
| `The run stays first in line.` | Later |
| `stops this and the project’s queued desktop runs, and tells the coordinator.` | Skip |
| `begins at once.` | Start; at a provider's limit the host refuses and the card stays |
| `Esc on the Mac stops it.` | a desktop run |
| `clears this and answers nothing.` | dismissing a question |
| `clears this.` | a note |
| `The agent may start turns while the process runs.` | dismissing a provider's leftover process |
| `Nothing else changes.` | a note with no consequence |

Privacy: no new data leaves the Mac. A view-only device sees the card with no buttons, as it sees the prompt today. Notifications stay generic.

## The Mac

The desktop draws `card` with the same function for every kind and sends its revision. Against an older host it falls back to `waiting_card`, `merge_card` and its permission and repository cards. It still makes file names in findings links, from their text. The reason is first instead of absent, the rows fold under Details, and the description stays in full above the buttons, as now. Retarget and permission lose the raw paragraph and "Approve once". The evaluator and disk cards keep their own drawing until they have `card`.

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
