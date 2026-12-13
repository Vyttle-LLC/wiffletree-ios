// What pages 10 and 11 share: each changed or new screen is written once, with what leads to it and
// out of it, and drawn where a `data-screens` names it. A part's table lists the same screens, and
// the unchanged ones from `UNCHANGED`. Loaded before mockup.js. ?text=largest draws the phone's
// screens at iOS's largest text.

const HOST = 'Studio Mac';
const PHONE = "Robin's iPhone";
const PHONE_ID = '6d23aaa2';
const CODE = ['7QK4-M2XD-9TVB-R0HC', 'W3NE-6YPA-ZG'];
const LARGEST = new URLSearchParams(location.search).get('text') === 'largest';

const icon = (name, style = '') => `<svg class="i"${style ? ` style="${style}"` : ''}><use href="#i-${name}"/></svg>`;
const SCREENS = {};
const screen = (id, name, status, facts) => { SCREENS[id] = { id, name, status, ...facts }; };

const caption = (s) => `<figcaption><b>${s.name} <span class="mark ${s.status}">${s.status}</span></b>${s.note}</figcaption>`;

function tableOf(ids, unchanged) {
  const row = (s) => `<tr><td>${s.name}</td><td>${s.status}</td><td>${s.from}</td><td>${s.to}</td><td>${s.contract}</td></tr>`;
  return `<table class="flow"><thead><tr><th>Screen</th><th>Status</th><th>What leads to it</th><th>What leads out</th><th>Contract</th></tr></thead><tbody>${
    ids.map((id) => row(SCREENS[id] ?? { ...unchanged[id], status: 'unchanged' })).join('')}</tbody></table>`;
}

function drawScreens(unchanged) {
  document.documentElement.classList.toggle('ax5', LARGEST);
  for (const holder of document.querySelectorAll('[data-screens]')) {
    holder.outerHTML = holder.dataset.screens.split(' ').map((id) => SCREENS[id].draw(SCREENS[id])).join('');
  }
  for (const holder of document.querySelectorAll('[data-table]')) holder.innerHTML = tableOf(holder.dataset.table.split(' '), unchanged);
  const sizes = document.querySelector('.sizes');
  if (sizes) {
    const path = location.pathname.split('/').pop();
    sizes.innerHTML = `<a href="${path}"${LARGEST ? '' : ' aria-current="true"'}>Default text</a><a href="${path}?text=largest"${LARGEST ? ' aria-current="true"' : ''}>Largest text</a>`;
  }
}
