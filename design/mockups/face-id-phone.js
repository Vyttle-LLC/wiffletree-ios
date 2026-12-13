// Page 10's changed and new iPhone screens. Quoted errors and the three warnings are the contract's,
// word for word. A phone grows with what it shows; the dashed line is where the screen ends without
// scrolling.

const TIME = '29 Nov 2026 at 21:14';
const OTHER = 'Office mini';
const WARNING = {
  1: (host, time) => `Face ID for Control is off on ${host}. It was on when this iPhone last asked, ${time}. If you didn't expect this, look in Remote access on ${host}.`,
  2: (host, time) => `${host}'s Face ID for Control setting is older than, or different from, the one this iPhone saw, ${time}. Restoring a backup does this too. If you didn't expect it, look in Remote access on ${host}.`,
  3: (host, time) => `${host} doesn't offer Face ID for Control now. It was on when this iPhone last asked, ${time}. An older version of Wiffletree does this too.`,
};

const back = (to) => `<span class="back">${icon('back')}${to}</span>`;
const nav = (lead, name, bordered = '') => `<div class="nav ${bordered}"><div class="lead">${lead}</div><div class="title">${name}</div><div class="trail"></div></div>`;
const row = (main, sub = '', right = '') => `<div class="row"><div class="main">${main}${sub ? `<span class="sub">${sub}</span>` : ''}</div>${right}</div>`;
const action = (text) => `<div class="row action"><div class="main">${text}</div></div>`;
const section = (head, rows, foot = '') => `<div class="section-head">${head || '&nbsp;'}</div><div class="list">${rows.join('')}</div>${foot ? `<div class="section-foot">${foot}</div>` : ''}`;
const button = (label, kind = 'filled', glyph = '') => `<div class="btn-pad"><button class="btn ${kind}">${glyph ? icon(glyph) : ''}${label}</button></div>`;
const chev = icon('chev').replace('"i"', '"i chev"');
const on = `<span class="state green">${icon('check')}On</span>`;
const tab = (current) => `<div class="tabbar">${[['grid', 'Projects'], ['tray', 'Inbox'], ['gauge', 'Usage'], ['gear', 'Settings']].map(([g, name]) => `<div class="tab${name === current ? ' on' : ''}">${icon(g)}${name}</div>`).join('')}</div>`;
const failed = (title, text, go = '', glyph = 'faceid') => `<div class="notice">${icon(glyph)}<div class="main"><b>${title}</b>${text}</div>${go ? `<span class="go">${go}</span>` : ''}</div>`;

const phone = (inner, kind = '') => `<div class="phone fid-phone ${kind}">${inner}<div class="fold"></div></div>`;
const shot = (draw) => (s) => `<figure class="shot" id="${s.id}"><div class="phones">${draw()}</div>${caption(s)}</figure>`;
const define = (id, name, status, draw, note, from, to, contract) => screen(id, name, status, { note, from, to, contract, draw: shot(draw) });
// What a screen shows in one place, once for each thing that can have happened.
const strips = (items) => `<div class="strips">${items.map(([when, what]) => `<div class="strip"><div class="when">${when}</div>${what}</div>`).join('')}</div>`;

const settings = (body, host = HOST) => phone(`${nav(back('Settings'), host)}<div class="content">${body}</div>`);
const faceId = (body) => phone(`${nav(back(HOST), 'Face ID')}<div class="content">${body}</div>`);
const warnings = (list) => `<div class="warnings">${list.length > 1 ? `<div class="two">${list.length} warnings</div>` : ''}${list.map(([n, host, time]) => `<div class="warning">${icon('warn')}<p>${WARNING[n](host, time)}</p><span class="dismiss">Dismiss</span></div>`).join('')}</div>`;
const connection = section('Connection', [row('Now', '', `<span class="state cyan">${icon('wifi')}On Wi-Fi</span>`)]);
const access = section('Access', [row('Control', 'This iPhone can answer, send and start agents.')]);
const settingsWith = (list, faceRow) => settings(`${warnings(list)}${connection}${access}${faceRow ? section('Face ID', [faceRow]) : ''}`);
const chat = (list, project = 'Tide alerts', host = HOST) => phone(`${nav(back('Projects'), `${project}<small>${host} · waiting for you</small>`, 'bordered')}${warnings(list)}
  <div class="chat-fill"><div class="chat"><div><div class="msg-head"><span class="avatar">${icon('grid')}</span>${project}<span class="meta">9:31</span></div><div class="md"><p>The thresholds are stored. Should the alert also go to the station page, or only to notifications?</p></div></div></div></div>
  <div class="composer"><div class="field">Message</div><span class="round mic">${icon('mic')}</span><span class="round idle">${icon('up')}</span></div>`, 'in-chat');

// ---- Setting up

define('p1', '1 · Settings, before setting up', 'changed', () => settings(`${connection}${access}${section('Face ID', [`<div class="row has-icon"><span class="icon-tile">${icon('faceid')}</span><div class="main">Not set up<span class="sub">${HOST} doesn't require it</span></div></div>`, action('Set up Face ID…')],
  `Once required on ${HOST}, sending, answering and approving from this iPhone need a Face ID check. One check covers 5 minutes. Someone with this iPhone can still read.`)}`),
  'It said that someone holding the iPhone "can\'t message your agents", which holds only once the Mac requires it, and not within the 5 minutes. A Mac that doesn\'t offer Face ID, View only, the demo, and a version that can\'t set up show no Face ID section, unless a key is there.',
  'Settings of a Control host that offers it, no key, not required', 'Set up Face ID…: 2', '§3, §4, §11, §13');
define('p2', '2 · What it means', 'changed', () => phone(`${nav('Cancel', '')}<div class="explainer" style="padding-top:0"><div class="art">${icon('faceid')}</div><h2>Face ID for ${HOST}</h2><p>Once ${HOST} requires it, this iPhone needs Face ID to message agents, answer or approve.</p><div class="points">
  <div>${icon('clock')}<p><b>One look covers 5 minutes</b><span>Also when the connection drops and returns. It asks again sooner if the app or Wiffletree on ${HOST} restarts. Reading never asks.</span></p></div>
  <div>${icon('mac')}<p><b>Allowed once on the Mac</b><span>In ${HOST}'s Settings › Remote access, choose Set up Face ID for this iPhone. Screen Sharing works, on a screen other than this one. Then scan its code here.</span></p></div>
  <div>${icon('lock')}<p><b>Then make a recovery code there</b><span>If you reset Face ID or add a face, then while it is required, this iPhone only reads until you use that code or set it up again on ${HOST}. Your passcode doesn't do instead.</span></p></div></div>
  ${button(`Scan ${HOST}'s code`, 'filled', 'qr')}</div>`),
  'New: the recovery code is part of setting up. After the scan the app makes the key and tries it with one Face ID here, before the Mac is told.', 'Set up Face ID…, Set up, or Scan a new code', 'A code scanned: 3, or a line of 3d. Cancel', '§6 steps 1 and 2, §8');
define('p3', '3 · The Mac has its key', 'changed', () => faceId(section('Scanned just now', [row(`<b>${HOST} has this iPhone's key</b>`, `Wait until ${HOST} asks, then click Allow there`, icon('clock', 'color:var(--yellow);font-size:24px'))], `If this line changes, click Decline on ${HOST}. Nothing is set up until you click Allow there.`)),
  'One answer at a time: the approved screen showed both. Said only while the Mac\'s latest answer names exactly this iPhone\'s key and is at most 4.5 seconds old by this iPhone\'s clock.', 'A right scan and a passed try of the key', 'Allowed: 3c or 3e. Anything else: 3b','§6 step 4');
define('p3b', '3b · It says this instead', 'changed', () => strips([
  ['Something else used the code first', failed('This code was already used', `Click Decline on ${HOST}. Something else may have this iPhone's pairing key: remove this iPhone there, pair it again, and treat ${HOST} as possibly compromised.`, '', 'warn')],
  ['The Mac waits with another key', failed(`Decline on ${HOST}`, 'What waits there isn\'t this iPhone\'s key. Then show a new code and scan it.', 'Scan', 'warn')],
  ['The request ended: declined, 10 minutes, a restart, or a new code', failed('The request ended', `Show a new code on ${HOST} and scan it.`, 'Scan', 'warn')],
  ['No answer in the last 4.5 seconds', failed(`Can't tell what waits on ${HOST}`, 'Asking again. Don\'t click Allow until this iPhone says that it has its key.', '', 'clock')],
]), 'Each takes the place of "Studio Mac has this iPhone\'s key" at once.', 'As named on each', 'Scan: the camera. Asking again: 3', '§6 steps 3 and 4');
const allowed = (foot) => faceId(section('Set up', [row('<b>Face ID is set up for this iPhone</b>', `Key <span class="keyid">3f2a·91c0</span>`, icon('check', 'color:var(--green);font-size:24px'))]) + section('Next', [row('This iPhone has no recovery code', `Make one in ${HOST}'s Settings › Remote access, on this iPhone's row. It's shown once, there.`)], foot) + button('Done'));
define('p3c', '3c · Allowed, not required', 'new', () => allowed(`${HOST} can't turn this on before a device has one.`),
  'Once the Mac says that the new key is the one in force. An earlier key is kept until then.', 'Allow on the Mac (M4), the switch off', 'Done: 13g', '§4, §6 step 6, §8, §13');
define('p3e', '3e · Allowed, required', 'new', () => allowed('Face ID works without it. If Face ID is reset or a face is added, only Screen Sharing brings Control back.'),
  'The new key has no code, also where the one before it had.', 'Allow on the Mac (M4), the switch on: from 10, 10a, 11, 13d, 13f or Set up again', 'Done: 13b', '§4, §6 step 6, §8, §13');
define('p3d', '3d · The scan didn\'t do it', 'new', () => strips([
  ['The code was wrong, used, or past its 2 minutes', failed('Not set up', `That code no longer works. Show a new one on ${HOST}`, 'Scan', 'qr')],
  ['Another Mac\'s code, or another device\'s', failed('Not set up', `This code isn't for this iPhone on ${HOST}. Choose Set up Face ID on this iPhone's row there.`, 'Scan', 'qr')],
  ['The code of Terminal', failed('Not set up', `This is Terminal's code. Choose Set up Face ID on this iPhone's row on ${HOST}.`, 'Scan', 'qr')],
  ['The try of the face on this iPhone failed', failed('Not set up', `Your face wasn't recognised, so ${HOST} was told nothing.`, 'Try Face ID')],
  ['A change on the Mac was not saved', failed('Not set up', `Taking access from this device was not saved. Do that again on ${HOST} first`, '', 'warn')],
  ['The Mac refused the key', failed('Not set up', 'Use a new key for Face ID for Control', 'Make a new key')],
  ['Remote access went off, or the connection closed: until it is back', failed('Not set up', 'The connection closed', '', 'offline')],
  ['The same, once it is back', failed('Not set up', 'The connection closed', 'Scan', 'offline')],
]), 'A line on screen 2. The words between the title and the button are the Mac\'s where it answered.', 'As named on each', 'Scan: the camera. Cancel: 1', '§2 (QR code), §6, §9');

// ---- Settings of a host

const FORGET = `<div class="row destructive">Forget this key</div>`;
define('p13a', '13a · Set up, not required', 'new', () => faceId(section('Control', [row('Set up', `${HOST} doesn't require it, so messages, answers and approvals don't ask for your face`), row('Key', '', '<span class="value keyid">3f2a·91c0</span>')], `To require it, open Remote access on ${HOST}. Screen Sharing works.`) + section('If Face ID changes', [row('Recovery code', `Made on ${HOST}.`)]) + section('', [FORGET], `Needs Face ID, also while it isn't required. Its recovery code goes with it.`)),
  'Nothing is said to be protected while the Mac doesn\'t require it.', 'A key in force, the switch off', 'Forget this key: F1. The switch on at the Mac: 13', '§4; tasks 5, acceptance');
define('p13', '13 · Set up and required', 'changed', () => faceId(section('Control', [row('Face ID is required', `Required by ${HOST}`, on), row('Asks again', '', '<span class="value">in 3 min</span>'), row('Key', '', '<span class="value keyid">3f2a·91c0</span>')], `Face ID protects sending, answering and approving from this iPhone, by what ${HOST} says. Reading doesn't ask. Someone holding this unlocked iPhone can act until the 5 minutes end, and can read at any time. A program on ${HOST} isn't stopped by this.`) + section('Terminal', [row('Terminal', 'Has its own key, and asks when it opens', '<span class="value">Off</span>')]) + section('If Face ID changes', [row('Recovery code', `Made on ${HOST}. Without it you need Screen Sharing.`)]) + section('', [FORGET], 'Needs Face ID. Its recovery code goes with it.')),
  'Changed: "Made", with no date and not "Unused", which the Mac can\'t know; "Last check" is gone, as the Mac says only how long is left; and what it doesn\'t stop. "Asks again" reads "at the next change" when this connection isn\'t checked.', 'A key in force, the switch on', 'Forget this key: F1', '§1, §4, §8, §13');
const noCode = (so) => section('If Face ID changes', [row('<b>This iPhone has no recovery code</b>', `If Face ID is reset or a face is added, ${so}`, icon('warn', 'color:var(--yellow);font-size:22px')), row('Make one on the Mac', `${HOST} › Settings › Remote access › this iPhone's row › Make a recovery code. Screen Sharing works.`)], 'It is shown once, there, and not here.');
define('p13b', '13b · No recovery code', 'new', () => faceId(section('Control', [row('Face ID is required', `Required by ${HOST}`, on), row('Asks again', '', '<span class="value">at the next change</span>'), row('Key', '', '<span class="value keyid">3f2a·91c0</span>')]) + noCode('only Screen Sharing brings Control back.') + section('', [FORGET], 'Needs Face ID.')),
  'Face ID works as before: a code used or gone never blocks a check. This host\'s Settings also has the line "No recovery code" under Face ID.', 'A key in force and no code, the switch on', 'A code made at the Mac: 13. Forget this key: F1', '§8, §13; tasks 5.4');
define('p13g', '13g · No recovery code, not required', 'new', () => faceId(section('Control', [row('Set up', `${HOST} doesn't require it, so messages, answers and approvals don't ask for your face`), row('Key', '', '<span class="value keyid">3f2a·91c0</span>')]) + noCode(`set it up again on ${HOST}. Screen Sharing works.`) + section('', [FORGET], 'Needs Face ID, also while it isn\'t required.')),
  'As 13b with the switch off, when no Control is lost.', 'A key in force and no code, the switch off', 'A code made at the Mac: 13a. Forget this key: F1', '§8, §13; tasks 5.4');
define('p13c', '13c · Not required for this iPhone', 'new', () => faceId(section('Control', [row('Not required for this iPhone', `Set on ${HOST}. Change it there, in Remote access.`)])),
  'Nothing is claimed about an exempt device. If it has a key too, its Key, recovery code and Forget show as in 13a.', 'Set to Not required at the Mac', 'Ended at the Mac: 13 or 13d', '§4; tasks 5, acceptance');
define('p13d', '13d · Required, and no key here', 'new', () => faceId(section('Control', [row('This iPhone only reads', `${HOST} requires Face ID, and this iPhone has no key there`, icon('eye', 'color:var(--subtle);font-size:22px')), action('Set up Face ID…')], `You allow it on ${HOST}, in Settings › Remote access. Screen Sharing works.`)),
  'An iPhone without Face ID reads "This iPhone has no Face ID. Reply from another device.", and a version that can\'t set up has no Set up.', 'No key in force, the switch on: newly paired, forgotten, or refused at the Mac', 'Set up Face ID…: 2', '§4, §9');
define('p13e', '13e · The Mac doesn\'t answer', 'new', () => faceId(section('Control', [row(`${HOST} didn't answer about Face ID`, `So this iPhone can't say what is so there.`), action('Ask again')])),
  'An error vouches for nothing, and no warning comes from it. The key, the code and Forget aren\'t shown.', 'Status failed, or no connection', 'Ask again', '§4, §13');
define('p13f', '13f · The key no longer works', 'new', () => faceId(section('Control', [row('<b>This iPhone\'s key no longer works</b>', 'iOS no longer gives it, as when Face ID is reset, a face is added or the passcode is removed.', icon('warn', 'color:var(--yellow);font-size:22px')), `<div class="row action"><div class="main">Use your recovery code…</div></div>`, action(`Scan a new code from ${HOST}…`)])),
  'Without a recovery code only the scan is here, and the line "This iPhone has no recovery code". Forget isn\'t here, since it needs the key: forget it on the Mac.', 'iOS no longer gives the key, with the switch on or off', 'Use your recovery code…: 10b. Scan: 2', '§4, §8');

// ---- Forget

define('pf1', 'F1 · Forget this key', 'new', () => phone(`${nav(back(HOST), 'Face ID')}<div class="content behind">${section('Control', [row('Face ID is required', `Required by ${HOST}`, on)])}</div><div class="scrim"></div><div class="action-sheet"><div class="group"><div class="msg"><b class="strong">Forget this key on ${HOST}?</b><br>The recovery code goes with the key. Screen Sharing is then the only way back.</div><div class="destructive">Forget key with Face ID</div></div><div class="group"><div class="cancel">Cancel</div></div></div>`, 'fixed'),
  'Asked before the prompt. Other Macs aren\'t affected.', 'Forget this key in 13, 13a, 13b or 13g', 'A face: 13d, or 1 with the switch off. Cancel, or no face: as it was. Not saved: F2', '§13; tasks 5.4');
define('pf2', 'F2 · Forgetting didn\'t go as asked', 'new', () => strips([
  ['The Mac could not save it', failed('Forgotten, but not saved', `The key is refused only until Wiffletree on ${HOST} restarts. It keeps trying to save it. If the key is there again later, forget it again.`, '', 'warn')],
  ['Cancelled, or the face not recognised', failed('Not forgotten', 'The key is as it was.', 'Try Face ID')],
  [`The answer was lost`, failed(`${HOST}'s answer didn't come`, 'It may have been forgotten. This iPhone keeps its key until it has asked.', 'Ask now', 'offline')],
]), 'A line where Forget was.', 'As named on each', 'Try Face ID; Ask now: 13 or 13d', '§5 (after a lost reply), §7');

// ---- The prompt, when it doesn't work

const kept = 'Your message is kept.';
define('pw', '7b · Each way it fails, in words', 'new', () => strips([
  ['Interrupted, as by a call', failed('Not sent', `Face ID was interrupted. ${kept}`, 'Try Face ID')],
  ['Face ID is off for Wiffletree in iOS', failed('Not sent', `Wiffletree may not use Face ID. Turn it on in iOS Settings. ${kept}`, 'Settings')],
  ['The Mac didn\'t accept this check', failed('Not sent', `${HOST} didn't accept this Face ID check. ${kept}`, 'Try Face ID')],
  ['Checked, and the Mac asks again', failed('Not sent', `Face ID is needed for this on ${HOST}. ${kept}`, 'Try Face ID')],
  ['No key in force at the Mac', failed('Not sent', `${HOST} needs Face ID for this, and this device isn't set up for it. Set it up on ${HOST}`, 'Set up', 'eye')],
  ['The connection closed before the Mac ran it', failed('Not sent', `The connection closed. ${kept}`, 'Send', 'offline')],
  ['Changed to View only meanwhile', failed('Not sent', `View only: ${HOST} refuses changes from this device. ${kept}`, '', 'eye')],
  ['The 5 minutes end between two photos', `<div class="working-bar">${icon('faceid')}Face ID to go on sending to Tide alerts</div>`],
  ['A message\'s answer was lost', `<div class="working-bar">${icon('spin')}Sending the same message again</div>`],
  ['An approval\'s answer was lost', failed(`${HOST}'s answer didn't come`, 'It may have been approved. Reading the item again before you decide.', '', 'offline')],
  ['That item turns out to be answered', failed('Answered', 'It was already answered.', '', 'check')],
]), 'Above the composer, or in the Inbox card, as screens 7 and 8. Cancelled and not recognised are 6 and 7, too many tries 9, a changed face 10. No line prompts again before a tap, and only a message and its photos are sent again by themselves.', 'A tap that needed a check', 'The button on each; the draft stays', '§5, §9, §13; tasks 5.1');

// ---- Recovery

const lostKey = (rows, foot) => phone(`${nav(back('Projects'), 'Tide alerts<small>Coordinator · waiting for you</small>', 'bordered')}<div class="chat-fill behind"><div class="chat"><div class="md"><p>Should the alert also go to the station page, or only to notifications?</p></div></div></div><div class="sheet"><div class="grabber"></div><div class="sheet-title">This iPhone's key no longer works</div><div class="section-foot lead">iOS no longer gives it, as when Face ID is reset, a face is added or the passcode is removed. You can still read ${HOST}. ${kept}</div><div class="list">${rows.join('')}</div>${foot}${button('Keep reading', 'plain')}</div>`, 'fixed');
const scanRow = row('Scan a new code from '.concat(HOST), 'Shown in its Remote access. Screen Sharing works, on another screen.', chev);
define('p10', '10 · A new face', 'changed', () => lostKey([row('Use your recovery code', 'From anywhere. It works once.', chev), scanRow], ''),
  'The words name every reason iOS may end a key, and no screen is said to need someone at the Mac. Terminal has its own key: the code doesn\'t restore it.', 'A tap that needs a check, the key ended, a code made', 'Code: 10b. Scan: 2. Keep reading: the draft stays', '§8, §13');
define('p10a', '10a · A new face, and no code', 'new', () => lostKey([scanRow], `<div class="section-foot lead">This iPhone has no recovery code. After setting it up again, make one on ${HOST}.</div>`),
  'Only what can be done is offered.', 'The same, with no code', 'Scan: 2. Keep reading', '§8; tasks 5.4');
const does = section('What it does', [row('Replaces this iPhone\'s key on '.concat(HOST)), row(`Leaves a note in the Inbox`, `It can be dismissed only on ${HOST}. Whoever has Control could still have an agent erase it.`), row('Doesn\'t restore Terminal')]);
const typed = (text) => `<div class="list"><div class="row"><div class="main keyid typed">${text}</div></div></div>`;
define('p10b', '10b · Typing the code', 'changed', () => phone(`${nav('Cancel', 'Recovery code')}<div class="content"><div class="section-head">Code from ${HOST}</div>${typed(CODE.join('<br>'))}<div class="section-foot">Capitals, spaces and hyphens don't matter. It works once. Keep it until this iPhone says that it worked.</div>${does}${button('Continue with Face ID', 'filled', 'faceid')}</div>`),
  'The iPhone makes a new key and tries it with your face before the code is sent. O counts as 0, and I and L as 1. Changed: keep the code until it worked.', 'Use your recovery code', 'Continue: 10f, 10c or 10d. Cancel: 10', '§8');
define('p10c', '10c · The code isn\'t taken', 'new', () => strips([
  ['Too short, too long, or a letter no code has. Nothing is sent', failed('Check the code', 'A recovery code has 26 letters and numbers, and none is a U.', '', 'warn')],
  ['Refused by the Mac', failed('That recovery code doesn\'t work', 'Check what you typed. If it was used, or the key was forgotten, set Face ID up again on the Mac.', 'Scan', 'warn')],
  ['The face not recognised: the code was not sent', failed('Not sent', 'Your face wasn\'t recognised. The code was not sent.', 'Try Face ID')],
  ['The Mac could not save it', failed('It didn\'t work', 'It could not be saved. The code is unspent, and the key before it is as it was.', 'Try again', 'warn')],
  ['The Mac refused the new key', failed('It didn\'t work', 'Use a new key for Face ID for Control. This didn\'t use the code.', 'Make a new key')],
]), 'A line under the code, which stays as typed. A wrong code, a used one and none made all get the one sentence.', 'Continue in 10b', 'The button on each', '§8, §9');
define('p10d', '10d · No answer', 'new', () => phone(`${nav('', 'Recovery code')}<div class="content">${section('Asking '.concat(HOST), [row('<b>It may have worked</b>', `${HOST}'s answer didn't come. This iPhone keeps its new key and asks which one ${HOST} has.`, icon('spin', 'font-size:22px;color:var(--cyan)'))], 'Keep your code until this iPhone says that it worked.')}${button('Ask now')}${button('Later', 'plain')}</div>`),
  'The code isn\'t called used, and no key is deleted, before the Mac has said which key it has.', 'The answer to the code was lost', 'The new key: 10f. The old one: 10b, with the same code', '§8 (a lost reply)');
define('p10f', '10f · It worked: destroy the code', 'new', () => phone(`${nav('', 'Recovery code')}<div class="explainer short"><div class="art">${icon('check')}</div><h2>Your recovery code worked</h2><p>${HOST} has this iPhone's new key.</p><div class="points"><div>${icon('trash')}<p><b>Destroy this code</b><span>The one you typed. If an older copy of the Mac's data came back, it would work again for whoever has it and this iPhone's pairing key.</span></p></div><div>${icon('lock')}<p><b>This iPhone has no recovery code now</b><span>Make one on ${HOST}, in Settings › Remote access, when you can. Screen Sharing works.</span></p></div></div>${button('I destroyed it')}</div>`),
  'Only once the Mac has said that the new key is the one in force. It doesn\'t go away by itself. Then your waiting message needs a tap on Send, which asks for your face.', 'Recovery confirmed by the Mac\'s status', 'I destroyed it: back, the draft still there. Settings: 13b', '§8, §13; tasks 5.4');

// ---- An older app

define('p12', '12 · An older app', 'changed', () => phone(`${nav(back('Projects'), 'Tide alerts<small>Coordinator · working</small>', 'bordered')}<div class="chat-fill"><div class="chat"><div class="md"><p>Should the alert also go to the station page, or only to notifications?</p></div></div></div><div class="composer" style="flex-wrap:wrap"><div class="err">${icon('warn')} ${HOST} needs Face ID for this, and this device isn't set up for it. Set it up on ${HOST} <b>Try again</b></div><div class="field draft">Both, under the tide table.</div><span class="round mic">${icon('mic')}</span><span class="round send">${icon('up')}</span></div>`),
  'Today\'s app shows the Mac\'s words, now the contract\'s. With a key in force they are "Face ID is needed for this on Studio Mac". It keeps the draft; nothing in it is built for this.', 'An app from before this, the switch on', 'Updating the app', '§9');

// ---- The Inbox

const card = (text, more) => `<div class="ask fid-note"><span class="icon-tile">${icon('faceid')}</span><div><div class="from">${HOST} · Face ID</div><div class="q">${text}</div><div class="detail">${more}</div></div></div>`;
const R = `${PHONE} (${PHONE_ID})`;
const NOTES = {
  recovered: card(`A recovery code was used for ${R}`, `It gave that device a new Face ID key. Destroy that code. Not you? Look in Remote access on ${HOST}.`),
  key_allowed: card(`Face ID for Control was allowed on ${R}`, `It was allowed on ${HOST}. Not you? Forget its key there, in Remote access.`),
  exempted: card('MacBook Air (a7c35d18) was set to Not required', `While that is so, it needs no Face ID for Control. Not you? Look in Remote access on ${HOST}.`),
  required_off: card('Require Face ID for Control was turned off', `29 Nov at 14:20. If you didn't expect this, look in Remote access on ${HOST}.`),
  switch_lost: card('Face ID was needed for Control, though no one may have turned it on', `From 30 Nov at 9:38, because its setting was missing, damaged, didn't fit ${HOST}, or couldn't be read. Remote access on ${HOST} says what is so now, and turns it off.`),
  not_allowed: card('Something about Face ID for Old iPhone (2e90d7a5) is not allowed', `It is in Wiffletree's store on ${HOST}, and gives nothing. Damage, or that Mac's key made anew, can do this too. Look in Remote access there.`),
  not_saved: card(`Taking Face ID for Control away from ${R} was not saved`, `After Wiffletree restarts it may count again, and an exemption needs no face. Do it again on ${HOST}, or remove the device there.`),
};
const inbox = (kinds, foot) => phone(`<div class="large-title">Inbox</div><div class="seg"><span class="on">Needs you · 7</span><span>Answered</span></div><div class="content" style="padding-top:12px">${kinds.length === 4 ? '<div class="group-head">Face ID for Control</div>' : ''}${kinds.map((k) => NOTES[k]).join('')}${foot ? `<div class="section-foot">Only ${HOST} can dismiss these. A change that is saved later takes its own note away.</div>` : ''}</div>${tab('Inbox')}`);
define('pn1', '15 · Notes in the Inbox', 'new', () => inbox(['recovered', 'key_allowed', 'exempted', 'required_off'], false),
  'A recovery, a key allowed, a device exempted, turned off. They are where Terminal\'s notes are today, under what needs an answer and above the pull requests. None has a button and none swipes. They count in the badge. The note doesn\'t say who did it.', 'Each change at the Mac', 'Dismissed at the Mac only', '§10, §13; tasks 5.3, 5.4');
define('pn2', '15b · Notes, scrolled', 'new', () => inbox(['switch_lost', 'not_allowed', 'not_saved'], true),
  'The setting lost, not allowed, not saved. "Not allowed" about more than are listed reads "3 more entries about Face ID are not allowed". A kind this app doesn\'t know shows nothing.', 'As 15', 'As 15', '§10, §13; tasks 5.3, 5.4');

// ---- The warnings

const W = (n, host = HOST, time = TIME) => [n, host, time];
const wide = (n, what, from) => {
  define(`w${n}`, `W${n} · ${what}, in Settings`, 'new', () => settingsWith([W(n)], n === 3 ? '' : row('Face ID', n === 1 ? 'Set up, not required' : 'Required', chev)), 'On that host\'s Settings, above everything else. Dismiss is on this iPhone only; the Mac can\'t take it back, and it stays over a restart of the app. It isn\'t in the Inbox and isn\'t a notification.', from, 'Dismiss. A later one of the same kind takes its place', '§13; tasks 5.4, 5.5');
  define(`w${n}c`, `W${n}c · ${what}, above a conversation`, 'new', () => chat([W(n)]), 'Above every conversation of that host, while it is open too. Reading and sending go on under it. At the largest text it takes at most half the screen and scrolls, with its Dismiss at its end.', from, 'Dismiss, here or in Settings: gone in both', '§13; tasks 5.4, 5.5');
};
wide(1, 'It is off', 'It was on when last asked, and is off');
wide(2, 'It is older or different', 'A lower number, or the same with another change, than was kept');
wide(3, 'It isn\'t offered', 'It was on when last asked, this iPhone has Control, and the host doesn\'t offer the check. Said once until it has offered it again');
define('w12', 'W4 · Two at once, in Settings', 'new', () => settingsWith([W(1), W(2)], row('Face ID', 'Set up, not required', chev)), 'Each has its own words and its own Dismiss. Neither hides the other. 3 can be beside an earlier 1 or 2 too.', 'Off, and an older or different setting, in one answer', 'Each Dismiss leaves the other', '§13; tasks 5.4');
define('w12c', 'W4c · Two at once, above a conversation', 'new', () => chat([W(1), W(2)]), 'The conversation is under them, and scrolls.', 'As W4', 'As W4', '§13; tasks 5.4');
define('w5a', 'W5 · Two hosts: the first', 'new', () => chat([W(1)]), 'Each host\'s warning is only on that host\'s Settings and conversations, and names it.', 'Studio Mac is off; Office mini isn\'t offered', 'Dismiss here leaves Office mini\'s', '§13; tasks 5.4');
define('w5b', 'W5b · Two hosts: the second', 'new', () => chat([W(3, OTHER, '28 Nov 2026 at 18:02')], 'Station map', OTHER), 'The same iPhone, after switching to the other host.', 'As W5', 'Dismiss here leaves Studio Mac\'s', '§13; tasks 5.4');

const UNCHANGED = {
  u0: { name: '0 · Pair again', from: 'An own ticket, in flight', to: 'As approved', contract: 'none' },
  u4: { name: '4 · The prompt when sending', from: 'A tap on Send, not checked', to: 'A face: sent. Else 6, 7, 7b, 9, 10', contract: '§9' },
  u5: { name: '5 · The prompt when approving', from: 'A tap in the Inbox, not checked', to: 'A face: done. Else 6, 8, 7b, 9, 10', contract: '§9' },
  u6: { name: '6 · Not recognised', from: 'A face that isn\'t yours', to: 'Again, or 7', contract: '§13' },
  u7: { name: '7 · Failed, draft kept', from: 'Cancelled, or not recognised', to: 'Try Face ID', contract: '§13' },
  u8: { name: '8 · Failed in the Inbox', from: 'The same, in the Inbox', to: 'Try Face ID', contract: '§13' },
  u9: { name: '9 · Locked by iOS', from: 'Too many tries', to: 'Unlock, then Try Face ID', contract: 'lockout 1' },
  u11: { name: '11 · No key yet', from: 'The switch on, no key in force', to: 'Set up: 2', contract: '§9' },
  u14: { name: '14 · From a notification', from: 'A notification, when they exist', to: 'Open', contract: 'none' },
};
drawScreens(UNCHANGED);
