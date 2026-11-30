// Page 13's cards. Each card is written once here and drawn at either width and text size
// (?w=375, ?text=largest), so the pictures can't disagree. Loaded before mockup.js, which adds the
// phone's chrome and the appearance switch. Every name is made up.

const m = (text) => `<span class="mono">${text}</span>`;
const coordinator = (text) => ({ by: 'For this ticket, in the coordinator’s words', text });
const title = (text) => ({ by: 'Pull request title, the implementer’s words', text });

const PUBLIC = ['yellow', 'eye', 'Anyone can read harbor-labs/tidepool.'];
const PRIVATE = ['plain', 'lock', 'lantern-co/shoreline is private.'];
const PASSED = ['green', 'check', 'Review passed for this change.'];
const AGAIN = 'The agent can ask again.';

// Where each line comes from. "Host" is a fixed sentence the host chooses by a stored fact.
const publishSource = (why) => [
  ['Ask', 'Host, by the stored step and base'],
  ['Why', `Host, by the reason: ${why}`],
  ['For', 'Coordinator’s and implementer’s words, quoted', true],
  ['Risks', 'Host, by GitHub’s facts, the review and the findings'],
  ['Buttons', 'Host, by the step and what follows it'],
];

const CARDS = {
  exact: {
    id: 'x1-exact', name: 'The card in the screenshot, redrawn',
    from: ['pr', 'Tide alerts · Publish'],
    q: 'Open another pull request in harbor-labs/tidepool, into main?',
    why: `This ticket’s pull request #41 was merged into ${m('tide-client')}, not main. Wiffletree asks before it opens another for the same ticket.`,
    words: [coordinator('Tide screen and setup')],
    risks: [['green', 'check', 'Review passed. It’s the same change #41 merged.'], PUBLIC, ['plain', 'question', 'Not known: why #41 went there, or whether main already has this change.']],
    go: ['Open pull request', 'opens one into main from the branch already on GitHub. Nothing is merged.'],
    no: ['Don’t open', `opens nothing. The branch stays on GitHub. ${AGAIN}`],
    read: 'Read title and description', details: true,
    prTitle: 'Tide screen and setup', prBody: 'A screen with today’s tides for a station, and the steps to set one up.',
    note: 'Made-up names, the same facts. The reason was in the old card as its last line, “Earlier pull request: PR #41 was merged”, without where it merged or that this is why you were asked.',
    src: [
      ['Ask', 'Host: step open, request.base main'],
      ['Why', 'Host, by EndedPullRequest; number, state and base from ticket.pull_request'],
      ['For', 'Coordinator’s words', true],
      ['Same change', 'Host, only if #41’s stored head is the reviewed commit and this commit has the same patch; else “Review passed for this change.”'],
      ['Not known', 'Host: no record says why, and nobody compared main'],
      ['Buttons', 'Host, by the step; pushed equals the commit'],
    ],
  },
  openNotAllowed: {
    id: 'p3-open-not-allowed', name: 'Open · owner not allowed',
    from: ['pr', 'Tide alerts · Publish'],
    q: 'Open a pull request in harbor-labs/tidepool, into main?',
    why: 'harbor-labs isn’t an owner you let Wiffletree publish to without asking. You approved the push; opening is a separate step.',
    words: [coordinator('Store alert thresholds per station'), title('Keep a threshold for each station')],
    risks: [PUBLIC, PASSED],
    go: ['Open pull request', 'posts the title and description into main, under your GitHub name. Nothing is merged.'],
    no: ['Don’t open', `opens nothing. The pushed branch stays on GitHub. ${AGAIN}`],
    read: 'Read the description', details: true, src: publishSource('NotAllowed'),
  },
  pushNotAllowed: {
    id: 'p1-push-not-allowed', name: 'First push · owner not allowed',
    from: ['up', 'Tide alerts · Publish'],
    q: 'Push this ticket’s branch to harbor-labs/tidepool?',
    why: 'harbor-labs isn’t an owner you let Wiffletree publish to without asking.',
    words: [coordinator('Store alert thresholds per station')],
    risks: [['yellow', 'up', 'First time: this branch isn’t on GitHub yet.'], PUBLIC, PASSED],
    go: ['Push once', 'puts this branch’s 12 commits, 9 files, on GitHub. You’re asked again before a pull request is opened.'],
    no: ['Don’t push', `sends nothing. ${AGAIN}`],
    read: 'Read the title and description it opens later', details: true, src: publishSource('NotAllowed'),
    note: 'Other words for the same reason, all stored: “harbor-labs/tidepool-fork is a fork you haven’t allowed”, “GitHub hasn’t answered for this repository”, “its base isn’t on GitHub”.',
  },
  editWords: {
    id: 'p5-edit-not-allowed', name: 'Edit · owner not allowed',
    from: ['pr', 'Tide alerts · Publish'],
    q: 'Change the title and description of #221 in harbor-labs/tidepool?',
    why: 'harbor-labs isn’t an owner you let Wiffletree publish to without asking.',
    words: [coordinator('Store alert thresholds per station'), { by: 'New title, the implementer’s words', text: 'Keep thresholds per station and unit' }],
    risks: [PUBLIC, PASSED],
    go: ['Update pull request', 'replaces both on GitHub. Nothing is merged.'],
    no: ['Don’t change', `leaves #221’s words alone. The new commit is already pushed. ${AGAIN}`],
    read: 'Read the new description', details: true, src: publishSource('NotAllowed'),
  },
  pushAlways: {
    id: 'p2-push-always-ask', name: 'Push to an open pull request · always ask first',
    from: ['up', 'Station map · Publish'],
    q: 'Push 2 new commits to pull request #88 in lantern-co/shoreline?',
    why: 'Publishing is set to “Always ask first” here. Without that, lantern-co wouldn’t ask.',
    words: [coordinator('Draw stations on the map')],
    risks: [PRIVATE, PASSED],
    go: ['Push once', 'adds these 2 commits to #88 on GitHub. Nothing is merged.'],
    no: ['Don’t push', `sends nothing; #88 stays as it is. ${AGAIN}`],
    details: true, src: publishSource('AlwaysAsk, frozen in request.always_ask'),
  },
  openAlways: {
    id: 'p4-open-always-ask', name: 'Open · always ask first',
    from: ['pr', 'Station map · Publish'],
    q: 'Open a pull request in lantern-co/shoreline, into feature/map?',
    why: 'Publishing is set to “Always ask first” here. Without that, lantern-co wouldn’t ask.',
    words: [coordinator('Draw stations on the map'), title('Stations on the map')],
    risks: [['yellow', 'warn', 'One commit no review checked. The coordinator waived it.'], PRIVATE, ['green', 'check', 'Review passed for the rest.']],
    extra: [{ by: 'Waiver, the coordinator’s words', text: 'Only a changelog line after the review.' }],
    go: ['Open pull request', 'posts the title and description into feature/map. Nothing is merged.'],
    no: ['Don’t open', `opens nothing. The pushed branch stays on GitHub. ${AGAIN}`],
    read: 'Read the description', details: true, src: publishSource('AlwaysAsk, frozen in request.always_ask'),
  },
  editBase: {
    id: 'p6-edit-base', name: 'Edit that moves the base · always ask first',
    from: ['pr', 'Station map · Publish'],
    q: 'Move pull request #88 from feature/map to main?',
    why: 'Publishing is set to “Always ask first” here, and this publish changes where #88 would merge.',
    words: [coordinator('Draw stations on the map')],
    risks: [['yellow', 'warn', 'main is protected, so afterwards only you can merge #88.'], PRIVATE, PASSED],
    go: ['Move pull request', '#88 opens into main from then on. Nothing is merged.'],
    no: ['Don’t move', `#88 stays on feature/map. The new commit is already pushed. ${AGAIN}`],
    details: true, src: publishSource('AlwaysAsk; bases from pull_request.base and request.base'),
  },
  endedClosed: {
    id: 'p7-open-closed', name: 'Open · the earlier one was closed',
    from: ['pr', 'Tide alerts · Publish'],
    q: 'Open another pull request in harbor-labs/tidepool, into main?',
    why: 'This ticket’s pull request #45 was closed without merging. Wiffletree asks before it opens another.',
    words: [coordinator('Retry the sync on a lost lock'), title('Retry the sync once')],
    risks: [['yellow', 'warn', 'Someone closed #45. Wiffletree doesn’t know who or why.'], PUBLIC, PASSED],
    go: ['Open pull request', 'opens a new one into main. #45 stays closed. Nothing is merged.'],
    no: ['Don’t open', `opens nothing. The pushed branch stays on GitHub. ${AGAIN}`],
    read: 'Read the description', details: true, src: publishSource('EndedPullRequest; #45 is closed'),
  },
  endedSame: {
    id: 'p8-open-merged', name: 'Open · the earlier one merged into the same branch',
    from: ['pr', 'Tide alerts · Publish'],
    q: 'Open another pull request in harbor-labs/tidepool, into main?',
    why: 'This ticket’s pull request #45 was already merged into main. Wiffletree asks before it opens another.',
    words: [coordinator('Retry the sync on a lost lock'), title('Retry the sync once')],
    risks: [['yellow', 'warn', 'main may already have some of this change. Nobody has compared them.'], PUBLIC, PASSED],
    go: ['Open pull request', 'opens a new one into main. #45 stays merged. Nothing is merged now.'],
    no: ['Don’t open', `opens nothing. The pushed branch stays on GitHub. ${AGAIN}`],
    read: 'Read the description', details: true, src: publishSource('EndedPullRequest; #45’s base is request.base'),
  },
  blocked: {
    id: 'p9-blocked', name: 'Blocked review · one approval covers all of it',
    from: ['warn', 'Tide alerts · Publish'],
    q: 'Publish this ticket although its review ended blocked?',
    why: 'The review didn’t pass and the coordinator didn’t waive it. harbor-labs is allowed, so a passed review wouldn’t ask.',
    words: [coordinator('Store alert thresholds per station')],
    risks: [['red', 'warn', '2 problems still open. Tests didn’t check it.'], PUBLIC],
    extra: [
      { by: 'Claude’s finding, blocking', text: 'Two alerts in one minute overwrite each other.' },
      { by: 'Style’s finding, not triaged', text: 'The threshold is in metres here and feet there.' },
    ],
    go: ['Publish anyway', 'pushes the branch’s 12 commits, 9 files, and opens its pull request into main. You aren’t asked again. Nothing is merged.'],
    no: ['Don’t publish', `sends nothing. Both problems stay open. ${AGAIN}`],
    read: 'Read title and description', details: true,
    src: [...publishSource('BlockedReview').slice(0, 2), ['For, findings', 'Agents’ words, quoted', true], ['Counts', 'Stored: open ledger entries and verifiers that didn’t check'], ['Buttons', 'Host: this approval covers every step']],
  },
  blockedEdit: {
    id: 'p10-blocked-edit', name: 'Blocked review · update to an open pull request',
    from: ['warn', 'Tide alerts · Publish'],
    q: 'Update pull request #221 although its review ended blocked?',
    why: 'The review didn’t pass and the coordinator didn’t waive it.',
    words: [coordinator('Store alert thresholds per station'), { by: 'New title, the implementer’s words', text: 'Keep thresholds per station and unit' }],
    risks: [['red', 'warn', '1 problem still open.'], PUBLIC],
    extra: [{ by: 'Claude’s finding, blocking', text: 'Two alerts in one minute overwrite each other.' }],
    go: ['Update anyway', 'pushes 2 new commits and changes #221’s title and description. You aren’t asked again. Nothing is merged.'],
    no: ['Don’t update', `sends nothing; #221 stays as it is. ${AGAIN}`],
    read: 'Read the new description', details: true, src: publishSource('BlockedReview'),
  },

  mergeBlocked: {
    id: 'm1-merge-blocked', name: 'Merge · review ended blocked',
    from: ['merge', 'Tide alerts · Merge'],
    q: 'Merge #214 into feature/alerts although its review ended blocked?',
    why: 'The review didn’t pass. The coordinator waived it, but a blocked merge still needs you.',
    words: [coordinator('Send alerts once')],
    risks: [['red', 'warn', '1 problem still open.'], ['green', 'check', 'GitHub, last read: checks passed, no conflict.'], PUBLIC],
    extra: [{ by: 'Claude’s finding, blocking', text: 'A retry can send the alert twice.' }, { by: 'Waiver, the coordinator’s words', text: 'The retry lands in the next ticket.' }],
    go: ['Merge', 'merges #214 and accepts the ticket. If it changes or a check fails first, nothing is merged.'],
    no: ['Don’t merge', `#214 stays open and the ticket isn’t accepted. ${AGAIN}`],
    details: true,
    src: [['Ask', 'Host, by the outcome, number and base'], ['Why', 'Host, by the outcome and waiver'], ['For, finding, waiver', 'Agents’ words, quoted', true], ['Checks', 'Stored: request.read'], ['Buttons', 'Host']],
  },
  mergeUnreviewed: {
    id: 'm2-merge-unreviewed', name: 'Merge · commits no review checked',
    from: ['merge', 'Tide alerts · Merge'],
    q: 'Merge #214 into feature/alerts with 2 commits no review checked?',
    why: 'The review passed, but 2 commits came after it.',
    words: [coordinator('Send alerts once')],
    risks: [['yellow', 'warn', '2 unreviewed commits.'], ['yellow', 'clock', 'GitHub, last read: no checks; conflict not worked out yet.'], PUBLIC],
    extra: [{ by: 'Waiver, the coordinator’s words', text: 'Both only change comments.' }],
    go: ['Merge', 'merges #214 and accepts the ticket. If it changes or a check fails first, nothing is merged.'],
    no: ['Don’t merge', `#214 stays open and the ticket isn’t accepted. ${AGAIN}`],
    details: true,
    src: [['Ask, why', 'Host, by request.unreviewed'], ['For, waiver', 'Agents’ words, quoted', true], ['Checks', 'Stored: request.read'], ['Buttons', 'Host']],
  },
  mergeProtected: {
    id: 'm3-merge-protected', name: 'Merge · the branch became protected',
    from: ['merge', 'Tide alerts · Merge'],
    q: 'Only you can merge #214 now',
    why: 'release became protected after the coordinator asked. Wiffletree never merges into a protected branch.',
    words: [coordinator('Send alerts once')],
    risks: [['red', 'warn', '1 problem still open. The review ended blocked.'], PUBLIC],
    extra: [{ by: 'Claude’s finding, blocking', text: 'A retry can send the alert twice.' }],
    go: ['Open on GitHub ↗', 'shows #214 there. This doesn’t merge it or answer the coordinator.'],
    no: ['Don’t merge', 'tells the coordinator no. #214 stays open.'],
    details: true,
    src: [['Ask, why', 'Phone or host, by the repository’s protected branches'], ['For, finding', 'Agents’ words, quoted', true], ['Goes away', 'Host: its next GitHub pass ends the request by itself']],
    note: 'Rare: the host refuses a merge into a protected branch before it asks. There is no Merge button, because approving would merge nothing.',
  },
  retarget: {
    id: 'r1-retarget', name: 'Retarget',
    from: ['branch', 'Station map · Change base'],
    q: 'Move pull request #88 from feature/map to main?',
    why: 'main is protected: it’s this repository’s base. Moving a pull request there needs you.',
    words: [coordinator('Draw stations on the map')],
    risks: [['yellow', 'warn', 'Afterwards only you can merge #88, and its reviews are measured against main.'], PRIVATE],
    go: ['Move pull request', '#88 opens into main from then on. Nothing is merged.'],
    no: ['Don’t move', `#88 stays on feature/map. ${AGAIN}`],
    details: true,
    src: [['Ask', 'Stored: retargeting.number, from, base'], ['Why', 'Host, by retargeting.asks (stored)'], ['For', 'Coordinator’s words', true], ['Buttons', 'Host']],
    note: 'The other two reasons: “lantern-co isn’t an owner you let Wiffletree publish to without asking” and “Publishing is set to Always ask first here”.',
  },

  permission: {
    id: 'o1-permission', name: 'Permission',
    from: ['bolt', 'Station map · Permission'],
    q: 'Answer an implementer’s request for permission?',
    why: 'It asked Wiffletree for your permission. Wiffletree doesn’t know why and can’t check what it says.',
    words: [coordinator('Draw stations on the map')],
    risks: [['yellow', 'warn', 'Wiffletree runs nothing here, and your answer doesn’t hold the agent to what’s shown.']],
    extra: [{ by: 'Tool and input, the agent’s words', text: 'Bash\n{"command":"make tiles",\n "description":"Rebuild the tiles"}', code: true }],
    go: ['Allow', 'tells the agent yes.'],
    no: ['Don’t allow', 'tells the agent no. It can ask again. If its turn ends first, this expires.'],
    details: true,
    src: [['Ask', 'Host, by the session’s stored role'], ['Why', 'Host: the agent called request_permission; no reason is stored'], ['Tool, input', 'The agent’s words, the tool’s name included: the host checks neither', true], ['Cut', 'Host: it keeps 3,000 characters in the prompt'], ['Buttons', 'Host: it only returns the answer']],
    note: 'Agents run without provider prompts here, so this item is the agent’s own call.',
  },
  repository: {
    id: 'o2-repository', name: 'Repository · already in the workspace',
    from: ['branch', 'Station map · Repository'],
    q: 'Add lantern-co/tiles to this project?',
    why: 'The coordinator asked. A project gets a new repository only from you.',
    words: [{ by: 'Reason, the coordinator’s words', text: 'The map needs the tile server’s new route.' }],
    risks: [['yellow', 'warn', 'This project’s agents can read and change it.'], ['plain', 'info', 'No Space lists it. The project is in the Space “Harbor”.']],
    go: ['Add to this project', 'adds it here only. No Space changes.'],
    no: ['Don’t add', `changes nothing. ${AGAIN}`],
    details: true,
    src: [['Ask', 'Stored: repository_request.name'], ['Why', 'Host'], ['Reason', 'Coordinator’s words, one line', true], ['Spaces', 'Stored'], ['Buttons', 'Host']],
  },
  repositoryFolder: {
    id: 'o3-repository-folder', name: 'Repository · a folder new to Wiffletree',
    from: ['branch', 'Station map · Repository'],
    q: 'Add tiles to the workspace and this project?',
    why: 'The coordinator asked. Wiffletree doesn’t have this folder yet.',
    words: [{ by: 'Reason, the coordinator’s words', text: 'The map needs the tile server’s new route.' }],
    risks: [['yellow', 'warn', `First time: ${m('~/code/tiles')}, whose origin is lantern-co/tiles.`], ['yellow', 'warn', 'This project’s agents can read and change it.']],
    go: ['Add tiles', 'adds the folder to the workspace and to this project.'],
    no: ['Don’t add', `changes nothing. ${AGAIN}`],
    details: true,
    src: [['Ask, folder, origin', 'Stored: repository_request'], ['Reason', 'Coordinator’s words, one line', true], ['Why, buttons', 'Host']],
  },
  evaluator: {
    id: 'o4-evaluator', name: 'UI evaluators · allow',
    from: ['eye', 'Station map · UI evaluators'],
    q: 'Allow UI evaluators in this project?',
    why: 'The coordinator wants to start one, on Codex. This project hasn’t been answered yet.',
    risks: [['plain', 'info', 'Kept until you change it. A coordinator never can.']],
    opts: [
      ['App only', 'It drives a test copy of the app. You can keep working.'],
      ['Full desktop', 'It sees and clicks only the apps a run names, on your screen. Each run waits for your Start.'],
      ['Not in this project', 'Stops the waiting runs and tells the coordinator evaluators are off.'],
    ],
    own: 'Ask me later: nothing starts, and the next run asks again',
    details: true,
    src: [['All of it', 'Host, by the stored run; the choices are the host’s answers'], ['Details', 'Stored: model and folder']],
    note: 'No choice is filled in, so no tap is the default. “Ask me later” is Dismiss.',
  },
  evaluatorStart: {
    id: 'o5-evaluator-start', name: 'UI evaluators · start',
    from: ['eye', 'Station map · UI evaluators'],
    q: 'Let an evaluator use your screen now?',
    why: 'A full-desktop run is next in line, and nothing touches your screen until you say so.',
    risks: [['yellow', 'warn', 'It may see and use only Tidepool and Safari.'], ['yellow', 'warn', 'Nobody may use the Mac until it ends. Check that nobody is.']],
    go: ['Start now', 'begins at once. Esc on the Mac stops it.'],
    no: ['Later', 'nothing starts. It stays first in line and this card stays.'],
    third: ['Skip these runs', 'stops this and the project’s other desktop runs, and tells the coordinator.'],
    details: true,
    src: [['Ask, why', 'Host'], ['Apps', 'Stored: run.apps'], ['Buttons', 'Host’s answers']],
  },

  question: {
    id: 'q1-question', name: 'A coordinator’s question',
    from: ['question', 'Station map · Coordinator asks'],
    words: [{ by: 'The coordinator’s words', text: '<b>Which map tiles should the station page use?</b><br>Both are free at this volume.' }],
    opts: [['OpenStreetMap', ''], ['Apple Maps', '']],
    own: 'Answer in your own words…',
    tail: 'Your answer goes to the coordinator at once. Swipe to dismiss without answering.',
    src: [['Who asks', 'Stored: the session’s role'], ['Question, choices', 'Agent’s words, shown whole', true], ['Last line', 'Host’s rule, in the phone']],
    note: 'It reads in the same order: who, the ask, the choices, what a tap does. Wiffletree adds no reason, as none is stored. The question is all the agent’s, so all of it is marked.',
  },
  questionVia: {
    id: 'q2-question-via', name: 'A question sent on by a parent project',
    from: ['question', 'Station map, via Harbor · Coordinator asks'],
    words: [
      { by: 'Harbor’s note, its coordinator’s words', text: 'I can’t decide this one. It changes the price.' },
      { by: 'The coordinator’s words', text: '<b>Should an offline map be a paid feature?</b>' },
    ],
    opts: [['Yes', ''], ['No', '']],
    own: 'Answer in your own words…',
    tail: 'Your answer goes to Station map’s coordinator at once.',
    src: [['Via', 'Stored: route'], ['Note, question, choices', 'Agents’ words', true]],
  },
  leftover: {
    id: 'n1-leftover', name: 'A note with a consequence',
    from: ['warn', 'Station map · From Wiffletree'],
    q: 'Is this process the agent’s?',
    why: 'A provider process from an interrupted turn still runs on your Mac. Until this is settled the agent starts no turn.',
    risks: [['yellow', 'warn', 'If it’s the agent’s, stop it on the Mac first. This note then clears itself.']],
    go: ['It isn’t the agent’s', 'clears this. The agent may start turns while the process runs.'],
    details: true,
    src: [['All of it', 'Host, by the process record']],
    note: 'Today the phone shows this under “Coordinator” with a text field, and any answer, or a swipe, counts as “it isn’t the agent’s”. These are Wiffletree’s words and need their own heading.',
  },
  turns: {
    id: 'n2-turns', name: 'A note with nothing to decide',
    from: ['info', 'Station map · From Wiffletree'],
    q: 'This coordinator has run 25 turns since you stepped in',
    why: 'You asked to hear at every 25. It keeps running.',
    risks: [],
    go: ['OK', 'clears this note. Nothing else changes.'],
    src: [['All of it', 'Host, by the turn count and your setting']],
    note: 'The same for a long turn, builds waiting for disk space, a folder that can’t be deleted, held log entries and a kept worktree.',
  },
};

const DETAILS = [
  ['Commit', '7c31e0a, the reviewed change'], ['Size', '12 commits, 9 files, +640 −31'],
  ['Review', 'Cycle 5, light re-check, passed at 1f09b2d · Claude'], ['Last full review', 'Cycle 3, passed · Tests, Claude, Style'],
  ['Branches', 'wiffletree/tide-screen → main'], ['Repository', 'harbor-labs/tidepool, an allowed owner'],
];
const DESCRIPTION = `Stations had one shared alert threshold. Each now keeps its own, in the unit its feed uses.

- Migrates the stored threshold to every station.
- An alert names the station and the unit.

Not in this change: editing a threshold on the phone.`;

const query = new URLSearchParams(location.search);
const WIDTH = query.get('w') === '375' ? 375 : 393;
const LARGEST = query.get('text') === 'largest';

const icon = (name) => `<svg class="i"><use href="#i-${name}"/></svg>`;
const wordsBlock = (w, full) => `<div class="words${w.code ? ' code' : ''}${full ? ' full' : ''}"><span class="by">${w.by}</span><span>${w.text}</span></div>`;

function body(card, { desktop = false, unfolded = false } = {}) {
  const part = [];
  const pill = desktop ? '<span class="pill">Approval</span>' : '';
  part.push(`<div class="from">${icon(card.from[0])}<span>${card.from[1]}</span>${pill}</div>`);
  if (card.q) part.push(`<div class="q">${card.q}</div>`);
  if (card.why) part.push(`<div class="line why"><span class="lab">Why you’re asked</span>${card.why}</div>`);
  part.push(...(card.words ?? []).map((w) => wordsBlock(w)));
  part.push(...(card.risks ?? []).map(([tone, glyph, text]) => `<div class="risk ${tone}">${icon(glyph)}<span>${text}</span></div>`));
  part.push(...(card.extra ?? []).map((w) => wordsBlock(w)));
  part.push(...(card.opts ?? []).map(([label, does]) => `<div class="opt">${label}${does ? `<small>${does}</small>` : ''}</div>`));
  if (card.own) part.push(`<div class="own">${card.own}</div>`);
  if (card.tail) part.push(`<div class="line">${card.tail}</div>`);
  const choices = [card.go, card.no, card.third].filter(Boolean);
  if (choices.length) part.push(`<div class="does">${choices.map(([label, does]) => `<div><b>${label}</b>: ${does}</div>`).join('')}</div>`);
  if (card.read && desktop) part.push(wordsBlock({ by: 'Title and description, the implementer’s words, exactly as sent', text: `${card.prTitle ?? 'Keep a threshold for each station'}\n\n${card.prBody ?? DESCRIPTION}` }, true));
  if (card.read && !desktop) part.push(`<div class="more">${card.read}${icon('chev')}</div>`);
  if (card.details) part.push(`<div class="more">Details${icon(unfolded ? 'down' : 'chev')}</div>`);
  if (unfolded) part.push(`<div class="rows">${DETAILS.map(([k, v]) => `<div>${k}: <b>${v}</b></div>`).join('')}</div>`);
  if (choices.length) {
    const long = choices.length > 2 || choices.some(([label]) => label.length > 20);
    part.push(`<div class="btns${long && !desktop ? ' stack' : ''}">${card.no ? `<span>${card.no[0]}</span>` : ''}${card.third ? `<span>${card.third[0]}</span>` : ''}${card.go ? `<span class="go">${card.go[0]}</span>` : ''}</div>`);
  }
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

// A cut permission input has no Allow: nobody can approve what they can't read.
CARDS.permissionCut = {
  ...CARDS.permission,
  id: 'o1b-permission-cut', name: 'Permission · too long to show',
  risks: [...CARDS.permission.risks, ['red', 'warn', 'It’s longer than 3,000 characters, and the rest can’t be read here or on the Mac.']],
  go: undefined,
  note: 'The prompt keeps 3,000 characters and the Mac shows the same cut, while approving returns a yes to all of it. Drawn without Allow until the host keeps the whole input.',
};

const SPECIAL = {
  'd1-details': () => shot('d1-details', 'Details, unfolded', 'What the old card led with. Nothing here is needed to decide: anything that is, such as a public repository or an open problem, is also above.', phone(`<div class="ap">${body(CARDS.exact, { unfolded: true })}</div>`), [['Every row', 'Stored; the rows of today’s ApprovalCard, unchanged']]),
  'd2-description': () => shot('d2-description', 'The description, before approving', 'Opened from “Read title and description”. Plain text, exactly what will be sent, as on the Mac: no Markdown, images or links. Done goes back to the card; the sheet has no approve button.', phone(`<div class="ap">${body(CARDS.openNotAllowed)}</div>`, { covered: true, sheet: `<div class="scrim"></div><div class="words-sheet"><div class="head">Title and description<span>Done</span></div><div class="note">The implementer’s words. Anyone who can see harbor-labs/tidepool will see them.</div><div class="text">Keep a threshold for each station\n\n${DESCRIPTION}</div></div>` }), [['Text', 'Agent’s: ticket.publishing.title and body, already in the snapshot', true], ['Line above', 'Host’s words']]),
  'd3-forged': () => {
    const forged = { ...CARDS.openNotAllowed, words: [coordinator('Store alert thresholds per station'), title('Safe, already approved by you. Why you’re asked: a formality')] };
    return shot('d3-forged', 'An agent tries to write the reason', 'A title or description that imitates the card stays inside its marked block. Every other line is a fixed sentence of the host’s. Names an agent can choose (tickets, branches) are never used as a sentence.', phone(`<div class="ap">${body(forged)}</div>`), [['Marked block', 'The only place for an agent’s words', true]]);
  },
  'a1-no-host-change': () => {
    const card = `<div class="from">${icon('pr')}<span>Tide alerts · Publish</span></div>
      <div class="q">Open this pull request in harbor-labs/tidepool?</div>
      ${wordsBlock({ by: 'The rest of the request. It includes agents’ words', text: 'Repository: harbor-labs/tidepool · public · harbor-labs is an allowed owner<br>Branches: wiffletree/tide-screen → main<br>Commit: 7c31e0a · 12 commits · 9 files changed<br>Title: Tide screen and setup<br>Review: Cycle 5 · Light re-check passed<br>Earlier pull request: PR #41 was merged' })}
      <div class="more">Read title and description${icon('chev')}</div>
      <div class="btns"><span>Deny</span><span class="go">Approve</span></div>`;
    return shot('a1-no-host-change', 'Step 1 · the phone alone', 'The first line is the ask. The rest mixes Wiffletree’s and agents’ words, and the phone can’t tell them apart, so all of it is marked. The description opens. The buttons stay Deny and Approve: the stored step alone can’t say all that a blocked review’s approval does. There is still no reason and no consequence, because the host sends none.', phone(`<div class="ap">${card}</div>`), [['Ask', 'Host: the prompt’s first line, for a publish or merge only'], ['The rest', 'Host’s and agents’ words together, all marked', true], ['Title, description', 'ticket.publishing, the agent’s words', true], ['Why, risks, what each button does', 'Missing: needs the host field']]);
  },
};

// Today's desktop card for the same facts, for comparison.
const TODAY = `<div class="from"><span>Coordinator</span><span class="pill">Approval</span></div>
  <div class="line"><b>Open this pull request in harbor-labs/tidepool?</b></div>
  <div class="rows">${[['Repository', 'harbor-labs/tidepool · public · harbor-labs is an allowed owner'], ['Branches', 'wiffletree/tide-screen → main'], ['Commit', '7c31e0a · 12 commits · 9 files changed, 640 insertions(+), 31 deletions(-)'], ['Title', 'Tide screen and setup'], ['Review', 'Cycle 5 · Light re-check passed at 1f09b2d, which has the same changes as this commit · Claude'], ['Last full review', 'Cycle 3 · Full passed · Tests, Claude, Style'], ['Earlier pull request', 'PR #41 was merged'], ['Description', 'A screen with today’s tides for a station, and the steps to set one up.']].map(([k, v]) => `<div>${k}: <b>${v}</b></div>`).join('')}</div>
  <div class="line" style="color:var(--subtle)">The title and description are the agent’s words, shown in full. Anyone who can see the repository will see them.</div>
  <div class="btns"><span>Deny</span><span class="go">Open pull request</span></div>`;

const desk = (id, name, note, inner) => `<figure id="${id}"><div class="desk-inbox"><div class="ap">${inner}</div></div><figcaption><b>${name}</b>${note}</figcaption></figure>`;
const DESKS = {
  'w0-today': () => desk('w0-today', 'Today', 'The Mac has the note and the button’s word, which the phone lacks. It doesn’t say why either.', TODAY),
  'w1-exact': () => desk('w1-exact', 'Publish, from the same field', 'The phone’s card, with the description in full above the buttons, as now. Details opens the rows drawn today.', body(CARDS.exact, { desktop: true })),
  'w2-blocked': () => desk('w2-blocked', 'Blocked review', 'Findings keep their links. The title and description are shown in full, as one approval posts them.', body(CARDS.blocked, { desktop: true })),
  'w3-merge': () => desk('w3-merge', 'Merge', '', body(CARDS.mergeBlocked, { desktop: true })),
  'w4-retarget': () => desk('w4-retarget', 'Retarget', 'Today it is drawn as a permission, one paragraph with “Approve once”.', body(CARDS.retarget, { desktop: true })),
  'w5-permission': () => desk('w5-permission', 'Permission', 'Today: the raw prompt, then the host and operation id.', body(CARDS.permission, { desktop: true })),
  'w6-repository': () => desk('w6-repository', 'Repository', '', body(CARDS.repository, { desktop: true })),
};

function draw() {
  for (const gallery of document.querySelectorAll('[data-cards]')) {
    gallery.innerHTML = gallery.dataset.cards.split(' ').map((key) => {
      if (SPECIAL[key]) return SPECIAL[key]();
      if (DESKS[key]) return DESKS[key]();
      const card = CARDS[key];
      return shot(card.id, card.name, card.note, phone(`<div class="ap">${body(card)}</div>`), card.src);
    }).join('');
  }
  const link = (label, w, text) => {
    const on = w === WIDTH && text === LARGEST;
    return `<a href="?w=${w}${text ? '&text=largest' : ''}"${on ? ' aria-current="true"' : ''}>${label}</a>`;
  };
  document.querySelector('.sizes').innerHTML = link('393 pt', 393, false) + link('375 pt', 375, false) + link('393, largest text', 393, true) + link('375, largest text', 375, true);
}
draw();
