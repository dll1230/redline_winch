const RES = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'redline_winch';
const $ = id => document.getElementById(id);

function post(name, body = {}) {
  return fetch(`https://${RES}/${name}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json; charset=UTF-8' },
    body: JSON.stringify(body),
  }).catch(() => {});
}

// keep the panel the same size relative to the screen (1080p → 4K)
function fit() {
  const s = Math.max(0.75, Math.min(window.innerHeight / 1080, window.innerWidth / 1920));
  $('panel').style.transform = `scale(${s})`;
  $('panel').style.setProperty('--s', s);
}
window.addEventListener('resize', fit);

// winch drum wraps
(() => {
  let html = '';
  for (let x = 30; x <= 90; x += 5) html += `<line x1="${x}" y1="27" x2="${x - 3}" y2="53"/>`;
  $('wraps').innerHTML = html;
})();

let state = null;
let dragging = false;
let settingsTimer = null;

function setRange(el, lim, value) {
  el.min = lim.min; el.max = lim.max; el.step = lim.step;
  if (!dragging) el.value = value;
}

function render(d) {
  state = d;
  $('plate').textContent = d.plate || '--------';

  const inst = $('sInstalled');
  inst.textContent = d.installed ? 'Installed' : 'Not installed';
  inst.className = d.installed ? 'ok' : '';

  const line = d.line || { state: 'stowed' };
  const cable = $('sCable');
  const drum = document.querySelector('.drum');
  drum.classList.toggle('out', line.state !== 'stowed');
  drum.classList.toggle('spin', line.mode === 'in' || line.mode === 'out');
  drum.classList.toggle('rev', line.mode === 'out');

  if (!d.installed) { cable.textContent = '—'; cable.className = ''; }
  else if (line.state === 'stowed') { cable.textContent = 'Stowed'; cable.className = ''; }
  else if (line.state === 'out') { cable.textContent = line.mine ? 'In your hand' : 'Being pulled out'; cable.className = 'warn'; }
  else {
    const what = line.target === 'car' ? 'car' : 'anchor';
    const doing = line.mode === 'in' ? ' · reeling in' : line.mode === 'out' ? ' · reeling out' : '';
    cable.textContent = `Hooked to ${what}${doing}`;
    cable.className = 'live';
  }

  const hooked = line.state === 'hooked';
  $('sLen').textContent = hooked ? line.length.toFixed(1) : '--';
  $('sBar').style.width = hooked ? `${Math.min(100, (line.length / d.cable) * 100)}%` : '0%';
  $('sMax').textContent = `of ${d.cable} m`;

  $('remote').classList.toggle('hidden', !hooked);
  $('settings').classList.toggle('hidden', !d.installed);
  setRange($('speed'), d.limits.speed, d.speed);
  setRange($('cable'), d.limits.cable, d.cable);
  showValues();

  $('place').textContent = d.installed ? 'Move winch' : 'Place winch';
  $('place').disabled = !d.canInstall;
  $('remove').classList.toggle('hidden', !d.installed);
  $('remove').disabled = !d.canInstall;
  $('why').classList.toggle('hidden', d.canInstall || !d.why);
  $('why').textContent = d.why || '';

  if (d.keys) { $('kIn').textContent = d.keys.reelIn; $('kOut').textContent = d.keys.reelOut; }
}

function showValues() {
  $('vSpeed').textContent = `${Number($('speed').value).toFixed(2)} m/s`;
  $('vCable').textContent = `${$('cable').value} m`;
}

function sendSettings() {
  clearTimeout(settingsTimer);
  settingsTimer = setTimeout(() => post('settings', { speed: $('speed').value, cable: $('cable').value }), 150);
}

['speed', 'cable'].forEach(id => {
  const el = $(id);
  el.addEventListener('pointerdown', () => { dragging = true; });
  el.addEventListener('pointerup', () => { dragging = false; });
  el.addEventListener('input', () => { showValues(); sendSettings(); });
});

// hold-to-reel buttons
document.querySelectorAll('.hold').forEach(btn => {
  const stop = () => {
    if (!btn.classList.contains('active')) return;
    btn.classList.remove('active');
    post('control', { mode: 'stop' });
  };
  btn.addEventListener('pointerdown', () => {
    btn.classList.add('active');
    post('control', { mode: btn.dataset.mode });
  });
  btn.addEventListener('pointerup', stop);
  btn.addEventListener('pointerleave', stop);
});

$('release').addEventListener('click', () => post('release'));
$('place').addEventListener('click', () => post('place'));
$('remove').addEventListener('click', () => post('remove'));
$('close').addEventListener('click', () => post('close'));
document.addEventListener('keydown', e => { if (e.key === 'Escape') post('close'); });

window.addEventListener('message', e => {
  const m = e.data || {};
  if (m.action === 'open') {
    $('wrap').classList.remove('hidden');
    fit();
    render(m.data);
  } else if (m.action === 'update') {
    if (!$('wrap').classList.contains('hidden')) render(m.data);
  } else if (m.action === 'close') {
    $('wrap').classList.add('hidden');
    document.querySelectorAll('.hold.active').forEach(b => b.classList.remove('active'));
  }
});
