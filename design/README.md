# Wiffletree for iPhone: design

Static HTML mockups of the iPhone app, for approval before any UI is built. Open [mockups/index.html](mockups/index.html) in a browser, from `file://` or with `python3 -m http.server` in `design/mockups/`. There is no build step.

- `mockups/styles.css` holds the Tidal tokens, the iPhone frame and the shared iOS components.
- `mockups/mockup.js` adds the icon sprite, the phone's status bar and island, and the Light / Dark / Both switch, which every page has and which is remembered.
- Colours come only from the host repo's `design/themes/wiffletree-tidal.json`. Tints and iOS materials are `color-mix` blends of two tokens. Signal red appears only in the logo joint.
- Every text and background pair used was checked in both variants at 4.5:1 or better. That includes the tints, the filled badges and buttons, the lock-screen notification material and the camera mask. The closest pair is dark accent on its own tint, at 4.55:1. The tickets sheet's status words and blue PR links are 5.31:1 or better on both the sheet and its rows.

## The app's shape

- **No account, one or more paired Macs.** Each Mac is a *host*. With one host the app opens straight into it.
- **Per host, a tab bar:** Projects, Inbox, Usage and Settings. Each tab is a navigation stack. The host name at the top of Projects is a menu that switches hosts.
- **HIG idioms used:** large titles, inset grouped lists, sheets for pairing and adding a Mac, action sheets to confirm removal, swipe actions on rows, a segmented control in the Inbox and the system font throughout.
- **Status is never colour alone.** Every state has a glyph and words, such as On Wi-Fi, Via Tailscale, Verifying · round 2 or 12% left.

## Screens

| # | Page | Screens | What it is |
| --- | --- | --- | --- |
| 1 | [First run](mockups/first-run.html) | Welcome, local network explainer, system prompt, Scan QR code, confirm pairing, paired | Opening the app to a paired Mac. Welcome offers Scan QR code and Try a demo, with the note that away from home it works over Tailscale or any VPN. The explainer comes before the one-shot iOS prompt. The confirm sheet shows the host's name, the short key id and the addresses from the QR code. Paired names the access level and asks for notifications in context. |
| 2 | [Hosts](mockups/hosts.html) | Paired hosts, swipe to remove, unreachable host, add host | Each Mac with how it is reached now (On Wi-Fi, Via Tailscale, Unreachable · last seen), a needs-you badge and the demo host. An unreachable Mac lists the addresses tried and what to check. |
| 3 | [Home](mockups/home.html) | Projects, switch host, agents working | Projects grouped by Space, each with an attention badge, its state in words and the ticket progress bar. A "Need you" card leads to the Inbox, and a row shows the agents working. |
| 4 | [Project](mockups/project.html) | Conversation, dictating, tickets sheet at medium and at large | The coordinator chat with one pinned tickets line at the top, which opens the desktop's tickets panel as a sheet. It has Markdown messages, a folded agent-activity line, an "agents working" bar and a composer with dictation and send. |
| 5 | [Inbox](mockups/inbox.html) | Needs you, answering and dismissing, answered | Questions with the coordinator's choices as buttons, plus a free-text answer. Publish and merge approvals have Deny and Approve. Only questions swipe to Dismiss. Answered history is grouped by day. |
| 6 | [Ticket detail](mockups/ticket.html) | Ticket in review, ticket with a pull request inside the tickets sheet | Pushed inside the tickets sheet. Status in the desktop's words, branch, each review cycle's verdict per verifier and round, blocking findings with location and fix commit, and the pull request's number, state, checks and target. Agents are listed at the end. |
| 7 | [Usage and Settings](mockups/usage-settings.html) | Usage, Settings, host settings and remove | Provider quota bars, showing what is left as the desktop does. App settings cover paired hosts with access level, notification kinds, appearance, the demo host and about. A host's page lets you remove it. Its Notifications section is replaced by page 14. |
| 8 | [Notifications](mockups/notifications.html) | Lock-screen notification, Live Activity, Dynamic Island compact and expanded | "Needs you" reaching a locked phone. The text is generic because it travels through CloudKit. Its lock-screen notification is replaced by page 14; the Live Activity remains an open question. |
| 9 | [Demo mode](mockups/demo.html) | Demo home, demo conversation, demo in Settings | The built-in demo host. Its marker is a small outlined DEMO tag in the focus teal, plus one line on Home that offers pairing. |
| 10 | [Face ID for Control](mockups/face-id.html) (proposal; changed and new screens wait for approval) | Pair again with a new key (a cheaper first step), set up and after the scan, the prompt and each way it fails, recovery by a code, a host's Settings and Forget, no key, an older app, from a notification, the seven notes, the three warnings that the setting changed | Proving it's you before messaging agents, answering or approving, checked by the Mac. One check covers 5 minutes, or less if the app or the host restarts; reading never asks. A prompt appears only after a tap, and never takes the draft. Each screen is marked unchanged, changed or new in a table, with what leads to it and out of it. |
| 11 | [Face ID on the Mac](mockups/face-id-mac.html) (proposal; changed and new screens wait for approval) | The set-up code and allowing the key, the recovery code, requiring Face ID, on with no code, off, on though no one turned it on, Forget, Not required, what is not allowed, the seven notes, as a client of another Mac | The Mac's Remote access page and Inbox. The phone scans a one-time code and says so before you allow its key. A key and a recovery code come before the switch. Terminal has its own key and card. A device without a key reads only unless it is exempted there. Everything can be done over Screen Sharing. |
| 12 | [Pull requests waiting for you](mockups/pull-requests.html) (approved, built) | Part A, a host that sends no answers: Inbox list of what passes, none to show, Home, GitHub check failed, disconnected, what the list leaves out, sheet header at three sizes. Part B, a host that sends them: ready, back from GitHub, Home, tickets sheet, held ticket, ready then stale, a hand check, none to show | Open pull requests into protected branches, across the host's projects, that pass what the phone knows. Nothing is called ready without the coordinator's word for that commit. |
| 13 | [Approval cards](mockups/approval-cards.html) (approved, step 1 built) | The screenshot's case, details, the description, an agent imitating the card. Publish: each reason and step. Merge, retarget, permission, repository, evaluators, questions, Wiffletree's notes. The phone alone, and the Mac | Every item says what is asked, why, what it's for, what could go wrong and what each button does. An agent's words are always marked. |
| 14 | [Notifications through iCloud](mockups/assistant-notifications.html) (approved 16 Dec 2026, not built) | The morning summary, a nudge for one thing and for several, previews hidden, when the iPhone can't open it, a banner, Notification Center, where a tap opens, Settings › Notifications on the iPhone and on the Mac, and what stops them | A summary at 8:00 and bundled nudges from each Mac, saved in your private iCloud and pushed by Apple, with no server of ours. Each Mac has one notification on the lock screen, its newest. Replaces page 8's lock-screen notification and page 7's Notifications section. |

Pages 10 and 11 are a proposal and nothing in them is built. Where the wire contract (`openspec/changes/control-face-id/contract.md` in the wiffletree repository) and an approved screen differed, the screen was drawn again, and waits for Michael with the new ones; the approved ones that still hold are as they were. Changed and new screens are written once, in `mockups/face-id-phone.js` and `mockups/face-id-mac.js`, over `mockups/face-id-parts.js` and `mockups/face-id.css`; page 10's links switch them to the largest text. Their text uses only pairs checked before; the closest is 4.55:1, dark accent on its own tint. The calls in them:

- **No switch before it can go on.** Until a device has a key and a recovery code, the next step and its button are in the switch's place. There is no Skip.
- **"Made", for a recovery code.** The Mac can't tell whether a code is the one it showed, or whether it was kept, so no screen says unused, or when. A used one is to be destroyed: the phone says so once the Mac confirms the recovery, and the Mac with the note.
- **What it doesn't stop is said where it is turned on:** a program on the Mac. No screen says that Face ID protects anything unless the Mac says both required and a key for that device.
- **On though no one turned it on** says why, and the switch turns off there, also with no device and with remote access off. Turning it off asks once, in words that hold in that state. Off that could not be saved is drawn off, with a button to try again where that can work.
- **View only, Remove and Forget ask first on a device with a key,** each in its own words, since its key goes, and its recovery code if it has one. One that could not be saved says what is so now, and what may be so after a restart.
- **The phone's warnings are the contract's words,** on that host's Settings and above each of its conversations, each with its own Dismiss. At the largest text they take at most half of a conversation's screen, and scroll.
- **Nothing that only refuses is offered:** no Set up in a version that can't, or while a change was not saved, and no section at all on a host that doesn't offer Face ID.

Page 12 is approved and built, with its additions in `mockups/pull-requests.css`. Both parts show only what passes (call 23). The rule, its wrong cases and the host field are in [pull-requests.md](pull-requests.md). Its text pairs were checked in both variants; the closest is 4.55:1, dark accent on its own tint.

Page 13 is approved, with step 1 built and the rest not, and its additions in `mockups/approval-cards.css`. Its cards are written once in `mockups/approval-cards.js` and drawn at 375 and 393 points and at the default and largest text, by the page's links. The wording's rules, the host field and what is missing are in [approval-cards.md](approval-cards.md). Its text pairs were checked in both variants; the closest is 4.55:1, dark accent on its own tint.

Page 14 and its five decisions were approved by Michael on 16 Dec 2026, as recommended; nothing of it is built. Its additions are in `mockups/assistant-notifications.css`, and its screens are written once in `mockups/assistant-notifications.js`; its links switch the phones to the largest text. What is sent and when, how the Mac writes to iCloud, the privacy rules and the decisions are in [notifications.md](notifications.md). It replaces call 9: a notification may name the Mac, the project and a pull request's number, and only because its text is sealed with a key only the paired iPhone has.

## Design calls made overnight, to confirm

These were decided so the mockups could be finished. Each one is easy to change.

1. **The tab bar has four tabs: Projects, Inbox, Usage and Settings.** Hosts is not a tab. It is reached from the host-name menu and from Settings, because most people have one Mac. Is that right, or should Hosts be the root when there are two or more?
2. **The Inbox spans all projects on the host.** It does not span all hosts. Other hosts' counts appear in the host menu and on the Hosts list. Should there be one Inbox across every paired Mac?
3. **Coordinator messages are full-width Markdown with a small avatar, like the desktop. Your messages are right-hand bubbles.** iMessage-style bubbles for both sides would read worse for long Markdown.
4. **Agent-to-agent traffic folds into one activity line per burst,** which expands to show the messages. This mirrors the desktop's "2 agent messages, 1 notice" line.
5. **Dictation is shown as our own mic button in the composer,** using on-device speech recognition with a live waveform. The alternative is the keyboard's own dictation key, which needs no microphone or speech permission. Our button is quicker to reach, but it adds two permission prompts.
6. **Agents are read-only on iPhone.** The phone can view who is working, but stopping, restarting and changing models stay on the Mac. Should Stop at least be available?
7. **Merging into a protected branch opens GitHub.** Only an unprotected merge, such as one into a feature branch, is approved in the Inbox, matching "only the human merges into a protected branch".
8. **An answer sends at once, with no Undo.** Answering wakes the asker immediately on the host, so the app does not pretend it can take an answer back. A short send delay, like Mail's Undo Send, would be possible but is not drawn. Only questions can be dismissed; the host has no Dismiss for approvals or permissions, which are approved or denied.
9. **Replaced by page 14 (approved 16 Dec 2026).** A notification names the Mac, the project, the repository and pull request number and the kinds and counts, never the question itself, and its text is sealed in iCloud ([notifications.md](notifications.md)).
10. **Notifications are asked for on the Paired screen,** not at first launch.
11. **The demo marker is a teal outlined tag, not a banner on every screen.** The one-line strip on Home disappears after a Mac is paired. The demo host stays in Hosts unless hidden in Settings.
12. **Connection names:** "On Wi-Fi", "Via Tailscale" (or "Via VPN" when the address is not a Tailscale one) and "Unreachable · last seen …".
13. **Access level is shown, not chosen, on the phone.** The confirm screen says what the Mac granted, and changes happen on the Mac. This assumes the Mac picks Control or View only at pairing.

### Tickets and pull requests

From using the app: in the pinned ticket list it was hard to tell a ticket with a pull request from one without. A Tickets tab was drawn and turned down; these calls follow Michael's review.

14. **No Tickets tab.** The tab bar stays Projects, Inbox, Usage and Settings, and Usage keeps its tab. Tickets stay with their project, in its conversation, as on the desktop.
15. **The pinned card is one line:** "Tickets · 3 in progress, 4 done", in the desktop's summary words ("4 done" alone when nothing is in progress, "3 in progress" alone when nothing is done). When a ticket waits on you it adds "1 needs you" in yellow with a question glyph. The phase, the progress bar and the moving ticket's line are gone; the line saves the space they took.
16. **Tapping the line opens a sheet with medium and large detents,** mirroring the desktop's pinned panel. It opens at medium with the done tickets folded under "› 4 done"; dragging up to large shows more, and "4 done" unfolds when tapped. The header is "Tickets · 3 in progress, 4 done" with "Live from Wiffletree" on the right. A row's PR link opens GitHub; the rest of the row pushes Ticket detail inside the sheet, with Tickets to go back.
17. **The desktop's own words and colour roles,** from `ticket_table.rs` and `ticket_state_color` in `crates/workspace-desktop`:

    | Ticket state | Status word | Colour |
    | --- | --- | --- |
    | `planned` | Planned | subtle |
    | `assigned` | Assigned | focus |
    | `ready_for_testing` | Ready for testing | focus |
    | `verifying` | Verifying, or "Verifying · round N" while a cycle runs | subtle |
    | `passed` | Passed | green |
    | `failed` | Failed | red |
    | `blocked` | Blocked | red |
    | `completed` | Completed | focus |
    | `accepted` | Accepted | green |
    | `closed` | Closed | subtle |

    The pull request reads "#212 open", "#12 draft", "#207 merged" or "#203 closed", underlined in the link colour (Tidal blue, as the desktop sets `link` to blue) with "↗" after it; before there is one, "Not published" in subtle grey. The phone puts each row on two lines, the title and then the status word and PR link, because the desktop's three columns leave a phone about 20 characters of title. The arrow keeps the link's full colour, where the desktop dims it to 70%, so it passes contrast.
18. **Which tickets are listed, as on the desktop.** In progress: every open ticket (not accepted or closed) except a planned one with no open pull request, whose work has not started. Done: accepted and closed tickets, counted from the tickets the coordinator owns.
19. **A ticket in review with an open pull request shows its own state.** The status word is always the ticket's state and the PR link is its own column, so a ticket verifying after it was published reads "Verifying · round 1" beside "#215 open ↗". An accepted ticket whose pull request is still open sits under done with "#212 open ↗".
20. **"Needs you" is the phone's one addition to the panel.** A ticket needs you when its `publishing.waiting` (a publish) or `merging.stage.item` (a merge) names an open Inbox item; the host already links both. Call 29 adds a third cause, a ready pull request. The phone's `Ticket` decodes `merging` but not yet `publishing`. The mark sits after the title, and on the folded "4 done" row when a done ticket needs you, so an accepted ticket waiting to merge is not hidden.
21. **Ticket detail uses the same words and colours.** Its status chip is grey for Verifying (it was yellow), and its pull request reads "#212 open". The app's `stateLabel` differs from the desktop in two tones, Verifying (yellow) and Completed (green); building this should follow the table above.

### Pull requests waiting for you

Approved by Michael, and built; the reasons are in [pull-requests.md](pull-requests.md). Part A shows with a host that doesn't send its answers, part B with one that does.

22. **"Ready" is the coordinator's word, for one commit and base.** Open, green and mergeable can say "not yet", never "ready". With no word no screen calls it ready. The host sends its answer, and the Inbox shows only what it answers ready. No button on the phone says Merge: it opens the pull request on GitHub.
23. **Ship the list first, without the word, and show only what passes.** "Only you can merge" needs no host change. It shows a pull request only when its latest review and checks passed, nothing else known speaks against it, its repository was just checked and the phone is connected ([the rule](pull-requests.md#what-part-a-shows)). It stays out of the badge and uses no green, because nobody has called anything ready. One a coordinator is holding can show with a host that doesn't send its answers. With none it says "No pull request to show." One line says what can't be checked, and "What this list leaves out" opens a sheet with the rest. A quiet row on Home, with the count or that line, is enough until then. It replaces a first version that also listed what was known against merging, under "Don't merge yet", which Michael turned down: it showed something and said it wasn't ready. Part A doesn't read the archive ([why](pull-requests.md#part-a-does-not-read-the-archive)): a finished ticket's pull request known only by number isn't shown, and the sheet counts the finished tickets that aren't read.
24. **The host works out the answer, for the desktop too.** Its list must be small and hold everything a row shows, finished tickets included: part B must not need the archive. The desktop's "Merge on GitHub" group uses open, review passed and protected base, which would offer a held pull request.
25. **Failed checks and conflicts are the coordinator's.** The Inbox doesn't show them; they stay on their project's tickets, outside the badge.
26. **A read that isn't known to be fresh takes ready away.** Freshness is per pull request: a repository's check can succeed without reading or saving one. The host needs a field for it. Until then part A goes by the repository's check, hides what it can't check, and says in its sheet that a row may have changed since. Part B goes by each pull request's own read. The sheet counts the finished tickets the host no longer checks. "None found" isn't built, as a pull request that isn't ready would show by its absence. No screen says that nothing waits.
27. **The tickets sheet's header drops "Live from Wiffletree"** (it replaces that part of call 16) and stacks or wraps when one line doesn't fit. The pinned line wraps too, rather than cutting its counts (it replaces "one line" in call 15). Both gain the desktop's newer "in review" count, taken out of "in progress" (it replaces the summary words of call 15 and the in-progress count of call 18; which tickets are listed doesn't change). Rows gain its "In review" status, in focus, which call 17's table lacks (it replaces "always the ticket's state" in call 19 for a ticket the desktop reads as in review). In part B a row may have a third line saying why it is or isn't ready (it replaces "two lines" in call 17).
28. **A mark names why and what lifts it, and goes stale loudly.** A merge, a passed re-check or your hand check lifts a hold. Any new head, base or review, or a lift happening, turns the mark to "Look again", which wakes the coordinator and is never ready. A hand check is an Inbox question. A hold also stops `merge_ticket`.
29. **A ready pull request needs you, in part B only.** Its ticket gets the "needs you" mark, in the sheet and on the pinned line, and it counts once in the Inbox badge, in Home's Need you card and in its project's badge. It stops when GitHub says merged or closed, or when it is no longer ready. This gives call 20 a third cause, with no Inbox item (it replaces "names an open Inbox item" there for that cause). Held, Look again and Not said add none of these.

### Approval cards

Approved by Michael on 29 Nov 2026, in [approval-cards.md](approval-cards.md). They replace page 5's publish and merge cards. Step 1, call 36, is built.

30. **A card reads in one order: the ask, why you're asked, what it's for, what could go wrong, what each button does, the description, details, the buttons.** At the default text size the ask and the reason are on the first screen at both widths. At the largest the whole ask is on the first screen at 393 points; at 375 by 667 some asks run past it, and the rest scrolls at both.
31. **The host writes the reason and the consequences,** in a field the phone and the Mac both draw. A sentence shows only while its stored facts are true, and an answer names the card that was read, so one that changed is refused and shown again. An agent's words are only ever in a marked block, with who wrote them only where that is stored. The phone never works out a reason.
32. **The buttons say what they do,** such as "Don't open" and "Open pull request" (it replaces Deny and Approve in page 5). At accessibility sizes they stack, with the acting button last.
33. **Nothing a decision needs is only in Details.** Public, first time, unreviewed, blocked, checks and open findings are above.
34. **A permission too long to show has no Allow.**
35. **Wiffletree's own notes say "From Wiffletree" and have their own button,** not the coordinator's name and a text field. A button with a consequence says it, and such a note doesn't swipe to Dismiss (it replaces "only questions can be dismissed" in call 8 for notes).
36. **Ship the phone's own step first:** a publish's or merge's first line as the ask, the rest of the prompt marked whole, and the description. It has no reason, and its buttons stay Deny and Approve, or Merge.

## Open questions

- **Live Activity updates without a server of ours.** ActivityKit updates a Live Activity remotely only through APNs push-to-update tokens, which need a sender holding our APNs key. CloudKit subscriptions cannot update a Live Activity. Without a sender, the activity can change only while the app runs or gets background time, so it can go stale. Options are to drop the Live Activity from v1, accept it updating only on alert taps and background refresh, or revisit the tiny stateless sender from the research brief.
- **The pairing key check.** The confirm sheet shows a short key id "to match the one under the QR code on your Mac". That needs the desktop's Connect a phone panel to show the same id. If the QR code is trusted as it stands, the row can go.
- **A device-name field.** The phone sends a normalised device name ("Michael's iPhone"). Should the user be able to edit it at pairing?
- **Pairing without a camera.** Some cases have no camera available, such as the Simulator or a denied permission. The `code` method is not planned for iPhone, so a denied camera leaves no way to pair. Should there be a paste-the-payload fallback, or does Settings › Camera suffice?
- **A sleeping Mac.** The Unreachable screen asks "Is the Mac awake?". Whether remote access keeps the Mac awake is still undecided on the host side.
- **iPad.** These are iPhone-only. An iPad layout would use a sidebar (hosts and projects) with the conversation in the detail pane.
- **Dimming behind the medium sheet.** Drawn dimmed, as a sheet usually is. Leaving the conversation undimmed at medium would let you keep reading while the tickets are open.
- **A cross-host or cross-project view of what waits on you.** Settled as no Tickets tab (call 14). Page 12 has pull requests into protected branches in the Inbox, across a host's projects. Other hosts show only in the host menu's count.
