const download = document.querySelector('#download');
for (const link of document.querySelectorAll('[data-download]')) {
  link.setAttribute('aria-haspopup', 'dialog');
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    download.showModal();
  });
}

for (const dialog of document.querySelectorAll('dialog')) {
  dialog.addEventListener('click', event => {
    if (event.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (event.clientX < rect.left || event.clientX > rect.right ||
        event.clientY < rect.top || event.clientY > rect.bottom) dialog.close();
  });
}

const preview = document.querySelector('.window');
const tip = document.querySelector('#tip');
preview.addEventListener('click', event => {
  const button = event.target.closest('[data-tip]');
  if (!button) return;
  tip.querySelector('h2').textContent = button.dataset.title || button.getAttribute('aria-label');
  tip.querySelector('p').textContent = button.dataset.tip;
  tip.showModal();
});

// Close the gradient fills below the line, keeping the stroke open.
for (const area of preview.querySelectorAll('.area')) {
  const line = document.querySelector(area.getAttribute('href'));
  const fill = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  fill.setAttribute('d', line.getAttribute('d') + 'V50H1Z');
  fill.setAttribute('fill', area.getAttribute('fill'));
  fill.classList.add('area');
  area.replaceWith(fill);
}

const samples = [
  { icon: 'video', name: 'Big Buck Bunny 4K.mp4', percent: 68, size: '1.7 GB of 2.5 GB', rate: 24.8, eta: '32s', peers: 28 },
  { icon: 'folder', name: 'Ubuntu 24.04 LTS', percent: 100, size: '5.8 GB', rate: 3.2, peers: 14 },
  { icon: 'box', name: 'Blender Demo Files.zip', percent: 32, size: '384 MB of 1.2 GB', paused: true, rate: 8, eta: '1m 42s', peers: 6 }
];
const rows = document.querySelector('#rows');
const filters = preview.querySelectorAll('.filters button');
const empty = preview.querySelector('.empty');
const template = document.querySelector('#row');
const count = document.querySelector('#count');

function update() {
  const filter = preview.querySelector('[aria-pressed=true]').textContent;
  let down = 0, up = 0, total = 0, visible = 0;
  for (const [i, row] of Array.from(rows.children).entries()) {
    if (row.dataset.removed) continue;
    const sample = samples[i];
    const paused = row.dataset.paused === 'true';
    const complete = sample.percent === 100;
    const status = paused ? 'Paused' : complete ? 'Seeding' : 'Downloading';
    total++;
    row.hidden = filter !== 'All' && status !== filter;
    if (!row.hidden) visible++;
    if (!paused) {
      if (complete) up += sample.rate;
      else down += sample.rate;
    }
    row.dataset.status = status;
    row.querySelector('.title span').textContent = paused ? 'Paused · ' + sample.percent + '%' :
      complete ? '↑ Seeding' : sample.percent + '%';
    const stats = row.querySelector('.stats');
    stats.textContent = sample.size;
    if (!paused) {
      const rate = sample.rate.toFixed(1) + ' MB/s';
      stats.append(complete ? '  ·  ↑ ' + rate : '  ·  ' + sample.eta + ' left  ·  ↓ ' + rate);
      const peers = document.createElement('span');
      if (!complete) peers.className = 'peers';
      peers.textContent = '  ·  ' + sample.peers + ' peers';
      stats.append(peers);
    }
    const toggle = row.querySelector('.toggle');
    toggle.setAttribute('aria-label', (paused ? 'Resume ' : 'Pause ') + sample.name);
    toggle.querySelector('use').setAttribute('href', paused ? 'icons.svg#play' : 'icons.svg#pause');
  }
  count.textContent = total;
  empty.hidden = visible > 0;
  for (const [id, rate] of [['down', down], ['up', up]]) {
    const label = document.getElementById(id);
    label.textContent = rate ? rate.toFixed(1) + ' MB/s' : '0 KB/s';
    label.closest('.speed').classList.toggle('idle', !rate);
  }
}

function selectFilter(selected) {
  for (const button of filters) button.setAttribute('aria-pressed', button === selected);
  update();
}

function reset() {
  rows.replaceChildren();
  for (const sample of samples) {
    const row = template.content.firstElementChild.cloneNode(true);
    row.dataset.paused = Boolean(sample.paused);
    row.querySelector('.tile').classList.add(sample.icon);
    row.querySelector('.tile use').setAttribute('href', 'icons.svg#' + sample.icon);
    row.querySelector('.title b').textContent = sample.name;
    row.querySelector('.track div').style.width = sample.percent + '%';
    row.querySelector('.toggle').onclick = () => {
      row.dataset.paused = row.dataset.paused !== 'true';
      update();
      if (row.hidden) preview.querySelector('[aria-pressed=true]').focus();
    };
    const reveal = row.querySelector('.reveal');
    reveal.setAttribute('aria-label', 'Reveal ' + sample.name + ' in Finder');
    reveal.dataset.title = 'Show in Finder';
    const remove = row.querySelector('.remove');
    remove.setAttribute('aria-label', 'Remove ' + sample.name + ' from preview');
    remove.onclick = () => {
      row.dataset.removed = 'true';
      row.hidden = true;
      update();
      if (empty.hidden) preview.querySelector('[aria-pressed=true]').focus();
      else empty.querySelector('button').focus();
    };
    rows.append(row);
  }
  selectFilter(filters[0]);
}

for (const button of filters) button.onclick = () => selectFilter(button);
empty.querySelector('button').onclick = () => { reset(); filters[0].focus(); };
reset();

const buy = document.querySelector('#buy');
const availability = document.querySelector('#availability');
const receipt = document.querySelector('#receipt');
const keyText = receipt.querySelector('code');
const copy = document.querySelector('#copy');
const hex = bytes => Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');

async function startCheckout(url) {
  try {
    const token = hex(crypto.getRandomValues(new Uint8Array(32)));
    sessionStorage.removeItem('tide-pending');
    sessionStorage.setItem('tide-checkout', token);
    const proof = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
    const payment = new URL(url);
    payment.searchParams.set('client_reference_id', hex(new Uint8Array(proof)));
    location.assign(payment);
  } catch {
    availability.textContent = 'Allow session storage in this browser to continue to Stripe.';
  }
}

async function confirmPurchase(session) {
  history.replaceState(null, '', location.pathname);
  const message = receipt.querySelector('p');
  const sandbox = session.startsWith('cs_test_');
  if (sandbox) receipt.querySelector('h2').textContent = 'Your Tide test key';
  message.textContent = 'Waiting for Stripe to confirm your payment…';
  receipt.showModal();
  try {
    const token = sessionStorage.getItem('tide-checkout');
    if (token && incoming) {
      sessionStorage.setItem('tide-pending', JSON.stringify({ session, until: Date.now() + 1800000 }));
    }
    for (let i = 0; token && receipt.open && i < 15; i++) {
      const result = await fetch('/api/claim', { method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ session, token }) });
      if (result.status === 200) {
        keyText.textContent = (await result.json()).key;
        keyText.hidden = copy.hidden = false;
        message.textContent = 'Save this key, then paste it in Tide → Settings to activate your Mac.';
        sessionStorage.removeItem('tide-checkout');
        sessionStorage.removeItem('tide-pending');
        if (sandbox) {
          message.textContent = 'Sandbox only. No payment was taken. Checking the key…';
          try {
            const check = await fetch('/api/activate', { method: 'POST',
              headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ key: keyText.textContent }) });
            if (check.ok && (await check.json()).active === true) {
              message.textContent = 'Test key verified. This key works only in the preview build. No payment was taken.';
              return;
            }
          } catch { /* Leave the key visible for a manual activation test. */ }
          message.textContent = 'Test key issued. Activation could not be verified. No payment was taken.';
        }
        return;
      }
      if (result.status !== 202) break;
      await new Promise(resolve => setTimeout(resolve, 2000));
    }
  } catch { /* The same tab can retry temporary failures. */ }
  message.textContent = sandbox
    ? 'No test key is available. Start checkout on the Tide preview and return in the same tab. No payment was taken.'
    : 'Your key isn’t ready yet. Reload this tab to check again. Please don’t pay twice.';
}

copy.onclick = async () => {
  try {
    await navigator.clipboard.writeText(keyText.textContent);
    copy.textContent = 'Copied';
  } catch { copy.textContent = 'Select the key to copy it'; }
};

const id = new URLSearchParams(location.hash.slice(1)).get('session');
const incoming = /^cs_(test|live)_[a-zA-Z0-9]{10,200}$/.test(id) ? id : null;
if (incoming) confirmPurchase(incoming);
else {
  try {
    const pending = JSON.parse(sessionStorage.getItem('tide-pending'));
    if (pending?.until > Date.now()) confirmPurchase(pending.session);
    else if (pending) sessionStorage.removeItem('tide-pending');
  } catch { /* Visitors can still download the trial with storage blocked. */ }
}

async function loadStore() {
  let store;
  try {
    const result = await fetch('/api/store');
    if (result.ok) store = await result.json();
  } catch { /* Keep sales off if the store is unavailable. */ }
  if (!store?.version) {
    for (const link of download.querySelectorAll('a')) link.remove();
    download.querySelector('p').textContent = 'The trial installer isn’t available yet.';
    const previous = document.createElement('a');
    previous.href = 'https://github.com/darasus/tide/releases';
    previous.textContent = 'Browse previous free releases';
    download.querySelector('p:last-child').replaceWith(previous);
  }
  if (!store?.checkout) {
    availability.textContent = store?.test ? 'Preview · Purchases are disabled' : 'Checkout is currently unavailable.';
    return;
  }
  if (store.test) {
    buy.textContent = 'Test checkout · €9.99';
    availability.textContent = 'Stripe sandbox · No real payments · Use test data only';
  }
  buy.disabled = false;
  // The return page needs the same origin and tab that stored the proof.
  buy.onclick = () => {
    if (!store.test && new URL(store.site).origin !== location.origin) {
      location.assign(new URL('/#buy', store.site));
      return;
    }
    startCheckout(store.checkout);
  };
  if (location.hash === '#buy') buy.focus();
}
loadStore();
