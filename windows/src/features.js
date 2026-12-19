// Clipboard, agenda (kalender iCal + reminder), aksi cepat & drag di Shelf, pindah tab pakai hover.
// Dipanggil dari notch.js: initFeatures(), agendaOn(), reminderFlashText(), renderAgendaAll().
// Pakai `state`, `$`, `invoke`, `listen`, `render`, `escapeHtml` dari notch.js.

const REM_KEY = 'notchku.reminders';
const AGENDA_MAX = { small: 2, medium: 3, large: 3 };

let clipItems = [];
let reminders = JSON.parse(localStorage.getItem(REM_KEY) || '[]');
let calTexts = [];          // isi file .ics terakhir
let calEvents = [];         // acara hari ini
let calUrls = null;         // link yang terakhir diambil
let calError = false;
let reminderFlash = null;   // { title, until } waktu reminder jatuh tempo
let toastTimer = null;
let tabHoverTimer = null;
let shelfDrag = null;       // { x, y, path } waktu mulai nahan klik di file shelf
const completing = new Set();

const ICO = {
  pin: '<svg class="ico" viewBox="0 0 24 24"><path d="M16 3H8v2l1 1v5l-3 3v2h5v6l1 1 1-1v-6h5v-2l-3-3V6l1-1z"/></svg>',
  x: '<svg class="ico" viewBox="0 0 24 24"><path d="M19 6.4 17.6 5 12 10.6 6.4 5 5 6.4 10.6 12 5 17.6 6.4 19l5.6-5.6 5.6 5.6 1.4-1.4-5.6-5.6z"/></svg>',
};

function toast(msg) {
  const t = $('toast');
  t.textContent = msg;
  t.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('show'), 1800);
}

async function run(cmd, args, okMsg) {
  try {
    await invoke(cmd, args);
    if (okMsg) toast(okMsg);
  } catch (e) {
    toast(String(e));
  }
}

// ---------- clipboard ----------

function renderClipboard() {
  $('clipbox').classList.toggle('empty', clipItems.length === 0);
  $('clipItems').innerHTML = clipItems.map((it) => `
    <div class="cb-item ${it.pinned ? 'pinned' : ''} ${it.kind}" data-id="${it.id}" title="Klik buat copy">
      ${it.kind === 'image'
        ? (it.thumb ? `<img src="${it.thumb}" alt="" />` : '<span class="clip-txt">(gambar)</span>')
        : `<span class="clip-txt">${escapeHtml(it.text)}</span>`}
      <div class="clip-acts">
        <button data-c="pin" class="${it.pinned ? 'on' : ''}" title="${it.pinned ? 'Lepas pin' : 'Pin (disimpen terus)'}">${ICO.pin}</button>
        <button data-c="remove" title="Hapus">${ICO.x}</button>
      </div>
    </div>`).join('');
}

// ---------- agenda: kalender + reminder ----------

function agendaOn() {
  const s = state.settings;
  return !!s && (s.showCalendar || s.showReminders);
}

function saveReminders() {
  localStorage.setItem(REM_KEY, JSON.stringify(reminders));
}

function hhmm(d) {
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

function addReminder(text) {
  const { title, time } = parseReminderInput(text);
  if (!title) return;
  const r = { id: Date.now(), title, day: dayKey(new Date()), time, done: false };
  r.alerted = reminderDue(r) <= new Date(); // jamnya udah lewat → nggak usah dikasih tanda lagi
  reminders.push(r);
  saveReminders();
  renderAgendaAll();
}

/** Centang → animasi sebentar → hilang */
function completeReminder(id) {
  completing.add(id);
  renderAgendaAll();
  setTimeout(() => {
    completing.delete(id);
    reminders = reminders.filter((r) => r.id !== id);
    saveReminders();
    renderAgendaAll();
  }, 650);
}

function reminderRow(r, now) {
  const today = dayKey(now);
  const late = reminderDue(r) < now;
  const due = r.day < today ? 'Telat' : r.time || 'Hari ini';
  return `<div class="arow rem-row ${completing.has(r.id) ? 'done' : ''} ${late ? 'late' : ''}">
    <button class="rcheck" data-rem="${r.id}" title="Tandai selesai"></button>
    <span class="atitle">${escapeHtml(r.title)}</span><span class="adue">${due}</span></div>`;
}

function eventRow(e) {
  return `<div class="arow ev-row"><i></i><span class="atitle">${escapeHtml(e.title)}</span>
    <span class="adue">${e.allDay ? 'Seharian' : hhmm(e.start)}</span></div>`;
}

/** Home: acara + reminder hari ini digabung, urut waktu */
function renderAgenda() {
  const s = state.settings;
  const el = $('agenda');
  if (!agendaOn()) { el.innerHTML = ''; $('clockCard').classList.remove('has-agenda'); return; }
  const now = new Date();
  const items = [
    ...(s.showCalendar ? calEvents.map((e) => ({ t: e.allDay ? 0 : +e.start, html: eventRow(e) })) : []),
    ...(s.showReminders ? remindersDue(reminders, now).map((r) => ({ t: +reminderDue(r), html: reminderRow(r, now) })) : []),
  ].sort((a, b) => a.t - b.t);
  const max = AGENDA_MAX[s.notchSize] || 3;
  let html = items.slice(0, max).map((i) => i.html).join('');
  if (items.length > max) html += `<div class="amore">+${items.length - max} lagi</div>`;
  if (!items.length) {
    html = s.showCalendar && !s.calendarUrls.trim()
      ? '<button class="link alink" id="calSetup">Sambungin kalender →</button>'
      : `<div class="anone">${calError ? 'Kalender gagal diambil' : 'Nggak ada agenda lagi hari ini ✨'}</div>`;
  }
  el.innerHTML = html;
  $('clockCard').classList.toggle('has-agenda', items.length > 0);
}

/** Tab Reminder: semua reminder hari ini + yang telat */
function renderReminders() {
  const now = new Date();
  const due = remindersDue(reminders, now);
  $('remCount').textContent = due.length ? `${due.length} belum selesai` : '';
  $('remList').innerHTML = due.length
    ? due.map((r) => reminderRow(r, now)).join('')
    : '<div class="rem-empty"><b>Semua beres 🎉</b><span>Nggak ada reminder buat hari ini</span></div>';
}

function renderAgendaAll() {
  if (!state.settings) return;
  renderAgenda();
  renderReminders();
}

async function refreshCalendar() {
  const urls = state.settings?.calendarUrls || '';
  calUrls = urls;
  if (!state.settings?.showCalendar || !urls.trim()) { calTexts = []; calEvents = []; calError = false; renderAgendaAll(); return; }
  try {
    calTexts = await invoke('calendar_fetch');
    calError = calTexts.length === 0;
  } catch { calError = true; }
  calEvents = eventsToday(calTexts);
  renderAgendaAll();
}

/** Tiap 15 detik: buang acara yang udah lewat, kasih tanda reminder yang jatuh tempo */
function tickAgenda() {
  const now = new Date();
  calEvents = eventsToday(calTexts, now);
  if (state.settings?.showReminders || state.settings?.showRemindersTab) {
    const due = reminders.find((r) => !r.done && !r.alerted && r.time && reminderDue(r) <= now);
    if (due) {
      due.alerted = true;
      saveReminders();
      reminderFlash = { title: due.title, until: Date.now() + 8000 };
      render();
      setTimeout(() => { reminderFlash = null; render(); }, 8100);
    }
  }
  if (state.expanded) renderAgendaAll();
}

function reminderFlashText() {
  return reminderFlash && Date.now() < reminderFlash.until ? reminderFlash.title : null;
}

// ---------- Shelf: menu aksi cepat, drag keluar, share ----------

const IMG_EXT = ['png', 'jpg', 'jpeg', 'bmp', 'gif', 'tif', 'tiff'];

function showMenu(ev, item) {
  const acts = [
    ['open', 'Buka'],
    ['reveal', 'Tampilkan di Explorer'],
    ['share', 'Share (Nearby Share, dll.)'],
    ['copy', 'Copy path'],
    ['zip', 'Kompres jadi ZIP'],
    ...(IMG_EXT.includes(item.ext) ? [['jpg', 'Ubah ke JPG'], ['png', 'Ubah ke PNG']] : []),
    ['remove', 'Hapus dari Shelf'],
  ];
  const menu = $('menu');
  menu.innerHTML = acts.map(([a, label]) => `<button data-m="${a}">${label}</button>`).join('');
  menu.dataset.path = item.path;
  menu.classList.add('show');
  // posisi relatif ke isi pulau, jangan sampai keluar
  const box = menu.parentElement.getBoundingClientRect();
  const x = Math.min(ev.clientX - box.left, box.width - menu.offsetWidth - 6);
  const y = Math.min(ev.clientY - box.top, box.height - menu.offsetHeight - 6);
  menu.style.left = `${Math.max(6, x)}px`;
  menu.style.top = `${Math.max(6, y)}px`;
}

function hideMenu() {
  $('menu').classList.remove('show');
}

function menuAction(a, path) {
  hideMenu();
  const p = { path };
  if (a === 'open') invoke('shelf_open', p);
  if (a === 'reveal') invoke('shelf_reveal', p);
  if (a === 'share') run('shelf_share', { paths: [path] });
  if (a === 'copy') run('shelf_copy_path', p, 'Path disalin');
  if (a === 'zip') { toast('Lagi bikin ZIP…'); run('shelf_zip', p, 'ZIP jadi, masuk Shelf'); }
  if (a === 'jpg' || a === 'png') { toast('Lagi ngubah gambar…'); run('shelf_convert', { path, to: a }, `${a.toUpperCase()} jadi, masuk Shelf`); }
  if (a === 'remove') invoke('shelf_remove', p);
}

// ---------- event ----------

document.addEventListener('click', (e) => {
  const t = e.target;
  const m = t.closest('[data-m]');
  if (m) { menuAction(m.dataset.m, $('menu').dataset.path); return; }
  if (!t.closest('#menu')) hideMenu();

  const c = t.closest('.cb-item');
  if (c) {
    const id = +c.dataset.id;
    const act = t.closest('[data-c]')?.dataset.c;
    if (act === 'pin') invoke('clipboard_pin', { id });
    else if (act === 'remove') invoke('clipboard_remove', { id });
    else run('clipboard_copy', { id }, 'Disalin, tinggal Ctrl+V');
    return;
  }
  if (t.closest('#clipClear')) { invoke('clipboard_clear'); return; }
  if (t.closest('#shelfShare')) { run('shelf_share', { paths: state.shelf.map((i) => i.path) }); return; }
  const rc = t.closest('[data-rem]');
  if (rc) { completeReminder(+rc.dataset.rem); return; }
  if (t.closest('#calSetup')) invoke('open_settings');
});

document.addEventListener('contextmenu', (e) => {
  const item = e.target.closest('.item');
  if (item) showMenu(e, state.shelf[+item.dataset.i]);
  else hideMenu();
});

// drag file keluar dari shelf: tahan klik lalu geser > 6px → Windows yang ambil alih
document.addEventListener('pointerdown', (e) => {
  const item = e.target.closest('.item');
  shelfDrag = item && e.button === 0 && !e.target.closest('.acts')
    ? { x: e.clientX, y: e.clientY, path: state.shelf[+item.dataset.i].path } : null;
  if (e.target.id === 'remInput') window.__TAURI__.window.getCurrentWindow().setFocus().catch(() => {});
});
document.addEventListener('pointermove', (e) => {
  if (!shelfDrag || !(e.buttons & 1)) return;
  if (Math.hypot(e.clientX - shelfDrag.x, e.clientY - shelfDrag.y) < 6) return;
  const path = shelfDrag.path;
  shelfDrag = null;
  run('shelf_drag', { paths: [path] });
});
document.addEventListener('pointerup', () => { shelfDrag = null; });

document.addEventListener('keydown', (e) => {
  if (e.target.id !== 'remInput') return;
  if (e.key === 'Enter') { addReminder(e.target.value); e.target.value = ''; }
  if (e.key === 'Escape') e.target.value = '';
});

// pindah tab cukup di-hover (bisa dimatiin di Pengaturan → harus diklik)
document.addEventListener('mouseover', (e) => {
  const tab = e.target.closest('.tab');
  if (!tab || !state.settings?.hoverSwitchTabs) return;
  clearTimeout(tabHoverTimer);
  tabHoverTimer = setTimeout(() => {
    if (state.tab !== tab.dataset.tab) { state.tab = tab.dataset.tab; render(); }
  }, (state.settings.tabHoverDelay || 0) * 1000);
});
document.addEventListener('mouseout', (e) => {
  if (e.target.closest('.tab')) clearTimeout(tabHoverTimer);
});

function initFeatures() {
  listen('clipboard', (e) => { clipItems = e.payload; renderClipboard(); });
  listen('settings', (e) => {
    if (e.payload.calendarUrls !== calUrls || !e.payload.showCalendar) refreshCalendar();
    else renderAgendaAll();
  });
  listen('notch-state', (e) => {
    if (e.payload.expanded) renderAgendaAll();
    else hideMenu();
  });
  invoke('clipboard_list').then((items) => { clipItems = items; renderClipboard(); });
  refreshCalendar();
  setInterval(refreshCalendar, 15 * 60 * 1000);
  setInterval(tickAgenda, 15 * 1000);
}
