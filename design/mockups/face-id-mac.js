// Page 11's changed and new Mac screens. Quoted errors are the contract's, word for word.

const btn = (label, kind = '') => `<span class="mbtn ${kind}">${label}</span>`;
const line = (text, ...right) => `<div class="mrow"><span class="grow">${text}</span>${right.join('')}</div>`;
const title = (text, ...right) => `<div class="mrow"><span class="t grow">${text}</span>${right.join('')}</div>`;
const hint = (text) => `<div class="hint">${text}</div>`;
const mcard = (body, kind = '') => `<div class="mcard ${kind}">${body}</div>`;
const warned = (text) => `<div class="mwarn">${icon('warn')}<span>${text}</span></div>`;
const acts = (...buttons) => `<div class="mrow"><span class="grow"></span>${buttons.join('')}</div>`;
const named = (name, id) => `${name} <span class="hint keyid">${id}</span>`;
const ROBIN = named(PHONE, PHONE_ID);
const switchRow = (on) => title('Require Face ID for Control', `<span class="mswitch${on ? ' on' : ''}"></span>`);

function mac(main, { sheet = '', side = 'Remote access', height = 0 } = {}) {
  const entries = ['General', 'Appearance', 'Remote access', 'Disk'].map((e) => `<div class="e${e === side ? ' on' : ''}">${e}</div>`).join('');
  return `<div class="mac"><div class="tb"><div class="lights"><span></span><span></span><span></span></div><b>Settings</b></div>
    <div class="body" style="min-height:${height}px"><div class="side"><div class="h">This Mac</div>${entries}</div><div class="main">${main}</div></div>
    ${sheet ? `<div class="scrim"></div><div class="msheet">${sheet}</div>` : ''}</div>`;
}

const inbox = (main) => `<div class="mac"><div class="tb"><div class="lights"><span></span><span></span><span></span></div><b>Wiffletree · Inbox</b></div><div class="notes">${main}</div></div>`;

const level = (can) => `<span class="segm"><span${can === 'Control' ? ' class="on"' : ''}>Control</span><span${can === 'View only' ? ' class="on"' : ''}>View only</span></span>`;
const state = (tone, glyph, text, ...below) => `<span class="fid"><span class="state ${tone}">${icon(glyph)}${text}</span>${below.map((b) => `<small>${b}</small>`).join('')}</span>`;
const link = (text) => `<span class="lnk">${text}</span>`;
const KEY = 'Key <span class="keyid">3f2a·91c0</span>';
const deviceRow = (name, id, can, faceId, last) => `<span>${named(name, id)}</span>${level(can)}${faceId}<span>${last}</span>${btn('Remove', 'danger')}`;
const devices = (...rows) => mcard(`<div class="t">Paired devices</div><div class="tbl fidtbl"><span class="hd">Device</span><span class="hd">Can</span><span class="hd">Face ID</span><span class="hd">Last connected</span><span></span>${rows.join('')}</div>`);
const SECOND_KEY = 'Key <span class="keyid">c40d·77e1</span>';
const OF_A_KEY = [link('Set up again…'), `${link('Not required…')} · ${link('Forget key…')}`];
const CODE_MADE = ['Recovery code made', link('Make a new code…'), ...OF_A_KEY];
const NO_CODE = ['<b>No recovery code</b>', link('Make a recovery code…'), ...OF_A_KEY];
const TRAVEL = 'Travel iPhone (e07b52c4)';
const NEEDS_NO_FACE = 'It is set to Not required, so it needs no face. A recovery code is for its Face ID key.';
// A device with a key that is set to Not required.
const exemptWithKey = (...facts) => deviceRow('Travel iPhone', 'e07b52c4', 'Control', state('yellow', 'warn', 'Not required', 'Key <span class="keyid">91be·04d7</span>', ...facts, link('Set up again…'), `${link('Require it again')} · ${link('Forget key…')}`), '4 days ago');
const ROWS = {
  exemptCode: exemptWithKey('Full Control with no face', 'Recovery code made', link('Make a new code…')),
  exemptNoCode: exemptWithKey('Full Control with no face', '<b>No recovery code</b>', link('Make a recovery code…')),
  exemptOffNoCode: exemptWithKey('<b>No recovery code</b>', link('Make a recovery code…')),
  robinReady: deviceRow(PHONE, PHONE_ID, 'Control', state('green', 'check', KEY, ...CODE_MADE), 'Connected now'),
  robinChecked: deviceRow(PHONE, PHONE_ID, 'Control', state('green', 'check', KEY, 'Checked, 3 min left', ...CODE_MADE), 'Connected now'),
  robinNoCode: deviceRow(PHONE, PHONE_ID, 'Control', state('green', 'check', KEY, ...NO_CODE), 'Connected now'),
  robinNone: deviceRow(PHONE, PHONE_ID, 'Control', state('subtle', 'eye', 'No key', link('Set up Face ID…')), 'Connected now'),
  robinUnreachable: deviceRow(PHONE, PHONE_ID, 'Control', state('subtle', 'eye', 'No key'), 'Yesterday'),
  second: deviceRow('Work iPhone', 'b81f04c9', 'Control', state('green', 'check', SECOND_KEY, ...CODE_MADE), '2 hours ago'),
  notSavedExempt: deviceRow('MacBook Air', 'a7c35d18', 'Control', state('yellow', 'warn', 'Not required was not saved', 'No key', 'Reads only', link('Try again')), 'Yesterday'),
  old: deviceRow('Old iPhone', '2e90d7a5', 'Control', state('subtle', 'eye', 'No key', 'Reads only', `${link('Set up Face ID…')} · ${link('Not required…')}`), '3 weeks ago'),
  laptop: deviceRow('MacBook Air', 'a7c35d18', 'Control', state('yellow', 'warn', 'Not required', 'Full Control with no face', link('Require it again')), 'Yesterday'),
  tablet: deviceRow('Spare iPhone', '94c6e1f8', 'View only', `<span class="state subtle">View only</span>`, '3 days ago'),
};

const WHAT_IT_STOPS = 'It is for someone with your unlocked iPhone, or a copy of its pairing key. <b>It doesn\'t stop a program on this Mac.</b> A program running as you, an agent included, can act without it and can turn it off, and nothing here may show that it did.';
const ON = 'On. Messages, answers, approvals and changes need a Face ID check, which covers 5 minutes, or a device set to Not required. Reading doesn\'t.';
const PROBLEM = {
  missing: 'its saved setting is missing',
  not_sealed: 'its saved setting is damaged, or doesn\'t fit this Mac',
  unreadable: 'its saved setting can\'t be read',
};
const REWRITTEN = 'That writes the setting anew. To have it on with the setting written anew, turn it off and then on again, which needs a recovery code.';
const NOT_READ = 'If that can\'t be saved, it is off only until Wiffletree restarts.';
const problemCard = (why, reachable = true) => mcard(`${switchRow(true)}${warned(`<b>On because ${PROBLEM[why]}.</b> You may not have turned it on. Damage can do this, and so can a program on this Mac.`)}
  ${hint(`${reachable ? 'Paired devices can read. Changes need Face ID, or a device set to Not required. ' : ''}This Mac\'s own app works as always.`)}
  ${hint(`Didn't want it? Turn it off here. ${why === 'unreadable' ? NOT_READ : REWRITTEN}`)}`, 'warn');

const desk = (draw) => (s) => `<figure class="desk" id="${s.id}">${draw()}${caption(s)}</figure>`;
const define = (id, name, status, draw, note, from, to, contract) => screen(id, name, status, { note, from, to, contract, draw: desk(draw) });

// ---- Setting a phone up

const codeCard = (replaces) => mcard(`<div class="mrow">${icon('faceid')}<span class="t grow">Set up Face ID for ${ROBIN}</span><span class="hint">1:42 left</span></div>
  <div class="keypair"><div class="fake-qr still"></div><span class="hint" style="flex:1"><b>Scan this with that iPhone</b><br>In Wiffletree on the iPhone: Settings › ${HOST} › Set up Face ID. The code works once, only for that iPhone, and only while this shows. Anyone who sees this screen can scan it.<br><br>A phone can't scan its own screen. If that iPhone shows this Mac, show it on another screen too.</span></div>
  ${replaces ? warned('<b>Allowing a new key replaces this iPhone\'s key and ends its recovery code.</b> Until you allow it, the key and the code stay as they are.') : ''}
  ${hint('This Mac can\'t tell whether the key needs a face. It trusts the app you set up.')}
  ${acts(btn('New code'), btn('Cancel'))}`, 'new');

define('m1', 'M1 · The code', 'changed', () => mac(codeCard(false)),
  'For a Control device, with remote access on. Made at the click, for 2 minutes and one use, and shown only as this picture: no text to copy. The card below it no longer shows a switch that can\'t go on yet.',
  'Set up Face ID… on a device without a key', 'The iPhone scans it: M1c. Cancel, 2 minutes or New code: the code is void', '§6 steps 1 and 2');
define('m1b', 'M1b · The code, for a device that has a key', 'new', () => mac(codeCard(true)),
  'The same card, with what a new key ends.', 'Set up again… on a device with a key', 'As M1', '§6 step 6, §8');
define('m1c', 'M1c · Before it asks', 'new', () => mac(mcard(`<div class="mrow">${icon('faceid')}<span class="t grow">The code was used for ${ROBIN}</span></div>${hint('Read what the iPhone in your hand says. In 4 seconds you\'re asked about it here.')}${acts(btn('Decline'))}`, 'warn')),
  'For 6 seconds there is no Allow, so what you read on the iPhone is about this request. Decline works at once.', 'A right scan', 'After 6 seconds: M4. Decline: forgotten', '§6 step 5; tasks 3, acceptance');
const USED = 'something else may have this iPhone\'s pairing key: remove the iPhone, pair it again, and treat this Mac as possibly compromised.';
define('m4', 'M4 · Allow, after the phone\'s word', 'changed', () => mac(mcard(`<div class="mrow">${icon('faceid')}<span class="t grow">The code was used for ${ROBIN}. What does the iPhone in your hand say?</span></div>
  <div class="keypair"><span class="hint"><b>"${HOST} has this iPhone's key"</b><br>Allow.<br><br><b>"This code was already used", or anything else</b><br>Decline. If it says already used, ${USED}</span></div>
  ${hint('Used 10 seconds ago from 192.0.2.14. Its key is <span class="keyid">3f2a·91c0…</span>')}
  <div class="mrow">${btn('Remove this iPhone…', 'danger')}<span class="grow"></span>${btn('Decline')}${btn(`It says ${HOST} has its key, Allow`)}</div>`, 'warn')),
  'Changed: "The code was used", as the Mac can\'t tell that the iPhone scanned it. Allow isn\'t highlighted, so you read the phone first. It names the full key id, and the host refuses if the request has changed. The short id and the address are for information.', 'Six seconds after a right proof', 'Allow: M5, M4c or M4d. Decline: forgotten. Another key: M4b', '§6 step 5');
define('m4b', 'M4b · Another key was offered', 'new', () => mac(mcard(`<div class="mrow">${icon('warn')}<span class="t grow">Another key was offered with the code for ${ROBIN}</span></div>${hint(`Nothing can be allowed with this code. Decline. If the iPhone says already used, ${USED}`)}${acts(btn('Remove this iPhone…', 'danger'), btn('Decline', 'primary'))}`, 'warn')),
  'There is no Allow, for good. It shows also if the second key comes while M1c or M4 shows.', 'A second key with the same code', 'Decline', '§6 steps 3 and 5');
define('m4c', 'M4c · Nothing was allowed', 'new', () => mac(mcard(`<div class="mrow">${icon('warn')}<span class="t grow">Nothing was allowed for ${ROBIN}</span></div>${hint('It could not be saved. A key and a recovery code this iPhone already had are as they were. The request is gone.')}${acts(btn('Show a new code'))}`, 'warn')),
  'Said once this Mac has looked again. If the answer was lost, it says whether the key is allowed now.', 'Allow in M4 could not be saved', 'Show a new code: M1', '§6 step 6, §7');
const refusedCard = (what, words, ...buttons) => mcard(`<div class="mrow">${icon('warn')}<span class="t grow">${what}</span></div>${hint(words)}${acts(...buttons)}`, 'warn');
define('m4d', 'M4d · Allow was refused', 'new', () => mac(['Turn on remote access first.', `Taking access from this device was not saved. Do that again on ${HOST} first.`, 'Face ID for Control is not available in this version of Wiffletree.'].map((words) => refusedCard(`Nothing was allowed for ${ROBIN}`, words, btn('Close'))).join('') + refusedCard(`Nothing was allowed for ${ROBIN}`, 'That request is no longer waiting.', btn('Show a new code'))),
  'Said once this Mac has looked again. One card at a time, with that refusal\'s own words alone. Show a new code is there only where it isn\'t refused too. A View only device reads "Robin\'s iPhone needs Control to use Face ID for Control", and has none.', 'Allow in M4 was refused', 'Close. Show a new code: M1', '§6, §7, §9');
define('m5', 'M5 · Allowed: the next step', 'new', () => mac(`${mcard(`<div class="mrow">${icon('check')}<span class="t grow">Face ID is set up for ${ROBIN}</span></div>${line('Next, make its recovery code. Without one, after a change of faces it is set up again here.', btn('Make a recovery code…', 'primary'))}`, 'new')}`),
  'In place of the setup card, until a code is made.', 'Allow in M4', 'Make a recovery code…: M2b', '§8');

// ---- The recovery code

define('m2b', 'M2b · The recovery code', 'changed', () => mac('', { height: 480, sheet: `<h3>Save the recovery code for ${ROBIN}</h3>
  <p>If this iPhone's faces change, this gives it a new Face ID key here, from anywhere, once. It's shown only now.</p>
  <div class="keypair"><span class="keyid" style="font-size:20px;line-height:1.5;white-space:normal">${CODE.join('<br>')}</span></div>
  <p><b class="strong">Keep it where your iPhone's passcode alone doesn't open it,</b> such as on paper. Someone with this code and your iPhone, or a copy of its pairing key, can control your agents.</p>
  <p>Anyone who sees this screen can read it. It is for this iPhone on this Mac, and stops working if you forget its key, set it up again, change it to View only or remove it. It doesn't help with a replaced iPhone, and it doesn't restore Terminal.</p>
  <p><b class="strong">Once used, destroy it.</b></p>
  <div class="acts">${btn('I saved it', 'primary')}</div>` }),
  'No Skip, and no copy button. The code counts from before it is shown; closing the window doesn\'t unmake it, and it can\'t be shown again, only replaced. Nothing here turns the switch on.', 'M5, M7b, M8, M8b, M6', 'I saved it: back to the page', '§8; tasks 3.4');
define('m6', 'M6 · A new code in place of one', 'new', () => mac('', { height: 250, sheet: `<h3>Make a new recovery code for ${ROBIN}?</h3><p>The code it has now stops working. Destroy it.</p><div class="acts">${btn('Cancel')}${btn('Make a new code', 'primary')}</div>` }),
  '', 'Make a new code… on a device', 'Make a new code: M2b, or M6b. Cancel: as it was', '§8');
define('m6b', 'M6b · No code was made', 'new', () => mac('', { height: 250, sheet: `<h3>No recovery code was made for ${ROBIN}</h3><p>It could not be saved. A code made before is as it was.</p><div class="acts">${btn('Close')}${btn('Try again', 'primary')}</div>` }),
  'A code is shown only after it was stored.', 'The new code could not be saved', 'Try again: M2b, or M6b. Close', '§8');
define('m6c', 'M6c · Making a code was refused', 'new', () => mac([`Set up Face ID for ${PHONE} first.`, `${PHONE} needs Control to use Face ID for Control.`,`Taking access from this device was not saved. Do that again on ${HOST} first.`, 'This Mac\'s key can\'t be read.', 'Face ID for Control is not available in this version of Wiffletree.'].map((words) => refusedCard(`No recovery code was made for ${ROBIN}`, words, btn('Close'))).join('')),
  'One at a time, by its cause. Try again isn\'t offered, as it would be refused again.', 'The key or the level went while the page was open, or as named on each', 'Close', '§8, §9, §11');

// ---- Turning it on

define('m7', 'M7 · No key yet', 'new', () => mac(`${mcard(`${title('Require Face ID for Control', '<span class="state subtle">Off</span>')}${line('Set up Face ID for a device first', btn(`Set up ${R}…`, 'primary'))}`)}${devices(ROWS.robinNone, ROWS.tablet)}`),
  'The switch isn\'t shown while it can\'t go on: the next step is there instead, in the contract\'s words. With several devices the button reads "Choose a device…".', 'Remote access on, no Control device\'s key in force', 'Set up: M1', '§9, §10; tasks 3.4');
define('m7d', 'M7d · No key yet, and remote access off', 'new', () => mac(`${mcard(title('Let other devices use this Mac\'s Wiffletree', '<span class="mswitch"></span>'))}${mcard(`${title('Require Face ID for Control', '<span class="state subtle">Off</span>')}${hint('Turn on remote access first. Then set up Face ID for a device.')}`)}${devices(ROWS.robinUnreachable, ROWS.tablet)}`),
  'Set up, here and on each row, and Set up again are offered only with remote access on.', 'As M7, with remote access off', 'Remote access on: M7', '§6 step 1, §9');
define('m7b', 'M7b · A key, and no code', 'new', () => mac(`${mcard(`${title('Require Face ID for Control', '<span class="state subtle">Off</span>')}${line('Make a recovery code for a device first', btn(`Make one for ${R}…`, 'primary'))}${line(`<b>${TRAVEL}.</b> ${NEEDS_NO_FACE}`, btn('Make a recovery code…'))}`)}${devices(ROWS.robinNoCode, ROWS.exemptOffNoCode, ROWS.tablet)}`),
  'A device set to Not required counts only with a key and code of its own. Also after the only code was spent or went with its key while the switch is off.', 'A key in force, no code for any such device', 'Make one: M2b, and then the switch is here', '§8, §9, §10; tasks 3.4');
define('m7c', 'M7c · Refused at the click', 'new', () => mac('', { height: 290, sheet: `<h3>Make a recovery code for a device first</h3><p>The code was used, or went with its key, while this page was open. Require Face ID is still off. Nothing else changed for any device.</p><div class="acts">${btn('Cancel')}${btn(`Make one for ${R}…`, 'primary')}</div>` }),
  'Only if the last code went between drawing and clicking. The same for the last key, with "Set up Face ID for a device first", and Set up… only with remote access on.', 'Require Face ID in M2, refused', 'Make one: M2b. Cancel: M7b', '§9; tasks 3.4');
const pick = (rows) => `<div class="pick">${rows.join('')}</div>`;
const choice = (name, id) => `<span>${named(name, id)}<small>Control · no key</small></span><span class="segm"><span class="on">Read only</span><span>Not required</span></span>`;
define('m2', 'M2 · Turning it on', 'changed', () => mac('', { height: 660, sheet: `<h3>Require Face ID for Control?</h3>
  <p>Devices without an allowed key can only read until you allow one here. Choose any that shouldn't need it.</p>
  ${pick([`<span>${ROBIN}<small>Key 3f2a·91c0 · recovery code made</small></span><span class="state green">${icon('check')}Face ID</span>`, `<span>${named('Work iPhone', 'b81f04c9')}<small>Key c40d·77e1 · no recovery code</small></span><span class="state green">${icon('check')}Face ID</span>`, `<span>${named('Travel iPhone', 'e07b52c4')}<small>Key 91be·04d7 · no recovery code</small></span><span class="state yellow">${icon('warn')}Not required</span>`, choice('MacBook Air', 'a7c35d18'), choice('Old iPhone', '2e90d7a5')])}
  <p><b class="strong">What it doesn't stop.</b> ${WHAT_IT_STOPS.replace(/<\/?b>/g, '')}</p>
  <p><b class="strong">Not required leaves the door open.</b> Anyone using that device, or with a copy of its pairing key, can run agents here with no face.</p>
  <p><b class="strong">Work iPhone (b81f04c9) has no recovery code.</b> If its faces change while this is on, only Screen Sharing brings its Control back.</p>
  <p><b class="strong">${TRAVEL} has no recovery code.</b> ${NEEDS_NO_FACE}</p>
  <p>Keep this session open until the iPhone has sent one message.</p>
  <div class="acts">${btn('Cancel')}${btn('Require Face ID', 'primary')}</div>` }),
  'New: what it doesn\'t stop, and which device has no code. At least one device must have both a key and a code; the others needn\'t. The order: H3 stores the switch first, and each Not required chosen here only once that was saved. So when the switch fails (M2c, M7c), nothing else was stored.', 'The switch, off, with a key in force and a code', 'Require Face ID: M3, M3b, M7c or M2c. Cancel: off', '§1, §8, §10; tasks 3.4');
define('m2c', 'M2c · Still off', 'new', () => mac('', { height: 240, sheet: `<h3>Require Face ID could not be saved, so it is still off</h3><p>Nothing changed for any device.</p><div class="acts">${btn('Close')}${btn('Try again', 'primary')}</div>` }),
  '', 'Require Face ID in M2 could not be saved', 'Try again: M2c or M3. Close: off', '§9, §10');
define('m2d', 'M2d · Off, and it can go on', 'new', () => mac(`${mcard(`${switchRow(false)}${hint('Off. Every Control device, and anyone with a copy of its pairing key, can message agents, which is the same as running commands on this Mac.')}${hint(WHAT_IT_STOPS)}`)}${devices(ROWS.robinReady, ROWS.tablet)}`),
  'What it doesn\'t stop is said here too, where it is turned on.', 'A key in force and its code', 'The switch: M2', '§1, §10; tasks 3.4');

// ---- On

define('m3', 'M3 · On', 'changed', () => mac(`${mcard(`${switchRow(true)}${hint(ON)}${hint(WHAT_IT_STOPS)}`)}${devices(ROWS.robinChecked, ROWS.exemptCode, ROWS.laptop, ROWS.old, ROWS.tablet)}${mcard(hint(`<b>${TRAVEL} and MacBook Air (a7c35d18) have Control with no face.</b> Anyone using one of them, or with a copy of its pairing key, has it too.`), 'warn')}`),
  'Each row says in words what it has. Changed: only that a recovery code was made. The Mac doesn\'t know when from this, whether you kept it, or whether it works until someone types it.', 'Require Face ID in M2', 'Each row\'s links; the switch: M9', '§4, §8, §10');
define('m3b', 'M3b · On, and a Not required was not saved', 'new', () => mac(`${mcard(`${switchRow(true)}${hint(ON)}`)}${devices(ROWS.robinReady, ROWS.notSavedExempt)}`),
  'One that could not be saved says so on its row, until it is done or the page is closed. It was chosen in M2, so Try again asks nothing.', 'Require Face ID in M2: the switch was saved, and one Not required was not', 'Try again: M3, or M3b again', '§7, §10');
define('m8', 'M8 · On, one device has no code', 'new', () => mac(`${mcard(`${switchRow(true)}${hint(ON)}`)}${mcard(line(`<b>${R} has no recovery code.</b> Face ID works as before. If its faces change, only Screen Sharing brings its Control back.`, btn('Make a recovery code…', 'primary')), 'warn')}${mcard(line(`<b>${TRAVEL} has no recovery code.</b> ${NEEDS_NO_FACE}`, btn('Make a recovery code…')), 'warn')}${devices(ROWS.robinNoCode, ROWS.exemptNoCode, ROWS.second)}`),
  'A code used or gone never turns the switch off and never blocks a check.', 'On; a code was used or went with its key; another device has one', 'Make a recovery code…: M2b', '§8; tasks 3.4');
define('m8b', 'M8b · On, no device has a code', 'new', () => mac(`${mcard(`${switchRow(true)}${hint(ON)}`)}${mcard(`<div class="t">No device has a recovery code</div>${hint('Face ID works as before. If you turn Require Face ID off, it needs a code to go on again.')}${line(`<b>${R}.</b> If its faces change, only Screen Sharing brings its Control back.`, btn('Make a recovery code…'))}${line(`<b>${TRAVEL}.</b> ${NEEDS_NO_FACE}`, btn('Make a recovery code…'))}`, 'warn')}${devices(ROWS.robinNoCode, ROWS.exemptNoCode)}`),
  'One button for each device whose key is in force. When none is, it offers Set up Face ID… instead. It is never said of a View only device.', 'On; the last code was used or went with its key', 'Make a recovery code…: M2b', '§8; tasks 3.4');

// ---- Off again

const OPENS = 'very Control device, and anyone with a copy of its pairing key, can then change things here with no face.';
const AGAIN = 'To turn it on again needs at least one device with a key and a recovery code.';
const offSheet = (...words) => mac('', { height: 260, sheet: `<h3>Turn off Require Face ID for Control?</h3><p>${words.join(' ')}</p><div class="acts">${btn('Cancel')}${btn('Turn off', 'danger')}</div>` });
define('m9', 'M9 · Turning it off', 'new', () => offSheet(`E${OPENS}`, 'Keys and recovery codes stay.', AGAIN),
  'It works in every state in which it is on.', 'The switch, on', 'Turn off: off, or M10. Cancel: on', '§10');
define('m9b', 'M9b · The same, with remote access off', 'new', () => offSheet(`Once remote access works, e${OPENS}`, 'Keys and recovery codes stay.', AGAIN),
  '', 'The switch in M11d', 'Turn off: off, or M10b. Cancel: on', '§10');
define('m9c', 'M9c · The same, while this Mac\'s key can\'t be read', 'new', () => offSheet('If this Mac\'s key still can\'t be read, it is off only until Wiffletree restarts.', `Once remote access works, e${OPENS}`),
  'The host tries the key again at the click.', 'The switch in M12', 'Turn off: off, or M10c. Cancel: on', '§10');
define('m9d', 'M9d · The same, in a version that can\'t set up', 'new', () => offSheet(`E${OPENS}`, 'Keys and recovery codes stay.', 'This version of Wiffletree can\'t turn it on again.'),
  '', 'The switch in M18', 'Turn off: M18b. Cancel: on', '§11');
const UNSAVED = warned('<b>Require Face ID could not be saved, so it is off only until Wiffletree restarts.</b> Then what is stored counts again, and it may be on.');
const OFF_TITLE = title('Require Face ID for Control', '<span class="state subtle">Off</span>');
const KEY_UNREAD = mcard(`${title('Let other devices use this Mac\'s Wiffletree', '<span class="mswitch on"></span>')}${warned('<b>Remote access isn\'t working: this Mac\'s key can\'t be read.</b> Turn it off and on to try again, or restart Wiffletree. If macOS asks whether Wiffletree may use its key, answer it on this screen.')}`, 'warn');
const RETRY = line('Wiffletree doesn\'t try again by itself.', btn('Try to save it as off', 'primary'));
define('m10', 'M10 · Off only until a restart', 'new', () => mac(`${mcard(`${switchRow(false)}${UNSAVED}${RETRY}`, 'warn')}${devices(ROWS.robinReady, ROWS.tablet)}`),
  'Drawn off, because it is off. It stays until a try is saved, the switch is turned on, or Wiffletree restarts.', 'Turn off could not be saved', 'Try to save it as off: off, or M10 again. The switch: M2. A restart: what is stored', '§7, §9, §10; tasks 3.4');
define('m10b', 'M10b · The same, where it can\'t go on', 'new', () => mac(`${mcard(`${OFF_TITLE}${UNSAVED}${RETRY}${line('Make a recovery code for a device first', btn(`Make one for ${R}…`))}`, 'warn')}${devices(ROWS.robinNoCode, ROWS.tablet)}`),
  'No switch where turning it on would be refused: the next step is there, as in M7, M7b and M7d, and none in a version that can\'t set up.', 'As M10, with no key or no code', 'Try to save it as off. The next step', '§9, §10');
define('m10c', 'M10c · The same, while this Mac\'s key can\'t be read', 'new', () => mac(`${KEY_UNREAD}${mcard(`${OFF_TITLE}${UNSAVED}`, 'warn')}`),
  'Once the key was read, it is M10 or M10b.', 'Turn off in M9c, the key still not read','The key read: M10 or M10b. A restart: what is stored', '§10 (Read once)');

// ---- On though no one turned it on

define('m11', 'M11 · On, its setting is missing', 'new', () => mac(`${problemCard('missing')}${devices(ROWS.robinReady, ROWS.old)}`),
  'A later change of a key or exemption writes the setting again; then this line goes and it stays on.', 'Read at the start: no setting, beside an allowed key or exemption', 'The switch: M9', '§10 (missing); tasks 3.4');
define('m11b', 'M11b · On, its setting doesn\'t fit', 'new', () => mac(`${problemCard('not_sealed')}${devices(ROWS.robinReady, ROWS.old)}`),
  'Damage, a program, or a key this Mac made anew. It doesn\'t say which, because the Mac can\'t tell.', 'Read at the start: a setting whose seal is wrong', 'The switch: M9', '§10 (not_sealed); tasks 3.4');
define('m11c', 'M11c · On, its setting can\'t be read', 'new', () => mac(`${problemCard('unreadable')}${devices(deviceRow(PHONE, PHONE_ID, 'Control', state('subtle', 'eye', 'No key found'), 'Connected now'), ROWS.tablet)}`),
  '"No key found" and not "No key": the reason may be that this Mac\'s own key can\'t be read, and then no device\'s can be told. Nothing is offered that would be refused then. A key that was found shows as ever.', 'Read at the start: the setting, or this Mac\'s key, can\'t be read', 'The switch: M9, then M10 if it can\'t be saved', '§10 (unreadable); tasks 3.4');
define('m11d', 'M11d · The same, with no device and remote access off', 'new', () => mac(`${mcard(title('Let other devices use this Mac\'s Wiffletree', '<span class="mswitch"></span>'))}${problemCard('not_sealed', false)}`),
  'The switch shows, and turns off, also here. Otherwise a Mac that was moved would be on with nowhere to turn it off.', 'As M11, M11b or M11c', 'The switch: M9b', '§10; tasks 3, acceptance');
define('m12', 'M12 · This Mac\'s key can\'t be read', 'new', () => mac(`${KEY_UNREAD}${problemCard('unreadable', false)}${devices(deviceRow(PHONE, PHONE_ID, 'Control', '<span class="state subtle">Can\'t be told now</span>', 'Yesterday'))}`),
  'Nothing here asks for the key again by itself: the page asks once when it opens, and again only after a click. Turning Require Face ID off works, until the restart. With no key or setting of Face ID on this Mac, only the first card shows.', 'Remote access on, and this Mac\'s key can\'t be read', 'Remote access off and on: works, or M12 again. The switch: M9c', '§7, §10 (Read once)');

// ---- Taking it away

define('m13', 'M13 · Forget a key', 'new', () => mac('', { height: 300, sheet: `<h3>Forget the Face ID key of ${ROBIN}?</h3><p><b class="strong">Its recovery code goes with it,</b> and Screen Sharing is then the only way back: set up Face ID again here. While Require Face ID is on, the iPhone can then only read, unless it is set to Not required. It stays paired, and Terminal isn't changed.</p><div class="acts">${btn('Cancel')}${btn('Forget key', 'danger')}</div>` }),
  'Works with the switch on or off, and with remote access off.', 'Forget key… on a device', 'Forget key: no key, or M13b. Cancel: as it was', '§7, §8');
const takeSheet = (what, words, label) => mac('', { height: 260, sheet: `<h3>${what}</h3><p>${words}</p><div class="acts">${btn('Cancel')}${btn(label, 'danger')}</div>` });
define('m13v', 'M13v · View only, on a device with a key', 'new', () => takeSheet(`Change ${ROBIN} to View only?`, 'Its key goes, and its recovery code if it has one. Not required goes too, if it was set. It can then only read. To undo it, set Control and set up Face ID again.', 'View only'),
  'A device with no key is changed without this, as today.', 'View only on a device with a key', 'View only: M13c or M13f if it isn\'t saved. Cancel: as it was', '§7, §8');
define('m13r', 'M13r · Remove, on a device with a key', 'new', () => takeSheet(`Remove ${ROBIN}?`, 'Its pairing and key go, and its recovery code if it has one. To undo it, pair again and set up Face ID again.', 'Remove'),
  'A device with no key is removed without this, as today.', 'Remove on a device with a key', 'Remove: M13d if it isn\'t saved. Cancel: as it was', '§7, §8');
const unsavedCard = (what, so, after, ...buttons) => mcard(`<div class="t">${what} was not saved</div>${hint(`${so} It keeps trying to save it.`)}${hint(after)}${acts(...buttons)}`, 'warn');
define('m13b', 'M13b · Forgetting was not saved', 'new', () => mac(`${unsavedCard(`Forgetting the key of ${ROBIN}`, 'The key is refused only until Wiffletree restarts.', 'After a restart it may count again, with its face.', btn('Remove this iPhone…', 'danger'), btn('Forget it again', 'primary'))}${devices(deviceRow(PHONE, PHONE_ID, 'Control', state('subtle', 'eye', 'No key'), 'Connected now'))}`),
  'No Set up, Not required or code is offered while it is so: each would be refused. With the switch on, the row also says "Reads only". H3 shows "The key is refused only until Wiffletree restarts" in place of the host\'s "access is refused only until Wiffletree restarts", which isn\'t true of a forgotten key while the switch is off.','Forget could not be saved', 'Again: saved, or the same. A restart: what is stored', '§7; tasks 3, acceptance');
define('m13c', 'M13c · View only was not saved', 'new', () => mac(unsavedCard(`Changing ${ROBIN} to View only`, 'It counts as View only, but only until Wiffletree restarts.', 'After a restart it may have Control again.', btn('View only again', 'primary'))),
  'The level was not saved. Which of this and M13f it is, is told from the list read afterwards.', 'View only in M13v: the level could not be saved', 'Again: saved, M13f, or the same. A restart: what is stored', '§7');
define('m13f', 'M13f · View only was saved, and its key not deleted', 'new', () => mac(mcard(`<div class="t">${ROBIN} is View only.</div>${hint('Its key could not be deleted: it is refused only until Wiffletree restarts.')}${hint('The key may still be stored. It counts again only if you set Control.')}${acts(btn('View only again', 'primary'))}`, 'warn')),
  'The level was saved and the key\'s deletion was not, as the list read afterwards shows. Setting Control does not bring the key back before a restart.', 'View only in M13v: the level saved, the key not deleted', 'Again: deleted, or the same. A restart: View only, the key perhaps stored', '§7');
define('m13d', 'M13d · Removing was not saved', 'new', () => mac(unsavedCard(`Removing ${ROBIN}`, 'It counts as unpaired, but only until Wiffletree restarts.', 'After a restart it may be paired again, with what it had.', btn('Remove again', 'danger'))),
  '', 'Remove could not be saved', 'Again: removed, or the same. A restart: what is stored', '§7');
define('m13e', 'M13e · Ending Not required was not saved', 'new', () => mac(unsavedCard(`Requiring Face ID again for ${TRAVEL}`, 'Not required doesn\'t count for it, and its key doesn\'t either, but only until Wiffletree restarts.', 'After a restart Not required may count again, with no face.', btn('Remove this device…', 'danger'), btn('Require it again', 'primary'))),
  'Drawn for a device with a key. Without one, "and its key doesn\'t either" isn\'t there.', 'Require it again could not be saved', 'Again: saved, or the same. A restart: what is stored', '§7; design, decided 6');
define('m14', 'M14 · Not required', 'new', () => mac('', { height: 290, sheet: `<h3>Set MacBook Air <span class="hint keyid">a7c35d18</span> to Not required?</h3><p>Anyone using it, or with a copy of its pairing key, can run agents here with no face, so the iPhone's check protects little. The Inbox then says that this was done.</p><div class="acts">${btn('Cancel')}${btn('Not required', 'danger')}</div>` }),
  'On a device with a key too: its key and code stay. Require it again, on the same row, asks nothing.', 'Not required… on a Control device, with a key or without', 'Not required: M3. If it couldn\'t be saved: "Nothing was changed. It could not be saved."', '§10; design, decided 6');
define('m15', 'M15 · What is not allowed', 'new', () => mac(mcard(`<div class="t">Not allowed on this Mac</div>${hint('They don\'t fit this Mac: it didn\'t allow them, they were damaged, or its key was made anew. They give nothing.')}${line(`Face ID for ${named('Old iPhone', '2e90d7a5')}`, btn('Remove'))}${line(`Face ID for ${named('A device', '5be10f37')} <span class="hint">Not paired</span>`, btn('Remove'))}${hint('3 more aren\'t listed. Remove these to see them.')}`, 'warn')),
  'A key and an exemption look the same here: the Mac isn\'t told which. Shown whatever the switch says, and with remote access off.', 'Something in the store this Mac didn\'t allow', 'Remove: gone from the list', '§10 (not_allowed, not_allowed_more)');

// ---- The Inbox

const note = (pill, text) => `<div class="mcard warn"><div class="mrow"><span class="hint grow">Workspace · Remote access</span><span class="chip yellow">${pill}</span></div><div>${text}</div><div class="mrow">${btn('Remote access')}${btn('Dismiss')}</div></div>`;
const R = `${PHONE} (${PHONE_ID})`;
const MAC_NOTES = {
  recovered: `A recovery code was used for ${R}, and gave it a new Face ID key. <b>Destroy this code:</b> if an older copy of Wiffletree's store came back, it would work again. Not you? Remove the device in Remote access.`,
  key_allowed: `Face ID for Control was allowed on ${R}. Not you? Forget its key in Remote access.`,
  exempted: 'MacBook Air (a7c35d18) was set to Not required. While that is so, it needs no Face ID for Control. Not you? Look in Remote access.',
  required_off: 'Require Face ID for Control was turned off at 14:20 on 29 Nov. If you didn\'t expect this, look in Remote access.',
  switch_lost: 'Face ID was needed for Control from 09:38 on 30 Nov, because its setting was missing, damaged, didn\'t fit this Mac, or couldn\'t be read. You may not have turned it on. Remote access says what is so now, and turns it off.',
  not_allowed: 'Something in Wiffletree\'s store about Face ID for Old iPhone (2e90d7a5) is not allowed on this Mac, and gives it nothing. Damage, or this Mac\'s key made anew, can do this too.',
  not_saved: `Taking Face ID for Control away from ${R} was not saved. After Wiffletree restarts it may count again, and an exemption needs no face. Do it again in Remote access, or remove the device.`,
};
define('m16', 'M16 · The seven notes', 'new', () => inbox(Object.values(MAC_NOTES).map((text) => note('Face ID', text)).join('')),
  'In order: a recovery, a key allowed, a device exempted, turned off, its setting lost, not allowed, not saved. Only this Mac can dismiss these. A change that is saved later takes its own note away. They stay when their device is removed. Remote access opens that section; from the fifth it opens at the switch. "Not allowed" about more rows than are listed reads "3 more entries in Wiffletree\'s store about Face ID are not allowed on this Mac, and give nothing." A kind this version doesn\'t know shows nothing.', 'Each change (contract §10, When each is raised)', 'Dismiss; Remote access', '§8, §10; tasks 3.2, 3.4');

// ---- Another Mac, and a version that can't set up

define('m17', 'M17 · As a client of another Mac', 'new', () => `<div class="mac"><div class="tb"><div class="lights"><span></span><span></span><span></span></div><b>Office mini · Tide alerts</b></div><div class="body" style="min-height:250px"><div class="side"><div class="h">Office mini</div><div class="e">Inbox</div><div class="e on">Tide alerts</div><div class="e">Issues</div></div><div class="main"><div>The thresholds are stored. Should the alert also go to the station page, or only to notifications?</div><div class="mcard" style="margin-top:auto"><span>Both, under the tide table.</span></div><div class="mtoast">${icon('warn')}<span>Office mini needs Face ID for this, and this device isn't set up for it. Set it up on Office mini</span></div></div></div></div>`,
  'After a click on Send: the words stay, and one message shows the contract\'s words. What the app sends by itself, such as marking an issue read or refreshing quotas, is refused quietly: no message, no prompt, no second try. Until a click this window looks as it does today. Remote access of another Mac shows only that it changes there.', 'This Mac\'s app shows another Mac that requires Face ID, and you click something that changes it', 'The message goes by itself; reading goes on', '§9, §12 (what the desktop app sends by itself); tasks 3.3');
define('m18', 'M18 · A version that can\'t set up', 'new', () => mac(`${mcard(`${switchRow(true)}${hint(ON)}`)}${devices(deviceRow(PHONE, PHONE_ID, 'Control', state('green', 'check', KEY, 'Recovery code made', link('Forget key…')), 'Connected now'), deviceRow('MacBook Air', 'a7c35d18', 'Control', state('yellow', 'warn', 'Not required', 'Full Control with no face', link('Require it again')), 'Yesterday'))}`),
  'Nothing is offered that this version refuses: no Set up, code, Not required or turning on. What takes away, and turning off, work. With the switch off and nothing stored, the whole section is absent. A refusal that comes all the same reads "Face ID for Control is not available in this version of Wiffletree".', 'A release with Face ID for Control not yet in it, on data where it was on', 'The switch: M9d. Forget; Require it again', '§9, §11');
define('m18b', 'M18b · The same, off with keys stored', 'new', () => mac(`${mcard(`${OFF_TITLE}${hint('This version of Wiffletree can\'t turn it on.')}`)}${devices(deviceRow(PHONE, PHONE_ID, 'Control', state('green', 'check', KEY, 'Recovery code made', link('Forget key…')), 'Connected now'))}`),
  'No switch. What is stored can be forgotten.', 'Turn off in M9d, or off already, with a key stored', 'Forget key…: M13. A version that sets up: M7, M7b or M2d', '§11');

drawScreens({});
