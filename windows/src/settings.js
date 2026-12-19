const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;

const DEFAULTS = {
  showMedia: true, showClock: true, showShelf: true, showMirror: true,
  showClipboard: true, showCalendar: true, showReminders: true, showRemindersTab: true, calendarUrls: '',
  clipboardLimit: 10, screenshotToShelf: true, downloadToShelf: true, shelfAutoClearHours: 0,
  openMode: 'hover', hoverSwitchTabs: true, tabHoverDelay: 0.12,
  musicActivity: true, chargingActivity: true, showLyrics: true,
  notchSize: 'medium', defaultTab: 'last',
  hoverDelay: 0.1, collapseDelay: 0.3,
  showShadow: true, showBatteryPercent: true, hideIdleIsland: true, mirrorFlip: true,
};

let settings = { ...DEFAULTS };
const fields = [...document.querySelectorAll('[data-key]')];

function fill() {
  for (const el of fields) {
    const v = settings[el.dataset.key];
    if (el.type === 'checkbox') el.checked = !!v;
    else el.value = String(v);
    if (el.type === 'range') el.nextElementSibling.textContent = `${Number(v).toFixed(2)} s`;
  }
  // baris yang bergantung sama fitur lain
  document.querySelectorAll('[data-needs]').forEach((row) => {
    row.classList.toggle('disabled', !settings[row.dataset.needs]);
  });
}

async function save() {
  try { await invoke('save_settings', { settings }); } catch (e) { console.error(e); }
}

for (const el of fields) {
  const ev = el.type === 'range' ? 'input' : 'change';
  el.addEventListener(ev, () => {
    const key = el.dataset.key;
    if (el.type === 'checkbox') settings[key] = el.checked;
    else if (el.type === 'range' || 'num' in el.dataset) settings[key] = parseFloat(el.value);
    else if ('bool' in el.dataset) settings[key] = el.value === 'true';
    else settings[key] = el.value;
    fill();
    save();
  });
}

document.getElementById('autostart').addEventListener('change', async (e) => {
  const err = document.getElementById('autostartErr');
  try {
    e.target.checked = await invoke('set_autostart', { enabled: e.target.checked });
    err.textContent = '';
  } catch (x) {
    err.textContent = 'Gagal: ' + x;
    e.target.checked = !e.target.checked;
  }
});

document.getElementById('reset').addEventListener('click', () => {
  settings = { ...DEFAULTS };
  fill();
  save();
});

document.getElementById('quit').addEventListener('click', () => invoke('quit_app'));

listen('settings', (e) => { settings = { ...DEFAULTS, ...e.payload }; fill(); });

(async () => {
  settings = { ...DEFAULTS, ...(await invoke('get_settings')) };
  fill();
  document.getElementById('autostart').checked = await invoke('get_autostart');
})();
