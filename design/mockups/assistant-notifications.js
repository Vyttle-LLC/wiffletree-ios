// Page 14's screens, each written once and drawn where a `data-screens` names it. Loaded before
// mockup.js. ?text=largest draws the phones at iOS's largest text; ?only=<id> draws one screen alone,
// for pictures, and ?theme=light or dark picks its appearance.

const PARAMS = new URLSearchParams(location.search);
const LARGEST = PARAMS.get('text') === 'largest';
const ONLY = PARAMS.get('only');
if (PARAMS.get('theme')) localStorage.setItem('wiffletree-mockups-appearance', PARAMS.get('theme'));

const HOST = 'Studio Mac';
const HOST2 = 'Office mini';
const PHONE = "Robin's iPhone";
const FALLBACK = 'Something new waits for you in Wiffletree.';

const icon = (name) => `<svg class="i"><use href="#i-${name}"/></svg>`;
const SCREENS = {};
const screen = (id, name, note, draw) => { SCREENS[id] = { id, name, note, draw }; };

// ---- The phone's parts

const appIcon = '<span class="app-icon"><svg><use href="#i-symbol"/></svg></span>';
const notif = (title, say, when, { stacked = false } = {}) =>
  `<div class="notif${stacked ? ' stacked' : ''}">${appIcon}<div class="body"><b>${title}<span class="meta">${when}</span></b><span class="say">${say}</span></div></div>`;

const lockButtons = `<div class="lock-buttons"><span>${icon('flash')}</span><span>${icon('camera')}</span></div>`;
const lock = (time, notifs, { head = '' } = {}) => `<div class="phone lock fid-phone nt-lock" data-status="icons">
  <div class="clock"><div class="date">Wednesday 16 December</div><div class="time">${time}</div></div>
  <div class="notif-stack">${head}${notifs}</div>${lockButtons}<div class="fold"></div></div>`;

const tabbar = (badge) => `<div class="tabbar">
  <div class="tab">${icon('grid')}Projects</div>
  <div class="tab${badge ? ' on' : ''}">${icon('tray')}${badge ? `<span class="badge">${badge}</span>` : ''}Inbox</div>
  <div class="tab">${icon('gauge')}Usage</div>
  <div class="tab${badge ? '' : ' on'}">${icon('gear')}Settings</div></div>`;

const app = (body, badge) => `<div class="phone fid-phone"><div class="content">${body}</div>${tabbar(badge)}<div class="fold"></div></div>`;

const inboxTop = (count) => `<div class="nav"><div class="lead"></div><div></div><div class="trail"></div></div>
  <div class="large-title">Inbox</div><div class="host-line">${HOST}</div>
  <div class="seg"><span class="on">Needs you · ${count}</span><span>Answered</span></div><div style="height:12px"></div>`;

const question = (opened) => `<div class="ask${opened ? ' opened' : ''}">
  <div class="from">${icon('question')}Station map · Coordinator<span class="meta">12 min</span></div>
  <div class="q">Which map tiles should the station page use?</div>
  <div class="options"><div class="opt">OpenStreetMap<small>Same tiles on web and app</small></div><div class="opt">Apple Maps<small>Native look, token for the web</small></div></div>
  <div class="answer-own">Answer in your own words…</div></div>`;
const secondQuestion = `<div class="ask"><div class="from">${icon('question')}Tide alerts · Coordinator<span class="meta">40 min</span></div>
  <div class="q">Keep alerts for stations that went quiet?</div>
  <div class="options"><div class="opt">Keep them</div><div class="opt">Drop after a week</div></div>
  <div class="answer-own">Answer in your own words…</div></div>`;
const publish = `<div class="ask"><div class="from">${icon('pr')}Tide alerts · Publish<span class="meta">25 min</span></div>
  <div class="q">Publish “Store alert thresholds per station”?</div>
  <div class="btn-row" style="margin-top:10px"><button class="btn gray small" style="flex:1">Deny</button><button class="btn filled small" style="flex:1">Approve</button></div></div>`;
const ready = (opened) => `<div class="group-head">Ready to merge<span class="n">1</span></div>
  <div class="pr-item${opened ? ' opened' : ''}"><div class="title">Show thresholds on the station page</div>
  <div class="where">Tide alerts · tidepool #221 into main</div>
  <div class="facts green">${icon('check')}<span>Review passed, checks passed.</span></div>
  <div class="facts">${icon('chat')}<span>Coordinator said ready at 7:40</span></div>
  <div class="btn-row"><button class="btn filled small">Open on GitHub${icon('external')}</button></div></div>`;

// A settings row: a switch, or a value with a chevron.
const toggle = (label, on, off = false) => `<div class="row${off ? ' off' : ''}"><div class="main">${label}</div><span class="switch${on ? ' on' : ''}"></span></div>`;
const value = (label, text, off = false) => `<div class="row${off ? ' off' : ''}"><div class="main">${label}</div><span class="value">${text}</span>${off ? '' : `<svg class="i chev"><use href="#i-chev"/></svg>`}</div>`;
const stateLine = (tone, glyph, text) => `<span class="state-line ${tone}">${icon(glyph)}<span>${text}</span></span>`;
const macSection = (name, rows, foot) => `<div class="section-head">${name}</div><div class="list">${rows.join('')}</div><div class="section-foot">${foot}</div>`;
const settingsTop = `<div class="nav"><div class="lead"><span class="back">${icon('back')}Settings</span></div><div></div><div class="trail"></div></div><div class="large-title">Notifications</div>`;
const PREVIEWS = '<div class="section-foot" style="padding-top:18px">On the lock screen iOS shows the words only as Show Previews allows, in iOS Settings › Notifications.</div><div style="height:30px"></div>';

// ---- 1 · On the lock screen

screen('n1', 'N1 · The morning summary',
  'Sent once a day at 8:00, and only when something waits. Written from what waits at that moment, in a fixed order: merge, answer, approve, read. A tap opens that Mac\'s Inbox (T1).',
  () => lock('8:02', notif(`Today on ${HOST}`, 'Merge tidepool #221 · answer 2 questions · approve 1 publish', 'now')));

screen('n2', 'N2 · A nudge for one thing',
  'Ten minutes after it started waiting, if it is still waiting and you were not at the Mac or in the app. It names the project and the kind, never the question. It replaced the summary: a Mac has one notification on the lock screen, its newest. A tap opens that card (T2).',
  () => lock('9:41', notif('Station map has a question', `On ${HOST} · 4 wait in all`, 'now')));

screen('n3', 'N3 · A nudge for several, and a second Mac',
  'What started waiting within the hour comes as one nudge. Each Mac keeps its own notification and stack; Office mini\'s summary is below Studio Mac\'s nudge. A tap on the nudge opens Needs you.',
  () => lock('10:41',
    notif(`${HOST} · 3 new`, 'A question in Station map, a publish to approve in Tide alerts and tidepool #221 to merge · 5 wait in all', 'now') +
    notif(`Today on ${HOST2}`, 'Answer 1 question', '8:00')));

screen('n4', 'N4 · With previews hidden',
  'iOS\'s Show Previews, When Unlocked by default on a Face ID iPhone: locked, only the app and our placeholder show. Glancing at the iPhone shows N3.',
  () => lock('10:41', notif('Wiffletree', 'Something waits for you', 'now') + notif('Wiffletree', 'Something waits for you', '8:00')));

screen('n5', 'N5 · When the iPhone can\'t open it',
  'The text in iCloud is sealed. If the extension can\'t open it, because a key is missing or the format is newer, the subscription\'s own words show: a tap opens the app. A Mac the iPhone was removed from says what stops it.',
  () => lock('11:05',
    notif('Wiffletree', FALLBACK, 'now') +
    notif('From a Mac this iPhone no longer pairs with', 'Remove this iPhone on that Mac to stop these.', '9:30')));

// ---- 2 · While the iPhone is in use

screen('b1', 'B1 · A banner',
  'The same nudge as N2, over whatever is open, for a few seconds. Then it goes to Notification Center.',
  () => `<div class="phone fid-phone"><div class="banner-over">${notif('Station map has a question', `On ${HOST} · 4 wait in all`, 'now')}</div>
    <div class="springboard"><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span><span></span></div><div class="fold"></div></div>`);

screen('c1', 'C1 · Notification Center',
  'One notification per Mac, the newest, since each replaces the last. Nothing piles up over a day, and nothing from an earlier day stays.',
  () => lock('14:20',
    notif(`${HOST} · 2 new`, 'A question in Tide alerts and shoreline #88 to merge · 3 wait in all', '13:05', { stacked: true }) +
    notif(`Today on ${HOST2}`, 'Answer 1 question', '8:00'),
    { head: '<div class="nc-head">Notification Center<span>Clear</span></div>' }));

// ---- 3 · Where a tap opens

screen('t1', 'T1 · From a summary: Needs you',
  'That Mac\'s Inbox, switching to it if another Mac is shown. Everything comes from the Mac, over your own network; the notification only rang the bell.',
  () => app(inboxTop(4) + ready(false) + question(false) + publish + secondQuestion, 4));

screen('t2', 'T2 · From a nudge for one thing: that card',
  'Scrolled to the card and outlined for a moment. A pull request opens at Ready to merge with its row outlined.',
  () => app(inboxTop(4) + question(true) + ready(false) + publish, 4));

screen('t3', 'T3 · Already answered on the Mac',
  'One line says so, and the rest is as usual. The line goes when you scroll or leave. Not connected, the Inbox shows its own state (page 12, A5), and nothing from the notification.',
  () => app(inboxTop(3) + `<div class="since-line">${icon('check')}<span>Answered on ${HOST} at 9:12.</span></div>` + ready(false) + publish + secondQuestion, 3));

// ---- 4 · Settings on the iPhone

screen('s1', 'S1 · Settings › Notifications',
  'One section per paired Mac. The Mac keeps these for this iPhone; changing one here changes it there. Any paired device sets its own, View only too.',
  () => app(settingsTop +
    macSection(HOST, [toggle('Morning summary', true), value('Time', '8:00'), value('Days', 'Every day'), toggle('Nudges', true), value('Quiet hours', '20:00–8:00')],
      stateLine('ok', 'check', 'Sent through your iCloud · last at 8:00')) +
    macSection(HOST2, [toggle('Morning summary', true), value('Time', '8:00'), value('Days', 'Weekdays'), toggle('Nudges', false), value('Quiet hours', 'Off')],
      stateLine('ok', 'check', 'Sent through your iCloud · last at 8:00')) +
    PREVIEWS));

screen('s2', 'S2 · What stops them, and what to do',
  'Each line says what is wrong and where to fix it. A Mac that isn\'t connected shows its last saved settings, read only. An older Mac offers no switch.',
  () => app(settingsTop +
    `<div class="top-notice"><b>Notifications are off for Wiffletree</b>iOS won't show any until you allow them.<button class="btn tinted small">Open iOS Settings</button></div>` +
    macSection(HOST, [toggle('Morning summary', true), value('Time', '8:00'), toggle('Nudges', true)],
      stateLine('warn', 'warn', `Not sent: ${HOST} is signed in to another iCloud account. Sign it in to yours, on that Mac.`)) +
    macSection('MacBook Air', [toggle('Morning summary', true, true), value('Time', '7:30', true), toggle('Nudges', false, true)],
      'Connect to MacBook Air to change these.') +
    `<div class="section-head">${HOST2}</div><div class="section-foot">${HOST2}'s Wiffletree doesn't send notifications. Update it on that Mac.</div>` +
    PREVIEWS));

// ---- 5 · Settings on the Mac

const btn = (label, kind = '') => `<span class="mbtn ${kind}">${label}</span>`;
const mcard = (body, kind = '') => `<div class="mcard ${kind}">${body}</div>`;
const hint = (text) => `<div class="hint">${text}</div>`;
const mac = (main) => {
  const entries = ['General', 'Appearance', 'Remote access', 'Notifications', 'Disk'].map((e) => `<div class="e${e === 'Notifications' ? ' on' : ''}">${e}</div>`).join('');
  return `<div class="mac"><div class="tb"><div class="lights"><span></span><span></span><span></span></div><b>Settings</b></div>
    <div class="body"><div class="side"><div class="h">This Mac</div>${entries}</div><div class="main">${main}</div></div></div>`;
};
const select = (text) => `<span class="mbtn">${text} ▾</span>`;
const deviceTable = (rows) => mcard(`<div class="t">Paired devices</div><div class="tbl nttbl">
  <span class="hd">Device</span><span class="hd">Summary</span><span class="hd">Nudges</span><span class="hd">Quiet hours</span><span class="hd">Last sent</span><span></span>${rows}</div>
  ${hint('Each device turns its own notifications on, in Wiffletree on that device: only it can make the key that seals them. iCloud sees only “' + FALLBACK + '”')}`);
const ROBIN_ROW = `<span>${PHONE}</span>${select('8:00 daily')}<span class="mswitch on"></span>${select('20:00–8:00')}<span>Today 8:00</span>${btn('Send a test')}`;
const WORK_ROW = '<span>Work iPhone</span><span class="on-off">Off</span><span></span><span></span><span class="on-off">Never</span><span></span>';
const desk = (draw) => (s) => `<figure class="desk" id="${s.id}">${draw()}<figcaption><b>${s.name}</b>${s.note}</figcaption></figure>`;
const deskScreen = (id, name, note, draw) => screen(id, name, note, desk(draw));

deskScreen('m1', 'M1 · The Mac\'s Notifications',
  'How it sends, then each paired device. Its settings can be changed here too; a device that hasn\'t turned them on is Off, with nothing to change.',
  () => mac(mcard(`<div class="t">Send through iCloud</div><div class="mok">${icon('check')}<span>Signed in to iCloud as the same account as ${PHONE}.</span></div>
    ${hint('The Mac saves a small sealed record in that account\'s iCloud, and Apple delivers it. Nothing goes through a server of Vyttle\'s.')}`) +
    deviceTable(ROBIN_ROW + WORK_ROW)));

deskScreen('m2', 'M2 · Not signed in to that iCloud',
  'Nothing is sent, and the iPhone says so too (S2). One step fixes it, on this Mac.',
  () => mac(mcard(`<div class="t">Send through iCloud</div>
    <div class="mwarn">${icon('warn')}<span><b>Not sent: this Mac isn't signed in to iCloud.</b> Sign in with the account ${PHONE} uses, then come back here.</span></div>
    <div class="mrow"><span class="grow"></span>${btn('Open Apple Account Settings')}</div>`, 'warn') +
    deviceTable(`<span>${PHONE}</span>${select('8:00 daily')}<span class="mswitch on"></span>${select('20:00–8:00')}<span>Yesterday 8:00</span><span></span>` + WORK_ROW)));

deskScreen('m3', 'M3 · A build that can\'t send',
  'A local build has no iCloud entitlement. It says so once, with no settings that would do nothing.',
  () => mac(mcard(`<div class="t">Send through iCloud</div>${hint('This build of Wiffletree can\'t send notifications. Only a signed release can, the beta included.')}`)));

// ---- Drawing

function draw() {
  document.documentElement.classList.toggle('ax5', LARGEST);
  for (const holder of document.querySelectorAll('[data-screens]')) {
    holder.outerHTML = holder.dataset.screens.split(' ').map((id) => {
      const s = SCREENS[id];
      if (s.draw.length) return s.draw(s);
      return `<figure class="shot" id="${s.id}"><div class="phones">${s.draw()}</div><figcaption><b>${s.name}</b>${s.note}</figcaption></figure>`;
    }).join('');
  }
  const sizes = document.querySelector('.sizes');
  if (sizes) {
    const path = location.pathname.split('/').pop();
    sizes.innerHTML = `<a href="${path}"${LARGEST ? '' : ' aria-current="true"'}>Default text</a><a href="${path}?text=largest"${LARGEST ? ' aria-current="true"' : ''}>Largest text</a>`;
  }
  if (ONLY) {
    document.body.classList.add('only');
    document.querySelectorAll('figure').forEach((f) => { if (f.id !== ONLY) f.remove(); });
    document.querySelectorAll('.part, .intro').forEach((e) => e.remove());
    // For the picture script: the height to take, once mockup.js has dressed the phones.
    setTimeout(() => { document.body.dataset.height = document.documentElement.scrollHeight; });
  }
}

draw();
