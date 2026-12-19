// NotchKu (Windows) — logika tampilan pulau
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;

const SIZES = { small: [560, 180], medium: [620, 196], large: [700, 220] };
const ISLAND = { w: 200, h: 34 };   // ukuran pulau waktu nutup
const ACTIVITY_EXTRA = 90;          // tambahan lebar waktu ada live activity
const LYRIC_FONT = '600 11.5px "Segoe UI Variable Text", "Segoe UI", sans-serif';
const LYRIC_CHROME = 12 + 22 + 10 + 10 + 18 + 12; // padding + cover + jarak | jarak + equalizer + padding
const LYRIC_MAX = 380;              // lebar teks maksimal, lebih dari ini teksnya jalan (marquee)

const ICONS = {
  home: '<svg class="ico" viewBox="0 0 24 24"><path d="M12 3 2 12h3v8h6v-6h2v6h6v-8h3z"/></svg>',
  shelf: '<svg class="ico" viewBox="0 0 24 24"><path d="M19 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V5a2 2 0 0 0-2-2zm0 12h-4a3 3 0 0 1-6 0H5V5h14z"/></svg>',
  clipboard: '<svg class="ico" viewBox="0 0 24 24"><path d="M16 2H8a2 2 0 0 0-2 2H4v18h16V4h-2a2 2 0 0 0-2-2zm0 4H8V4h8z"/></svg>',
  reminders: '<svg class="ico" viewBox="0 0 24 24"><path d="M3 5h2v2H3zm4 0h14v2H7zM3 11h2v2H3zm4 0h14v2H7zm-4 6h2v2H3zm4 0h14v2H7z"/></svg>',
  mirror: '<svg class="ico" viewBox="0 0 24 24"><path d="M9 3 7.2 5H4a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-3.2L15 3zm3 15a5 5 0 1 1 0-10 5 5 0 0 1 0 10z"/></svg>',
  play: '<path d="M7 4v16l13-8z"/>',
  pause: '<path d="M6 4h4v16H6zm8 0h4v16h-4z"/>',
  folder: '<svg class="ico" viewBox="0 0 24 24"><path d="M10 4H4a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-8z"/></svg>',
  close: '<svg class="ico" viewBox="0 0 24 24"><path d="M19 6.4 17.6 5 12 10.6 6.4 5 5 6.4 10.6 12 5 17.6 6.4 19l5.6-5.6 5.6 5.6 1.4-1.4-5.6-5.6z"/></svg>',
};

const state = {
  settings: null,
  expanded: false,
  tab: 'home',
  media: { hasSession: false, playing: false, position: 0, duration: 0, title: '', artist: '' },
  mediaAt: performance.now(),
  battery: { hasBattery: false, percent: 100, charging: false, plugged: false },
  chargingFlash: false,
  shelf: [],
  dropHover: false,
};

const $ = (id) => document.getElementById(id);
const notch = $('notch');
let lastClosedKey = '';
let chargingTimer = null;
let seekDrag = null;     // detik, waktu progress bar lagi di-drag
let volEditedAt = 0;
let volSendTimer = null;

// lirik: status = idle | loading | synced | notFound
const lyr = { key: '', lines: [], status: 'idle', index: -1 };
const lyricCache = new Map(); // "artis|judul" → baris ([] = nggak ketemu)
let lastLyricId = '';
let measureCtx = null;

// ---------- helper ----------

function visibleTabs() {
  const s = state.settings;
  const tabs = [];
  if (s.showMedia || s.showClock || agendaOn()) tabs.push('home');
  if (s.showShelf) tabs.push('shelf');
  if (s.showClipboard) tabs.push('clipboard');
  if (s.showRemindersTab) tabs.push('reminders');
  if (s.showMirror) tabs.push('mirror');
  return tabs;
}

function activity() {
  const s = state.settings;
  if (state.chargingFlash && s.chargingActivity) return 'charging';
  if (reminderFlashText()) return 'reminder';
  if (isRecording()) return 'recording';
  if (s.musicActivity && s.showMedia && state.media.playing) return 'music';
  return 'none';
}

function fmt(sec) {
  sec = Math.max(0, Math.floor(sec || 0));
  return `${Math.floor(sec / 60)}:${String(sec % 60).padStart(2, '0')}`;
}

function currentPosition() {
  const m = state.media;
  let p = m.position;
  if (m.playing) p += (performance.now() - state.mediaAt) / 1000;
  return m.duration > 0 ? Math.min(p, m.duration) : p;
}

// ---------- lirik ----------

function lyricsOn() {
  const s = state.settings;
  return !!s && s.showLyrics && s.showMedia && s.musicActivity;
}

function textWidth(text) {
  measureCtx ||= document.createElement('canvas').getContext('2d');
  measureCtx.font = LYRIC_FONT;
  return Math.ceil(measureCtx.measureText(text).width) + 2;
}

/** Dipanggil tiap info lagu / pengaturan berubah: cari lirik kalau lagunya ganti */
function loadLyrics() {
  const m = state.media;
  const key = lyricsOn() && m.hasSession && m.title && m.artist ? `${m.artist}|${m.title}` : '';
  if (key === lyr.key) return;
  lyr.key = key;
  lyr.lines = [];
  lyr.index = -1;
  const cached = key ? lyricCache.get(key) : undefined;
  if (!key) lyr.status = 'idle';
  else if (cached) { lyr.lines = cached; lyr.status = cached.length ? 'synced' : 'notFound'; }
  else {
    lyr.status = 'loading';
    fetchLyrics(m.title, m.artist, m.duration).then((lines) => {
      if (lines) lyricCache.set(key, lines);
      if (lyr.key !== key) return;
      if (!lines) { lyr.key = ''; lyr.status = 'idle'; render(); return; } // offline → dicoba lagi pas info lagu berikutnya
      lyr.lines = lines;
      lyr.status = lines.length ? 'synced' : 'notFound';
      render();
    });
  }
  render();
}

/** Ganti baris di pulau (cuma waktu barisnya beneran ganti) */
function renderLyricLine(text, tw) {
  const id = `${lyr.key}#${lyr.index}`;
  if (id === lastLyricId) return;
  lastLyricId = id;
  const span = document.createElement('span');
  span.textContent = text;
  const over = tw - LYRIC_MAX;
  if (over > 0) {
    // kepanjangan → jalan pelan ke kiri sampai kebaca semua sebelum baris berikutnya
    const start = lyr.lines[lyr.index]?.t ?? 0;
    const next = lyr.lines[lyr.index + 1]?.t ?? start + 5;
    span.classList.add('marquee');
    span.style.setProperty('--dx', `${-over}px`);
    span.style.setProperty('--dur', `${Math.max((next - start) * 0.9 - 0.4, 0.6)}s`);
  }
  $('actLyric').classList.toggle('scroll', over > 0);
  $('actLyric').replaceChildren(span);
}

// ---------- render ----------

function render() {
  const s = state.settings;
  if (!s) return;

  const [ew, eh] = SIZES[s.notchSize] || SIZES.medium;
  const act = activity();
  let closedW = ISLAND.w + (act === 'none' ? 0 : ACTIVITY_EXTRA);
  const hidden = !state.expanded && act === 'none' && s.hideIdleIsland;

  // lirik: pulau melebar ngikutin panjang baris yang lagi dinyanyiin
  const lyricMode = act === 'music' && lyricsOn() && lyr.status === 'synced';
  notch.classList.toggle('lyrics', lyricMode);
  if (lyricMode) {
    lyr.index = lyricIndex(lyr.lines, currentPosition());
    const text = lyr.lines[lyr.index]?.text || '♪';
    const tw = textWidth(text);
    closedW = Math.max(closedW, LYRIC_CHROME + Math.min(tw, LYRIC_MAX));
    renderLyricLine(text, tw);
  }
  if (act === 'reminder') {
    const title = reminderFlashText();
    $('actReminder').textContent = title;
    closedW = Math.max(closedW, 12 + 16 + 10 + Math.min(textWidth(title), 320) + 12);
  }

  notch.style.setProperty('--ew', ew + 'px');
  notch.style.setProperty('--eh', eh + 'px');
  notch.style.setProperty('--w', (state.expanded ? ew : closedW) + 'px');
  notch.style.setProperty('--h', (state.expanded ? eh : ISLAND.h) + 'px');
  notch.classList.toggle('expanded', state.expanded);
  notch.classList.toggle('hidden', hidden);
  notch.classList.toggle('shadow', s.showShadow);
  notch.dataset.activity = act;

  // kasih tau Rust ukuran pulau (buat area hover)
  const key = `${closedW}|${hidden}`;
  if (key !== lastClosedKey) {
    lastClosedKey = key;
    invoke('set_closed_size', { width: closedW, height: ISLAND.h, hidden });
  }

  renderTabs();
  renderBattery();
  renderMedia();
  renderHomeLayout();
  updateCamera();
}

function renderTabs() {
  const tabs = visibleTabs();
  if (tabs.length && !tabs.includes(state.tab)) state.tab = tabs[0];
  const page = tabs.length ? state.tab : 'empty';

  const el = $('tabs');
  const html = tabs.length > 1
    ? tabs.map((t) => `<button class="tab ${t === state.tab ? 'active' : ''}" data-tab="${t}">${ICONS[t]}</button>`).join('')
    : '';
  if (el.innerHTML !== html) el.innerHTML = html;

  document.querySelectorAll('.page').forEach((p) => p.classList.toggle('active', p.dataset.page === page));
}

function renderBattery() {
  const b = state.battery;
  const s = state.settings;
  const show = b.hasBattery;
  $('batIcon').style.display = show ? '' : 'none';
  $('batPercent').style.display = show && s.showBatteryPercent ? '' : 'none';
  $('batPercent').textContent = `${b.percent}%`;
  $('actPercent').textContent = `${b.percent}%`;
  $('batIcon').querySelector('.level').style.width = `${Math.max(6, b.percent)}%`;
  $('batIcon').classList.toggle('charging', b.plugged);
  $('batIcon').classList.toggle('low', !b.plugged && b.percent <= 20);
}

function renderMedia() {
  const m = state.media;
  $('mTitle').textContent = m.hasSession && m.title ? m.title : 'Lagi nggak ada musik';
  $('mArtist').textContent = m.hasSession && m.artist ? m.artist : 'Putar sesuatu di Spotify / YouTube';
  $('playIcon').innerHTML = m.playing ? ICONS.pause : ICONS.play;
  $('controls').classList.toggle('disabled', !m.hasSession);
  $('actEq').classList.toggle('playing', m.playing);
  // volume sistem (jangan ditimpa waktu lagi digeser)
  $('vol').classList.toggle('none', !(m.volume >= 0));
  if (m.volume >= 0 && performance.now() - volEditedAt > 1500) {
    $('volRange').value = Math.round(m.volume * 100);
    $('volText').textContent = Math.round(m.volume * 100);
  }
  const lb = $('lyrBtn');
  const on = !!state.settings?.showLyrics;
  lb.classList.toggle('on', on);
  lb.classList.toggle('missing', on && lyr.status === 'notFound');
  lb.title = !on ? 'Lirik mati — klik buat nyalain'
    : lyr.status === 'loading' ? 'Lagi nyari lirik…'
    : lyr.status === 'notFound' ? 'Lirik lagu ini nggak ketemu — klik buat matiin lirik'
    : 'Lirik nyala — klik buat matiin';
  renderProgress();
}

function renderProgress() {
  const m = state.media;
  const pos = seekDrag ?? currentPosition();
  $('mBar').style.width = m.duration > 0 ? `${(pos / m.duration) * 100}%` : '0%';
  $('mPos').textContent = fmt(pos);
  $('mLeft').textContent = '-' + fmt(Math.max(0, m.duration - pos));
}

function renderHomeLayout() {
  const s = state.settings;
  $('mediaCard').style.display = s.showMedia ? '' : 'none';
  const right = s.showClock || agendaOn();
  $('clockCard').style.display = right ? '' : 'none';
  $('clockCard').classList.toggle('no-clock', !s.showClock);
  $('homeDivider').style.display = s.showMedia && right ? '' : 'none';
  $('clockCard').classList.toggle('full', !s.showMedia);
}

function renderClock() {
  if (!state.expanded) return; // nggak keliatan → nggak usah gambar ulang
  const now = new Date();
  $('cTime').textContent = now.toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' });
  $('cDate').textContent = now.toLocaleDateString('id-ID', { weekday: 'long', day: 'numeric', month: 'long' });
  const h = now.getHours();
  $('cGreet').textContent = h < 11 ? 'Selamat pagi ☀️' : h < 15 ? 'Selamat siang 🌤️' : h < 18 ? 'Selamat sore 🌇' : 'Selamat malam 🌙';
}

function badgeClass(item) {
  if (item.isDir) return 'dir';
  const e = item.ext;
  if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg', 'heic'].includes(e)) return 'img';
  if (['doc', 'docx', 'txt', 'md', 'rtf', 'odt', 'xls', 'xlsx', 'csv', 'ppt', 'pptx'].includes(e)) return 'doc';
  if (e === 'pdf') return 'pdf';
  if (['zip', 'rar', '7z', 'tar', 'gz'].includes(e)) return 'zip';
  if (['mp4', 'mov', 'mkv', 'avi', 'webm'].includes(e)) return 'vid';
  if (['mp3', 'wav', 'flac', 'm4a', 'ogg', 'aac'].includes(e)) return 'aud';
  return '';
}

function escapeHtml(s) {
  return s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function renderShelf() {
  const shelf = $('shelf');
  shelf.classList.toggle('empty', state.shelf.length === 0);
  shelf.classList.toggle('drop', state.dropHover);
  $('shelfItems').innerHTML = state.shelf.map((it, i) => `
    <div class="item" data-i="${i}" title="${escapeHtml(it.path)}&#10;Klik 2x: buka · klik kanan: aksi lain · tarik: pindahin ke app lain">
      <div class="badge ${badgeClass(it)}">${it.isDir ? 'folder' : escapeHtml((it.ext || 'file').slice(0, 4))}</div>
      <div class="name">${escapeHtml(it.name)}</div>
      <div class="acts">
        <button data-a="reveal" title="Tampilkan di Explorer">${ICONS.folder}</button>
        <button data-a="remove" title="Hapus dari shelf">${ICONS.close}</button>
      </div>
    </div>`).join('');
}

// ---------- event dari Rust ----------

function chooseTabOnOpen() {
  const s = state.settings;
  if (s.defaultTab && s.defaultTab !== 'last') state.tab = s.defaultTab;
}

listen('notch-state', (e) => {
  const ex = !!e.payload.expanded;
  if (ex && !state.expanded && !state.dropHover) chooseTabOnOpen();
  state.expanded = ex;
  renderClock();
  render();
});

listen('settings', (e) => { state.settings = e.payload; render(); loadLyrics(); });

listen('media', (e) => {
  const m = e.payload;
  if (m.art !== null && m.art !== undefined) {
    $('art').src = m.art;
    $('actArt').src = m.art;
  }
  if (!m.hasSession) { $('art').removeAttribute('src'); $('actArt').removeAttribute('src'); }
  const wasPlaying = state.media.playing;
  state.media = m;
  state.mediaAt = performance.now();
  if (wasPlaying !== m.playing) render(); else renderMedia();
  loadLyrics();
});

listen('battery', (e) => { state.battery = e.payload; render(); });

listen('charging-flash', () => {
  state.chargingFlash = true;
  render();
  clearTimeout(chargingTimer);
  chargingTimer = setTimeout(() => { state.chargingFlash = false; render(); }, 3500);
});

listen('shelf', (e) => { state.shelf = e.payload; renderShelf(); render(); });

listen('drop-hover', (e) => {
  state.dropHover = !!e.payload;
  if (state.dropHover) state.tab = 'shelf';
  renderShelf();
  render();
});

// ---------- klik ----------

document.addEventListener('click', (e) => {
  if (e.target.closest('#lyrBtn')) {
    invoke('save_settings', { settings: { ...state.settings, showLyrics: !state.settings.showLyrics } });
    return;
  }

  const tab = e.target.closest('.tab');
  if (tab) { state.tab = tab.dataset.tab; render(); return; }

  if (e.target.closest('[data-open]')) {
    if (state.media.hasSession) invoke('media_control', { action: 'open' });
    return;
  }

  const ctl = e.target.closest('[data-act]');
  if (ctl) {
    if (ctl.dataset.act === 'toggle') {
      // update langsung biar kerasa responsif
      state.media.position = currentPosition();
      state.mediaAt = performance.now();
      state.media.playing = !state.media.playing;
      render();
    }
    invoke('media_control', { action: ctl.dataset.act });
    return;
  }

  const act = e.target.closest('.item [data-a]');
  if (act) {
    const it = state.shelf[+act.closest('.item').dataset.i];
    if (act.dataset.a === 'reveal') invoke('shelf_reveal', { path: it.path });
    if (act.dataset.a === 'remove') invoke('shelf_remove', { path: it.path });
    return;
  }

  if (e.target.closest('#gear') || e.target.closest('#emptySettings')) invoke('open_settings');
  if (e.target.closest('#shelfClear')) invoke('shelf_clear');
});

// ---------- seek (klik / geser progress bar) ----------

function seekAt(ev) {
  const r = $('seek').getBoundingClientRect();
  return Math.min(1, Math.max(0, (ev.clientX - r.left) / r.width)) * state.media.duration;
}

$('seek').addEventListener('pointerdown', (ev) => {
  if (!state.media.hasSession || !(state.media.duration > 0)) return;
  $('seek').setPointerCapture(ev.pointerId);
  $('seek').classList.add('dragging');
  seekDrag = seekAt(ev);
  renderProgress();
});
$('seek').addEventListener('pointermove', (ev) => {
  if (seekDrag === null) return;
  seekDrag = seekAt(ev);
  renderProgress();
});
$('seek').addEventListener('pointerup', (ev) => {
  if (seekDrag === null) return;
  const secs = seekAt(ev);
  seekDrag = null;
  $('seek').classList.remove('dragging');
  state.media.position = secs; // langsung pindah, nggak nunggu Windows
  state.mediaAt = performance.now();
  renderProgress();
  invoke('media_control', { action: `seek:${secs.toFixed(2)}` });
});

// ---------- volume ----------

function setVolume(percent) {
  const v = Math.min(100, Math.max(0, Math.round(percent)));
  $('volRange').value = v;
  $('volText').textContent = v;
  volEditedAt = performance.now();
  // dikirim max ~8x per detik biar nggak banjir
  if (volSendTimer) return;
  volSendTimer = setTimeout(() => {
    volSendTimer = null;
    invoke('media_control', { action: `vol:${($('volRange').value / 100).toFixed(2)}` });
  }, 120);
}

$('volRange').addEventListener('input', (e) => setVolume(e.target.value));
$('vol').addEventListener('wheel', (e) => {
  e.preventDefault();
  setVolume(Number($('volRange').value) + (e.deltaY < 0 ? 4 : -4));
}, { passive: false });

document.addEventListener('dblclick', (e) => {
  const item = e.target.closest('.item');
  if (item && !e.target.closest('.acts')) invoke('shelf_open', { path: state.shelf[+item.dataset.i].path });
});

document.addEventListener('contextmenu', (e) => e.preventDefault());

// ---------- mulai ----------

(async function init() {
  const [settings, shelf, battery] = await Promise.all([
    invoke('get_settings'),
    invoke('shelf_list'),
    invoke('get_battery'),
  ]);
  state.settings = settings;
  state.shelf = shelf;
  state.battery = battery;
  loadLyrics();
  renderShelf();
  renderClock();
  render();
  initFeatures();
  setInterval(renderClock, 1000);
  setInterval(() => { if (state.expanded && state.media.playing) renderProgress(); }, 250);
  // lirik: cek baris aktif ~7x/detik, cuma waktu liriknya lagi tampil
  setInterval(() => {
    if (lyr.status !== 'synced' || state.expanded || !state.media.playing || !lyricsOn()) return;
    if (lyricIndex(lyr.lines, currentPosition()) !== lyr.index) render();
  }, 150);
})();
