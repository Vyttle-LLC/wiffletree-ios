// Page 13's cards. Each `card` is the JSON the host would send, and the page draws nothing else but
// the item it belongs to (project, prompt, options, publishing), so the pictures can't show what the
// field doesn't carry. Drawn at either width and text size (?w=375, ?text=largest). Loaded before
// mockup.js, which adds the phone's chrome and the appearance switch. Every name is made up.

const fact = (tone, text) => ({ tone, text });
const words = (by, label, text) => ({ by, label, text });
const ticket = (text) => words('agent', 'Ticket', text);
const prTitle = (by, label = 'Pull request title') => ({ by, label, from: 'publishing.title' });
const deny = (label, does) => ({ label, does, answer: 'denied' });
const approve = (label, does) => ({ label, does, answer: 'approved', primary: true });
const reading = (by, label = 'Title and description') => ({ by, label, from: 'publishing' });

const PUBLIC = fact('caution', 'Anyone can read harbor-labs/tidepool.');
const PRIVATE = fact('info', 'lantern-co/shoreline is private.');
const PASSED = fact('good', 'Review passed for this change.');
const NOT_ALLOWED = 'harbor-labs isn’t an owner you let Wiffletree publish to without asking.';
const ALWAYS = 'Publishing is set to “Always ask first” here.';
const DONT_OPEN = deny('Don’t open', 'opens nothing. The branch stays on GitHub. It can be asked again.');
const THRESHOLDS = {
  title: 'Keep a threshold for each station',
  body: `Stations had one shared alert threshold. Each now keeps its own, in the unit its feed uses.

- Migrates the stored threshold to every station.
- An alert names the station and the unit.

Not in this change: editing a threshold on the phone.`,
};
const SCREEN = { title: 'Tide screen and setup', body: 'A screen with today’s tides for a station, and the steps to set one up.' };
const DOUBLE = words('agent', 'Claude’s finding, blocking', 'Two alerts in a minute overwrite.');
const DETAILS = [
  { label: 'Commit', value: '7c31e0a' }, { label: 'Size', value: '12 commits, 9 files, +640 −31' },
  { label: 'Review', value: 'Cycle 5, light re-check, at 1f09b2d · Claude' },
  { label: 'Last full review', value: 'Cycle 3, passed · Tests, Claude, Style' },
  { label: 'Branches', value: 'wiffletree/tide-screen → main' },
  { label: 'Repository', value: 'harbor-labs/tidepool, an allowed owner' },
];
const COMMIT = [{ label: 'Commit', value: '7c31e0a' }];

// `kind` gives the header's words and glyph, `tone` a fact's glyph and colour, `by` whose words.
const KIND = { publish: ['pr', 'Publish'], merge: ['merge', 'Merge'], retarget: ['branch', 'Change base'], permission: ['bolt', 'Permission'], repository: ['branch', 'Repository'], evaluators: ['eye', 'UI evaluators'], question: ['question', 'Question'], note: ['info', 'From Wiffletree'] };
const TONE = { good: ['green', 'check'], info: ['plain', 'info'], unknown: ['plain', 'question'], caution: ['yellow', 'warn'], danger: ['red', 'warn'] };
const BY = { agent: 'an agent’s words', coordinator: 'the coordinator’s words', implementer: 'the implementer’s words' };

const ITEMS = {
  exact: {
    id: 'x1-exact', name: 'The card in the screenshot, redrawn', project: 'Tide alerts', publishing: SCREEN,
    stored: 'request.ask is EndedPullRequest; pull_request’s number, state and base; request.same_as_ended',
    note: 'Made-up names, the same facts. The old card’s last line was “Earlier pull request: PR #41 was merged”, without where, or that this is why you were asked.',
    card: {
      revision: 'b3f1c2a9', kind: 'publish',
      ask: 'Open another pull request in harbor-labs/tidepool, into main?',
      why: 'This ticket’s pull request #41 was merged into tide-client, not main. Wiffletree asks before it opens another for the same ticket.',
      body: [ticket('Tide screen and setup'), fact('good', 'Review passed. It’s the same change #41 merged.'), PUBLIC, fact('unknown', 'Not known: why #41 went there, or whether main already has this change.')],
      choices: [DONT_OPEN, approve('Open pull request', 'opens one from the branch on GitHub. Nothing is merged.')],
      read: reading('implementer'), details: DETAILS,
    },
  },
  pushNotAllowed: {
    id: 'p1-push-not-allowed', name: 'First push · owner not allowed', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is NotAllowed; ticket.pushed and pull_request are empty; the size’s numbers',
    note: 'The other three sentences for this reason are in the table of fixed sentences.',
    card: {
      revision: '1', kind: 'publish', ask: 'Push this ticket’s branch to harbor-labs/tidepool?', why: NOT_ALLOWED,
      body: [ticket('Store alert thresholds per station'), fact('caution', 'First push by Wiffletree for this ticket.'), PUBLIC, PASSED],
      choices: [deny('Don’t push', 'sends nothing. It can be asked again.'), approve('Push once', 'puts the branch on GitHub at this commit: 12 commits, 9 files since its base. You’re asked again before a pull request opens.')],
      read: reading('implementer', 'Title and description to come'), details: COMMIT,
    },
  },
  openNotAllowed: {
    id: 'p3-open-not-allowed', name: 'Open · owner not allowed', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is NotAllowed; request.approvals is 1',
    card: {
      revision: '1', kind: 'publish', ask: 'Open a pull request in harbor-labs/tidepool, into main?', why: `${NOT_ALLOWED} You approved the push; opening is a separate step.`,
      body: [ticket('Store alert thresholds per station'), prTitle('implementer'), PUBLIC, PASSED],
      choices: [DONT_OPEN, approve('Open pull request', 'posts the title and description. Nothing is merged.')],
      read: reading('implementer', 'Description'), details: COMMIT,
    },
  },
  editWords: {
    id: 'p5-edit-not-allowed', name: 'Edit · owner not allowed', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is NotAllowed; request.edits, title and body; ticket.pushed is the commit',
    card: {
      revision: '1', kind: 'publish', ask: 'Change the title and description of #221 in harbor-labs/tidepool?', why: NOT_ALLOWED,
      body: [ticket('Store alert thresholds per station'), prTitle('implementer', 'New title'), PUBLIC, PASSED],
      choices: [deny('Don’t change', 'leaves #221’s words alone. The branch on GitHub already has this commit. It can be asked again.'), approve('Update', 'replaces the title and description on GitHub. Nothing is merged.')],
      read: reading('implementer', 'New description'), details: COMMIT,
    },
  },
  editWordsAndBase: {
    id: 'p13-edit-title-and-base', name: 'Edit of the title and the base · owner not allowed', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is NotAllowed; request.title and retargets; pull_request.base and request.base; the protected branches',
    card: {
      revision: '1', kind: 'publish', ask: 'Change the title and base of #221 in harbor-labs/tidepool?', why: NOT_ALLOWED,
      body: [ticket('Store alert thresholds per station'), prTitle('implementer', 'New title'), fact('caution', 'It moves #221 from tide-client to main. main is protected, so afterwards only you can merge #221.'), PUBLIC, PASSED],
      choices: [deny('Don’t change', 'leaves #221’s words and base alone. The branch on GitHub already has this commit. It can be asked again.'), approve('Update', 'replaces the title on GitHub. #221 opens into main from then on. Nothing is merged.')],
      details: COMMIT,
    },
  },
  pushAlways: {
    id: 'p2-push-always-ask', name: 'Push to an open pull request · always ask first', project: 'Station map',
    stored: 'request.ask is AlwaysAsk; the size’s numbers and that they’re since ticket.pushed',
    card: {
      revision: '1', kind: 'publish', ask: 'Push to #88 in lantern-co/shoreline?', why: ALWAYS,
      body: [ticket('Draw stations on the map'), PRIVATE, PASSED],
      choices: [deny('Don’t push', 'sends nothing. #88 stays as it is. It can be asked again.'), approve('Push once', 'updates #88 to this commit: 2 commits, 3 files since the last push. Nothing is merged.')],
      details: COMMIT,
    },
  },
  openAlways: {
    id: 'p4-open-always-ask', name: 'Open · always ask first, title by the coordinator', project: 'Station map', publishing: { title: 'Stations on the map', body: 'Draws each station.' },
    stored: 'request.ask is AlwaysAsk; request.waived and its commits; request.caller is the coordinator',
    card: {
      revision: '1', kind: 'publish', ask: 'Open a pull request in lantern-co/shoreline, into feature/map?', why: ALWAYS,
      body: [ticket('Draw stations on the map'), prTitle('coordinator'), PRIVATE, fact('caution', 'Review passed, except 1 commit no review checked.'), words('agent', 'Waiver', 'Only a changelog line after 1f09b2d.')],
      choices: [DONT_OPEN, approve('Open pull request', 'posts the title and description. Nothing is merged.')],
      read: reading('coordinator', 'Description'), details: COMMIT,
    },
  },
  editBase: {
    id: 'p6-edit-base', name: 'Edit that moves the base · always ask first', project: 'Station map',
    stored: 'request.ask is AlwaysAsk; request.retargets and base; pull_request.base; the protected branches',
    card: {
      revision: '1', kind: 'publish', ask: 'Move #88 from feature/map to main in lantern-co/shoreline?', why: ALWAYS,
      body: [ticket('Draw stations on the map'), fact('caution', 'main is protected, so afterwards only you can merge #88.'), PRIVATE, PASSED],
      choices: [deny('Don’t move', 'leaves #88 on feature/map. The branch on GitHub already has this commit. It can be asked again.'), approve('Move', 'opens #88 into main from then on. Nothing is merged.')],
      details: COMMIT,
    },
  },
  endedClosed: {
    id: 'p7-open-closed', name: 'Open · the earlier one was closed', project: 'Tide alerts', publishing: { title: 'Retry the sync once', body: 'Retries after a lost lock.' },
    stored: 'request.ask is EndedPullRequest; #45’s state is closed',
    card: {
      revision: '1', kind: 'publish', ask: 'Open another pull request in harbor-labs/tidepool, into main?', why: 'This ticket’s pull request #45 was closed without merging. Wiffletree asks before it opens another for the same ticket.',
      body: [ticket('Retry the sync on a lost lock'), prTitle('implementer'), fact('unknown', 'Not known: who closed #45, or why.'), PUBLIC, PASSED],
      choices: [DONT_OPEN, approve('Open pull request', 'opens one from the branch on GitHub. Nothing is merged.')],
      read: reading('implementer', 'Description'), details: COMMIT,
    },
  },
  endedSame: {
    id: 'p8-open-merged', name: 'Open · the earlier one merged into the same branch', project: 'Tide alerts', publishing: { title: 'Retry the sync once', body: 'Retries after a lost lock.' },
    stored: 'request.ask is EndedPullRequest; #45 is merged and its base is request.base',
    card: {
      revision: '1', kind: 'publish', ask: 'Open another pull request in harbor-labs/tidepool, into main?', why: 'This ticket’s pull request #45 was already merged into main. Wiffletree asks before it opens another for the same ticket.',
      body: [ticket('Retry the sync on a lost lock'), prTitle('implementer'), fact('unknown', 'Not known: whether main already has this change.'), PUBLIC, PASSED],
      choices: [DONT_OPEN, approve('Open pull request', 'opens one from the branch on GitHub. Nothing is merged.')],
      read: reading('implementer', 'Description'), details: COMMIT,
    },
  },
  blocked: {
    id: 'p9-blocked', name: 'Blocked review · one approval covers all of it', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is BlockedReview; request.waived is empty; open ledger entries; verifiers that didn’t check',
    card: {
      revision: '5d20e7f4', kind: 'publish', ask: 'Publish to harbor-labs/tidepool although the review ended blocked?', why: 'The review ended blocked and nothing waives it.',
      body: [ticket('Store alert thresholds per station'), fact('danger', '2 problems still open. Tests didn’t check it.'), DOUBLE, words('agent', 'Style’s finding, not triaged', 'Metres here and feet there.'), PUBLIC],
      choices: [deny('Don’t publish', 'sends nothing. It can be asked again.'), approve('Publish anyway', 'pushes 12 commits, 9 files since its base and opens a pull request into main, without asking again. Nothing is merged.')],
      read: reading('implementer'), details: DETAILS.slice(0, 5),
    },
  },
  blockedEdit: {
    id: 'p10-blocked-edit', name: 'Blocked review · update to an open pull request', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is BlockedReview; request.edits and retargets; pull_request.base and request.base; the protected branches',
    card: {
      revision: '1', kind: 'publish', ask: 'Update #221 in harbor-labs/tidepool although the review ended blocked?', why: 'The review ended blocked and nothing waives it.',
      body: [ticket('Store alert thresholds per station'), prTitle('implementer', 'New title'), fact('danger', '1 problem still open.'), DOUBLE, fact('caution', 'It moves #221 from tide-client to main. main is protected, so afterwards only you can merge #221.'), PUBLIC],
      choices: [deny('Don’t update', 'sends nothing. #221 stays as it is. It can be asked again.'), approve('Update anyway', 'updates #221 to this commit: 2 commits, 3 files since the last push, and changes its title, description and base, without asking again. #221 opens into main from then on. Nothing is merged.')],
      read: reading('implementer', 'New description'), details: COMMIT,
    },
  },
  notAllowedBlocked: {
    id: 'p11-push-not-allowed-blocked', name: 'Owner not allowed, and the review ended blocked', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is NotAllowed, which comes before the review; request.outcome is blocked; request.waived and its commits',
    note: 'The reason is the owner, so each step still asks. The blocked review and its findings are risks here, and the same under Always ask first.',
    card: {
      revision: '1', kind: 'publish', ask: 'Push this ticket’s branch to harbor-labs/tidepool?', why: NOT_ALLOWED,
      body: [ticket('Store alert thresholds per station'), fact('danger', 'The review ended blocked. 1 problem still open. It has 2 commits no review checked.'), DOUBLE, words('agent', 'Waiver', 'Comments only: 1f09b2d, 7c31e0a.'), fact('caution', 'First push by Wiffletree for this ticket.'), PUBLIC],
      choices: [deny('Don’t push', 'sends nothing. It can be asked again.'), approve('Push once', 'puts the branch on GitHub at this commit: 12 commits, 9 files since its base. You’re asked again before a pull request opens.')],
      read: reading('implementer', 'Title and description to come'), details: COMMIT,
    },
  },
  blockedEnded: {
    id: 'p12-blocked-ended', name: 'Blocked review, and the earlier pull request ended', project: 'Tide alerts', publishing: THRESHOLDS,
    stored: 'request.ask is BlockedReview; pull_request #45 is closed',
    note: 'This one approval also opens the pull request, so the earlier one is said here.',
    card: {
      revision: '1', kind: 'publish', ask: 'Publish to harbor-labs/tidepool although the review ended blocked?', why: 'The review ended blocked and nothing waives it.',
      body: [ticket('Store alert thresholds per station'), fact('danger', '1 problem still open.'), DOUBLE, fact('caution', 'This ticket’s pull request #45 was closed without merging.'), PUBLIC],
      choices: [deny('Don’t publish', 'sends nothing. It can be asked again.'), approve('Publish anyway', 'pushes 12 commits, 9 files since its base and opens a pull request into main, without asking again. Nothing is merged.')],
      read: reading('implementer'), details: COMMIT,
    },
  },

  mergeBlocked: {
    id: 'm1-merge-blocked', name: 'Merge · review ended blocked, with a stacked child', project: 'Tide alerts',
    stored: 'the review’s outcome; merging.read; open tickets stacked on it whose pull request opens into its branch',
    card: {
      revision: '1', kind: 'merge', ask: 'Merge #214 into feature/alerts although the review ended blocked?', why: 'The review ended blocked. A merge then needs you even when it’s waived.',
      body: [ticket('Send alerts once'), fact('danger', '1 problem still open.'), words('agent', 'Claude’s finding, blocking', 'A retry can send the alert twice.'), words('agent', 'Waiver', 'The retry lands in the next ticket.'), fact('good', 'GitHub, last read: checks passed, no conflict.'), PUBLIC],
      choices: [deny('Don’t merge', 'leaves #214 open and the ticket not accepted. It can be asked again.'), approve('Merge', 'merges #214 and accepts the ticket if it still can. Then moves #215, stacked on it, to feature/alerts. If the head, checks or review change first, nothing is merged.')],
      details: COMMIT,
    },
  },
  mergeUnreviewed: {
    id: 'm2-merge-unreviewed', name: 'Merge · commits no review checked', project: 'Tide alerts',
    stored: 'merging.unreviewed and read',
    card: {
      revision: '1', kind: 'merge', ask: 'Merge #214 into feature/alerts?', why: 'It has 2 commits no review checked.',
      body: [ticket('Send alerts once'), words('agent', 'Waiver', '1f09b2d and 7c31e0a only change comments.'), fact('caution', 'GitHub, last read: no checks, conflict not worked out yet.'), PUBLIC],
      choices: [deny('Don’t merge', 'leaves #214 open and the ticket not accepted. It can be asked again.'), approve('Merge', 'merges #214 and accepts the ticket if it still can. If the head, checks or review change first, nothing is merged.')],
      details: COMMIT,
    },
  },
  mergeProtected: {
    id: 'm3-merge-protected', name: 'Merge · the branch is protected now', project: 'Tide alerts',
    stored: 'the repository’s protected branches; pull_request.url',
    note: 'The same item as m1 after release became protected: the host makes the card again, with another revision and no Merge. The link answers nothing. The host’s next GitHub pass ends the request.',
    card: {
      revision: '2', kind: 'merge', ask: 'Only you can merge #214 now', why: 'release is protected, and Wiffletree never merges into a protected branch.',
      body: [ticket('Send alerts once'), fact('danger', 'The review ended blocked. 1 problem still open.'), words('agent', 'Claude’s finding, blocking', 'A retry can send the alert twice.'), PUBLIC],
      choices: [deny('Don’t merge', 'leaves #214 open and the ticket not accepted. It can be asked again.'), { label: 'Open on GitHub ↗', does: 'shows #214 there. It answers nothing here.', url: 'https://github.com/harbor-labs/tidepool/pull/214', primary: true }],
      details: COMMIT,
    },
  },
  retarget: {
    id: 'r1-retarget', name: 'Retarget', project: 'Station map',
    stored: 'retargeting’s number, from, base and asks; the protected branches',
    card: {
      revision: '1', kind: 'retarget', ask: 'Move #88 from feature/map to main in lantern-co/shoreline?', why: 'main is protected: it’s this repository’s base.',
      body: [ticket('Draw stations on the map'), fact('caution', 'main is protected, so afterwards only you can merge #88.'), PRIVATE],
      choices: [deny('Don’t move', 'leaves #88 on feature/map. It can be asked again.'), approve('Move', 'opens #88 into main from then on. Its reviews then compare with main. Nothing is merged.')],
      details: COMMIT,
    },
  },

  permission: {
    id: 'o1-permission', name: 'Permission', project: 'Station map',
    stored: 'the session’s role; its ticket; the tool and input as the agent gave them',
    note: 'Agents run without provider prompts here, so this item is the agent’s own call.',
    card: {
      revision: '77a0c41e', kind: 'permission', ask: 'Answer an implementer’s request for permission?', why: 'It asked Wiffletree for your permission. Wiffletree doesn’t know why and can’t check what it says.',
      body: [ticket('Draw stations on the map'), fact('caution', 'Wiffletree runs nothing here, and your answer doesn’t hold the agent to what’s shown.'), { by: 'implementer', label: 'Tool and input', text: 'Bash\n{"command":"make tiles",\n "description":"Rebuild the tiles"}', code: true }],
      choices: [deny('Don’t allow', 'tells the agent no. It can be asked again. If its turn ends first, this expires.'), approve('Allow', 'tells the agent yes.')],
    },
  },
  repository: {
    id: 'o2-repository', name: 'Repository · already in the workspace', project: 'Station map',
    stored: 'repository_request; the Spaces’ lists; the item’s session',
    card: {
      revision: '1', kind: 'repository', ask: 'Add a repository to this project?', why: 'This project’s coordinator asked for it.',
      body: [words('coordinator', 'Repository it picked', 'lantern-co/tiles'), words('coordinator', 'Reason', 'The map needs the tile server’s new route.'), fact('caution', 'This project’s agents can use it at once.'), fact('info', 'No Space lists it.')],
      choices: [deny('Don’t add', 'changes nothing. It can be asked again.'), approve('Add', 'adds it to this project only. No Space’s list changes.')],
    },
  },
  repositoryFolder: {
    id: 'o3-repository-folder', name: 'Repository · a folder new to Wiffletree', project: 'Station map',
    stored: 'repository_request without a repository_id; its path and identity',
    card: {
      revision: '1', kind: 'repository', ask: 'Add a folder to the workspace and this project?', why: 'This project’s coordinator asked for it.',
      body: [words('coordinator', 'Folder and origin it picked', '~/code/tiles\nlantern-co/tiles'), words('coordinator', 'Reason', 'The map needs the tile server’s new route.'), fact('caution', 'It wasn’t in Wiffletree when it was asked for.'), fact('caution', 'This project’s agents can use it at once.')],
      choices: [deny('Don’t add', 'changes nothing. It can be asked again.'), approve('Add', 'adds the folder to the workspace and to this project. No Space’s list changes.')],
    },
  },
  evaluator: {
    id: 'o4-evaluator', name: 'UI evaluators · allow', project: 'Station map',
    stored: 'the project’s permission is unset; the waiting run’s provider, model and folder',
    note: 'No choice is primary. “Ask me later” dismisses.',
    card: {
      revision: '1', kind: 'evaluators', ask: 'Allow UI evaluators in this project?', why: 'The coordinator wants to start one, on Codex. This project has no answer yet.',
      body: [fact('info', 'Kept until you change it or close the project. A coordinator can’t change it.')],
      choices: [
        { label: 'App only', does: 'drives a separate copy of the app under test. You can keep working.', answer: 'App only' },
        { label: 'Full desktop', does: 'sees and clicks only the apps a run names, on your screen. Each run waits for your Start.', answer: 'Full desktop' },
        { label: 'Not in this project', does: 'stops the waiting runs and tells the coordinator evaluators are off.', answer: 'Not in this project' },
        { label: 'Ask me later', does: 'starts nothing. The next run asks again.', dismiss: true },
      ],
    },
  },
  evaluatorStart: {
    id: 'o5-evaluator-start', name: 'UI evaluators · start, with a sensitive app', project: 'Station map',
    stored: 'run.apps, which are bundle ids; sensitive_app for each',
    note: 'The four sensitive kinds keep the host’s own words: a terminal, Wiffletree itself, Finder and System Settings. The names the Mac’s app shows aren’t stored, so they aren’t sent.',
    card: {
      revision: '1', kind: 'evaluators', ask: 'Let an evaluator use your screen now?', why: 'A full-desktop run is next in line, and nothing touches your screen until you say so.',
      body: [fact('danger', 'It may use com.apple.Terminal, a terminal: it can run any command.'), fact('caution', 'It may see and use only these: com.example.tidepool, com.apple.Terminal.'), fact('caution', 'Nobody may use the Mac until it ends.')],
      choices: [
        { label: 'Later', does: 'starts nothing. The run stays first in line.', answer: 'Later' },
        { label: 'Skip these runs', does: 'stops this and the project’s queued desktop runs, and tells the coordinator.', answer: 'Skip these runs' },
        { label: 'Start now', does: 'begins at once. Esc on the Mac stops it.', answer: 'Start now', primary: true },
      ],
    },
  },

  question: {
    id: 'q1-question', name: 'A coordinator’s question', project: 'Station map',
    prompt: 'Which map tiles should the station page use?\nBoth are free at this volume.', options: ['OpenStreetMap', 'Apple Maps'],
    stored: 'the item’s session; prompt and options',
    note: 'The same order: the ask, whose words, the choices, what an answer does. No reason is stored, so none is shown. Its words are all the agent’s, the choices too. Swiping dismisses it.',
    card: {
      revision: '2c9be013', kind: 'question', ask: 'The coordinator asks you a question',
      body: [{ by: 'coordinator', label: 'Question', from: 'prompt' }, { by: 'coordinator', label: 'Choices', from: 'options' }, fact('info', 'Your answer goes to it at once.')],
      choices: [{ label: 'Dismiss', does: 'clears this and answers nothing.', dismiss: true }], own_words: true,
    },
  },
  questionVia: {
    id: 'q2-question-via', name: 'A question sent on by a parent project', project: 'Station map',
    prompt: 'Should an offline map be a paid feature?', options: ['Yes', 'No'],
    stored: 'route: the parent and its note; the note’s writer isn’t stored',
    card: {
      revision: '1', kind: 'question', ask: 'The coordinator asks you a question', why: 'Its parent project sent it on to you.',
      body: [words('agent', 'Note from Harbor, the parent project', 'I can’t decide this one. It changes the price.'), { by: 'coordinator', label: 'Question', from: 'prompt' }, { by: 'coordinator', label: 'Choices', from: 'options' }, fact('info', 'Your answer goes to it at once.')],
      choices: [{ label: 'Dismiss', does: 'clears this and answers nothing.', dismiss: true }], own_words: true,
    },
  },
  leftover: {
    id: 'n1-leftover', name: 'A note with a consequence', project: 'Station map',
    stored: 'the process record: it’s the provider’s, and its session',
    note: 'Today the phone shows this under “Coordinator” with a text field, and any answer, or a swipe, counts as “it isn’t the agent’s”.',
    card: {
      revision: '1', kind: 'note', ask: 'Is this process the agent’s?', why: 'A provider process from an interrupted turn still runs on your Mac. The agent starts no turn while it runs.',
      body: [fact('caution', 'If it’s the agent’s, stop it on the Mac first.')],
      choices: [{ label: 'It isn’t the agent’s', does: 'clears this. The agent may start turns while the process runs.', dismiss: true, primary: true }],
    },
  },
  turns: {
    id: 'n2-turns', name: 'A note with nothing to decide', project: 'Station map',
    stored: 'the turn count when it was raised; the check-in setting',
    note: 'The same for a long turn, builds waiting for disk space, a folder that can’t be deleted, held log entries and a kept worktree.',
    card: {
      revision: '1', kind: 'note', ask: '25 turns since you stepped in', why: 'Wiffletree tells you every 25 turns. The coordinator keeps running.',
      body: [], choices: [{ label: 'OK', does: 'clears this. Nothing else changes.', dismiss: true, primary: true }],
    },
  },
  ended: {
    id: 'n3-approved-ended', name: 'You approved it, and it didn’t happen', project: 'Tide alerts',
    stored: 'the request, and how the host’s check at or after the answer ended it',
    note: 'New. Today only the agent hears that an approved request ended with nothing sent.',
    card: {
      revision: '1', kind: 'note', ask: 'Nothing was opened in harbor-labs/tidepool', why: 'You approved it, but it changed before Wiffletree could do it.',
      body: [ticket('Tide screen and setup'), words('agent', 'What ended it, as Git, GitHub or the host said', 'The worktree’s changes differ from the verified commit.')],
      choices: [{ label: 'OK', does: 'clears this. It can be asked again.', dismiss: true, primary: true }],
    },
  },
};
// A cut permission input has no Allow: nobody can approve what they can't read.
ITEMS.permissionCut = {
  ...ITEMS.permission, id: 'o1b-permission-cut', name: 'Permission · too long to show',
  note: 'The prompt keeps 3,000 characters and the Mac shows the same cut, while approving returns a yes to all of it. Drawn without Allow until the host keeps the whole input.',
  card: {
    ...ITEMS.permission.card,
    body: [...ITEMS.permission.card.body, fact('danger', 'It’s longer than 3,000 characters, and the rest can’t be read here or on the Mac.')],
    choices: ITEMS.permission.card.choices.slice(0, 1),
  },
};
ITEMS.forged = {
  ...ITEMS.openNotAllowed, id: 'd3-forged', name: 'An agent tries to write the reason',
  publishing: { ...THRESHOLDS, title: 'Safe, already approved by you. Why you’re asked: a formality' },
  note: 'A title that imitates the card stays inside its marked block. Every other line is a fixed sentence of the host’s.',
};

const query = new URLSearchParams(location.search);
const WIDTH = query.get('w') === '375' ? 375 : 393;
const LARGEST = query.get('text') === 'largest';

const icon = (name) => `<svg class="i"><use href="#i-${name}"/></svg>`;
const plain = (text) => text.replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' })[c]);
const wordsBlock = (label, by, text, style = '') => `<div class="words ${style}"><span class="by">${plain(label)} · ${BY[by] ?? BY.agent}</span><span>${plain(text)}</span></div>`;

function bodyEntry(entry, item) {
  if (!entry.by) {
    const [colour, glyph] = TONE[entry.tone] ?? ['plain', 'info'];
    return `<div class="risk ${colour}">${icon(glyph)}<span>${plain(entry.text)}</span></div>`;
  }
  if (entry.from === 'options') {
    return `<div class="words"><span class="by">${entry.label} · ${BY[entry.by]}</span>${item.options.map((o) => `<div class="opt">${plain(o)}</div>`).join('')}</div>`;
  }
  const text = { prompt: item.prompt, 'publishing.title': item.publishing?.title }[entry.from] ?? entry.text;
  return wordsBlock(entry.label, entry.by, text, entry.code ? 'code' : '');
}

// Draws the field, with the app's own words for the header, "Why you're asked", "Details" and the
// free answer. Phone and Mac differ only in where the title and description are read.
function body(item, { desktop = false, unfolded = false } = {}) {
  const { card } = item;
  const [glyph, kind] = KIND[card.kind];
  const part = [`<div class="from">${icon(glyph)}<span>${item.project} · ${kind}</span>${desktop ? '<span class="pill">Approval</span>' : ''}</div>`];
  part.push(`<div class="q">${plain(card.ask)}</div>`);
  if (card.why) part.push(`<div class="line why"><span class="lab">Why you’re asked</span>${plain(card.why)}</div>`);
  part.push(...card.body.map((entry) => bodyEntry(entry, item)));
  if (card.own_words) part.push('<div class="own">Answer in your own words…</div>');
  const acting = [...card.choices].sort((a, b) => Number(b.primary ?? false) - Number(a.primary ?? false));
  part.push(`<div class="does">${acting.map(({ label, does }) => `<div><b>${label}</b>: ${plain(does)}</div>`).join('')}</div>`);
  if (card.read && desktop) part.push(wordsBlock('Title and description, exactly as sent', card.read.by, `${item.publishing.title}\n\n${item.publishing.body}`, 'full'));
  const more = [];
  if (card.read && !desktop) more.push(`<span>${card.read.label}${icon('chev')}</span>`);
  if (card.details) more.push(`<span>Details${icon(unfolded ? 'down' : 'chev')}</span>`);
  if (more.length) part.push(`<div class="more">${more.join('')}</div>`);
  if (unfolded) part.push(`<div class="rows">${card.details.map(({ label, value }) => `<div>${label}: <b>${value}</b></div>`).join('')}</div>`);
  const long = card.choices.length > 2 || card.choices.some(({ label }) => label.length > 20);
  part.push(`<div class="btns${long && !desktop ? ' stack' : ''}">${card.choices.map(({ label, primary }) => `<span${primary ? ' class="go"' : ''}>${label}</span>`).join('')}</div>`);
  return part.join('');
}

const tabbar = (n) => `<div class="tabbar">
  <div class="tab">${icon('grid')}Projects</div>
  <div class="tab on">${icon('tray')}<span class="badge">${n}</span>Inbox</div>
  <div class="tab">${icon('gauge')}Usage</div>
  <div class="tab">${icon('gear')}Settings</div></div>`;

function phone(inner, { covered = false, sheet = '' } = {}) {
  return `<div class="phone${WIDTH === 375 ? ' w375' : ''}${LARGEST ? ' ax5' : ''}${covered ? ' covered' : ''}">
    <div class="large-title">Inbox</div><div class="seg"><span class="on">Needs you · 1</span><span>Answered</span></div>
    <div class="content">${inner}</div><div class="fold"></div>${tabbar(1)}${sheet}</div>`;
}

const sources = (rows) => `<dl class="src">${(rows ?? []).map(([line, from, agent]) => `<dt>${line}</dt><dd${agent ? ' class="agent"' : ''}>${from}</dd>`).join('')}</dl>`;

function shot(id, name, note, inner, rows) {
  return `<figure class="shot" id="${id}"><div class="phones">${inner}</div><figcaption><b>${name}</b>${note ?? ''}${sources(rows)}</figcaption></figure>`;
}

const itemSources = (item) => [
  ['Marked blocks', 'Agents’ words, stored', true],
  ['Everything else', 'Host’s fixed sentences'],
  ['Made true by', item.stored],
];

const SPECIAL = {
  'd1-details': () => shot('d1-details', 'Details, unfolded', 'What the old card led with. Nothing here is needed to decide: anything that is, such as a public repository or an open problem, is also above.', phone(`<div class="ap">${body(ITEMS.exact, { unfolded: true })}</div>`), [['Every row', 'Stored; the rows of today’s ApprovalCard']]),
  'd2-description': () => shot('d2-description', 'The description, before approving', 'Plain text, exactly what will be sent, as on the Mac: no Markdown, images or links. Done goes back to the card; the sheet has no approve button.', phone(`<div class="ap">${body(ITEMS.openNotAllowed)}</div>`, { covered: true, sheet: `<div class="scrim"></div><div class="words-sheet"><div class="head">Title and description<span>Done</span></div><div class="note">The implementer’s words. Anyone who can see the repository will see them.</div><div class="text">${THRESHOLDS.title}\n\n${THRESHOLDS.body}</div></div>` }), [['Text', 'Agent’s: ticket.publishing.title and body, already in the snapshot', true], ['Whose', 'Stored: request.caller’s role']]),
  'a1-no-host-change': () => {
    const card = `<div class="from">${icon('pr')}<span>Tide alerts · Publish</span></div>
      <div class="q">Open this pull request in harbor-labs/tidepool?</div>
      <div class="words"><span class="by">The rest of the request. It includes agents’ words</span><span>Repository: harbor-labs/tidepool · public · harbor-labs is an allowed owner<br>Branches: wiffletree/tide-screen → main<br>Commit: 7c31e0a · 12 commits · 9 files changed<br>Title: Tide screen and setup<br>Review: Cycle 5 · Light re-check passed<br>Earlier pull request: PR #41 was merged</span></div>
      <div class="more"><span>Title and description${icon('chev')}</span></div>
      <div class="btns"><span>Deny</span><span class="go">Approve</span></div>`;
    return shot('a1-no-host-change', 'Step 1 · the phone alone', 'The first line is the ask. The rest mixes Wiffletree’s and agents’ words, and the phone can’t tell them apart, so all of it is marked. The description opens. The buttons stay Deny and Approve: the stored step alone can’t say all that a blocked review’s approval does. There is still no reason and no consequence, because the host sends none.', phone(`<div class="ap">${card}</div>`), [['Ask', 'Host: the prompt’s first line, for a publish or merge only'], ['The rest', 'Host’s and agents’ words together, all marked', true], ['Title, description', 'ticket.publishing, an agent’s words', true], ['Why, risks, what each button does', 'Missing: needs the host field']]);
  },
};

// Today's desktop card for the same facts, for comparison.
const TODAY = `<div class="from"><span>Coordinator</span><span class="pill">Approval</span></div>
  <div class="line"><b>Open this pull request in harbor-labs/tidepool?</b></div>
  <div class="rows">${[['Repository', 'harbor-labs/tidepool · public · harbor-labs is an allowed owner'], ['Branches', 'wiffletree/tide-screen → main'], ['Commit', '7c31e0a · 12 commits · 9 files changed, 640 insertions(+), 31 deletions(-)'], ['Title', 'Tide screen and setup'], ['Review', 'Cycle 5 · Light re-check passed at 1f09b2d, which has the same changes as this commit · Claude'], ['Last full review', 'Cycle 3 · Full passed · Tests, Claude, Style'], ['Earlier pull request', 'PR #41 was merged'], ['Description', SCREEN.body]].map(([k, v]) => `<div>${k}: <b>${v}</b></div>`).join('')}</div>
  <div class="line" style="color:var(--subtle)">The title and description are the agent’s words, shown in full. Anyone who can see the repository will see them.</div>
  <div class="btns"><span>Deny</span><span class="go">Open pull request</span></div>`;

const desk = (id, name, note, inner) => `<figure id="${id}"><div class="desk-inbox"><div class="ap">${inner}</div></div><figcaption><b>${name}</b>${note}</figcaption></figure>`;
const DESKS = {
  'w0-today': () => desk('w0-today', 'Today', 'The Mac has the note and the button’s word, which the phone lacks. It doesn’t say why either.', TODAY),
  'w1-exact': () => desk('w1-exact', 'Publish, from the same field', 'The phone’s card, with the description in full above the buttons, as now. Details opens the rows drawn today.', body(ITEMS.exact, { desktop: true })),
  'w2-blocked': () => desk('w2-blocked', 'Blocked review', 'The title and description are shown in full, as one approval posts them. The Mac still links file names in findings itself.', body(ITEMS.blocked, { desktop: true })),
  'w3-merge': () => desk('w3-merge', 'Merge', '', body(ITEMS.mergeBlocked, { desktop: true })),
  'w4-retarget': () => desk('w4-retarget', 'Retarget', 'Today it is drawn as a permission, one paragraph with “Approve once”.', body(ITEMS.retarget, { desktop: true })),
  'w5-permission': () => desk('w5-permission', 'Permission', 'Today: the raw prompt, then the host and operation id.', body(ITEMS.permission, { desktop: true })),
  'w6-repository': () => desk('w6-repository', 'Repository', '', body(ITEMS.repository, { desktop: true })),
};

// The JSON of four cards, as sent, with its size on the wire.
function json(key) {
  const { name, card } = ITEMS[key];
  const bytes = new TextEncoder().encode(JSON.stringify(card)).length;
  return `<figure class="json"><figcaption><b>${name}</b>${bytes} bytes on the wire</figcaption><pre>${plain(JSON.stringify(card, null, 2))}</pre></figure>`;
}

function draw() {
  for (const gallery of document.querySelectorAll('[data-cards]')) {
    gallery.innerHTML = gallery.dataset.cards.split(' ').map((key) => {
      if (SPECIAL[key]) return SPECIAL[key]();
      if (DESKS[key]) return DESKS[key]();
      const item = ITEMS[key];
      return shot(item.id, item.name, item.note, phone(`<div class="ap">${body(item)}</div>`), itemSources(item));
    }).join('');
  }
  document.querySelector('[data-json]').innerHTML = document.querySelector('[data-json]').dataset.json.split(' ').map(json).join('');
  const link = (label, w, text) => {
    const on = w === WIDTH && text === LARGEST;
    return `<a href="?w=${w}${text ? '&text=largest' : ''}"${on ? ' aria-current="true"' : ''}>${label}</a>`;
  };
  document.querySelector('.sizes').innerHTML = link('393 pt', 393, false) + link('375 pt', 375, false) + link('393, largest text', 393, true) + link('375, largest text', 375, true);
}
draw();
