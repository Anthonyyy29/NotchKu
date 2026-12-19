// Mirror: kaca + foto / video / GIF boomerang (sama kayak versi Mac).
// Yang tampil di kaca = yang kesimpan: zoom → cermin → filter.
// Hasil disimpen Rust ke Pictures\NotchKu, terus otomatis masuk Shelf.
// Dipanggil dari notch.js: updateCamera(), isRecording(). Pakai `state`, `$`, `invoke`, `render`, `fmt` dari notch.js.

const FILTERS = [
  { id: 'none', label: 'Normal', css: 'none' },
  { id: 'mono', label: 'Hitam Putih', css: 'grayscale(1)' },
  { id: 'warm', label: 'Hangat', css: 'url(#f-warm)' },
  { id: 'cool', label: 'Dingin', css: 'url(#f-cool)' },
  { id: 'vintage', label: 'Vintage', css: 'sepia(.6)' },
];
const TIMERS = [0, 3, 5, 10];
const GIF = { seconds: 3, fps: 12, width: 320 };
const VIDEO_FPS = 30;

const cam = Object.assign(
  { mode: 'photo', filter: 'none', zoom: 1, timer: 0, ring: false, mic: true },
  JSON.parse(localStorage.getItem('notchku.cam') || '{}'),
);
let camStream = null;
let camStopTimer = null;
let camBusy = false;        // lagi hitung mundur / bikin GIF / nyimpen
let recorder = null;        // MediaRecorder waktu lagi rekam video
let recStart = 0;
let recClock = null;

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const filterOf = (id) => FILTERS.find((f) => f.id === id) || FILTERS[0];

function isRecording() { return !!recorder; }

function saveCam() { localStorage.setItem('notchku.cam', JSON.stringify(cam)); }

// ---------- kamera nyala / mati ----------

function updateCamera() {
  const s = state.settings;
  // waktu ngerekam / hitung mundur / bikin GIF kamera tetep nyala walaupun pulau nutup
  const want = (state.expanded && s.showMirror && state.tab === 'mirror') || camBusy || !!recorder;
  renderCam();
  if (want) {
    clearTimeout(camStopTimer);
    if (!camStream) startCamera();
  } else if (camStream) {
    clearTimeout(camStopTimer);
    camStopTimer = setTimeout(stopCamera, 300);
  }
}

async function startCamera() {
  $('mirrorMsg').textContent = 'Nyalain kamera…';
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ video: { width: 1280, height: 720 }, audio: false });
    if (camStream) { stream.getTracks().forEach((t) => t.stop()); return; }
    camStream = stream;
    $('video').srcObject = stream;
    $('mirrorMsg').textContent = '';
    updateCamera(); // kalau udah ditutup duluan sebelum kamera siap → dimatiin lagi
  } catch {
    $('mirrorMsg').textContent = 'Kamera nggak bisa dibuka. Cek izin kamera di Settings Windows → Privacy → Camera.';
  }
  renderCam();
}

function stopCamera() {
  if (camBusy || recorder) return;
  if (camStream) camStream.getTracks().forEach((t) => t.stop());
  camStream = null;
  $('video').srcObject = null;
  renderCam();
}

// ---------- tampilan ----------

function renderCam() {
  const el = $('cam');
  el.dataset.mode = cam.mode;
  el.classList.toggle('ring', cam.ring);
  el.classList.toggle('recording', !!recorder);
  $('mirror').dataset.filter = cam.filter;
  $('mirror').style.setProperty('--zoom', cam.zoom);
  $('video').classList.toggle('flip', !!state.settings?.mirrorFlip);
  $('camFilter').querySelector('span').textContent = filterOf(cam.filter).label;
  $('camZoom').value = cam.zoom;
  $('camTimer').classList.toggle('on', cam.timer > 0);
  $('camTimer').querySelector('b').textContent = cam.timer || '';
  $('camRing').classList.toggle('on', cam.ring);
  $('camMic').classList.toggle('on', cam.mic);
  $('camMic').disabled = !!recorder;
  $('camMic').title = cam.mic ? 'Rekam dengan suara' : 'Rekam tanpa suara';
  $('camModes').classList.toggle('locked', camBusy || !!recorder);
  $('camModes').querySelectorAll('button').forEach((b) => b.classList.toggle('active', b.dataset.mode === cam.mode));
  const sh = $('shutter');
  sh.disabled = !camStream || (camBusy && !recorder);
  sh.title = cam.mode === 'photo' ? 'Ambil foto'
    : cam.mode === 'video' ? (recorder ? 'Stop rekam' : 'Mulai rekam')
    : 'Bikin GIF boomerang (3 detik)';
}

function flash() {
  const f = $('flash');
  f.classList.remove('go');
  void f.offsetWidth; // restart animasi
  f.classList.add('go');
}

async function countdown(seconds) {
  for (let n = seconds; n > 0; n--) {
    const c = $('countdown');
    c.textContent = '';
    void c.offsetWidth;
    c.textContent = n;
    await sleep(1000);
  }
  $('countdown').textContent = '';
}

function showError(text) {
  $('mirrorMsg').textContent = text;
  setTimeout(() => { if ($('mirrorMsg').textContent === text) $('mirrorMsg').textContent = ''; }, 4000);
}

// ---------- olah gambar ----------

/** Gambar frame kamera ke canvas: zoom (potong tengah) → cermin → filter */
function drawFrame(ctx, w, h) {
  const v = $('video');
  const vw = v.videoWidth, vh = v.videoHeight;
  const cw = vw / cam.zoom, ch = vh / cam.zoom;
  ctx.save();
  ctx.filter = filterOf(cam.filter).css;
  if (state.settings.mirrorFlip) { ctx.translate(w, 0); ctx.scale(-1, 1); }
  ctx.drawImage(v, (vw - cw) / 2, (vh - ch) / 2, cw, ch, 0, 0, w, h);
  ctx.restore();
  if (cam.filter === 'vintage') {
    const g = ctx.createRadialGradient(w / 2, h / 2, Math.min(w, h) * 0.35, w / 2, h / 2, Math.hypot(w, h) / 2);
    g.addColorStop(0, 'rgba(0,0,0,0)');
    g.addColorStop(1, 'rgba(0,0,0,.55)');
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, w, h);
  }
}

function newCanvas(w, h) {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  return c;
}

/** "NotchKu 2026-12-19 14.30.12" */
function fileName() {
  const d = new Date();
  const p = (n) => String(n).padStart(2, '0');
  return `NotchKu ${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}.${p(d.getMinutes())}.${p(d.getSeconds())}`;
}

const saveFile = (bytes, ext) =>
  invoke('save_capture', bytes, { headers: { 'x-ext': ext, 'x-name': fileName() } });

// ---------- foto / video / GIF ----------

async function snapPhoto() {
  const v = $('video');
  const canvas = newCanvas(v.videoWidth, v.videoHeight);
  drawFrame(canvas.getContext('2d'), canvas.width, canvas.height);
  flash();
  const blob = await new Promise((r) => canvas.toBlob(r, 'image/jpeg', 0.92));
  await saveFile(new Uint8Array(await blob.arrayBuffer()), 'jpg');
}

async function startRecording() {
  const v = $('video');
  const canvas = newCanvas(v.videoWidth, v.videoHeight);
  const ctx = canvas.getContext('2d');
  const stream = canvas.captureStream(VIDEO_FPS);
  let mic = null;
  if (cam.mic) {
    try {
      mic = await navigator.mediaDevices.getUserMedia({ audio: true });
      mic.getAudioTracks().forEach((t) => stream.addTrack(t));
    } catch { /* mic nggak bisa → rekam tanpa suara */ }
  }
  const mimeType = ['video/webm;codecs=vp9,opus', 'video/webm;codecs=vp8,opus', 'video/webm']
    .find((m) => MediaRecorder.isTypeSupported(m));
  const rec = new MediaRecorder(stream, { mimeType, videoBitsPerSecond: 5_000_000 });
  const chunks = [];
  // setInterval (bukan requestAnimationFrame) biar tetep jalan waktu pulau nutup
  const drawTimer = setInterval(() => drawFrame(ctx, canvas.width, canvas.height), 1000 / VIDEO_FPS);
  rec.ondataavailable = (e) => { if (e.data.size) chunks.push(e.data); };
  rec.onstop = async () => {
    clearInterval(drawTimer);
    clearInterval(recClock);
    stream.getTracks().forEach((t) => t.stop());
    if (mic) mic.getTracks().forEach((t) => t.stop());
    recorder = null;
    render();
    try {
      const blob = new Blob(chunks, { type: 'video/webm' });
      await saveFile(new Uint8Array(await blob.arrayBuffer()), 'webm');
    } catch (e) {
      showError('Video gagal disimpen: ' + e);
    }
    updateCamera();
  };
  drawFrame(ctx, canvas.width, canvas.height);
  rec.start(1000);
  recorder = rec;
  recStart = performance.now();
  const tickClock = () => {
    const t = fmt((performance.now() - recStart) / 1000);
    $('recTime').textContent = t;
    $('actRec').textContent = t;
  };
  tickClock();
  recClock = setInterval(tickClock, 500);
  render(); // live activity "lagi ngerekam" waktu pulau nutup
}

async function makeGif() {
  const v = $('video');
  const w = GIF.width;
  const h = Math.round((w * v.videoHeight) / v.videoWidth);
  const ctx = newCanvas(w, h).getContext('2d', { willReadFrequently: true });
  const count = GIF.seconds * GIF.fps;
  const frameLen = w * h * 4;
  const all = new Uint8Array(frameLen * count);
  const bar = $('gifBar').firstElementChild;
  $('cam').classList.add('gifing');
  try {
    for (let i = 0; i < count; i++) {
      drawFrame(ctx, w, h);
      all.set(ctx.getImageData(0, 0, w, h).data, i * frameLen);
      bar.style.width = `${((i + 1) / count) * 100}%`;
      await sleep(1000 / GIF.fps);
    }
  } finally {
    $('cam').classList.remove('gifing');
    bar.style.width = '0';
  }
  await invoke('save_gif', all, {
    headers: { 'x-width': String(w), 'x-height': String(h), 'x-delay': String(Math.round(100 / GIF.fps)), 'x-name': fileName() },
  });
}

async function shutter() {
  if (!camStream) return;
  if (recorder) { recorder.stop(); return; }
  if (camBusy) return;
  camBusy = true;
  renderCam();
  try {
    await countdown(cam.timer);
    if (cam.mode === 'photo') await snapPhoto();
    else if (cam.mode === 'video') await startRecording();
    else await makeGif();
  } catch (e) {
    showError('Gagal: ' + e);
  } finally {
    camBusy = false;
    updateCamera();
  }
}

// ---------- tombol ----------

document.addEventListener('click', (e) => {
  const t = e.target;
  if (t.closest('#shutter')) { shutter(); return; }
  if (t.closest('#camFilter')) {
    const i = FILTERS.findIndex((f) => f.id === cam.filter);
    cam.filter = FILTERS[(i + 1) % FILTERS.length].id;
  } else if (t.closest('#camTimer')) {
    cam.timer = TIMERS[(TIMERS.indexOf(cam.timer) + 1) % TIMERS.length];
  } else if (t.closest('#camRing')) {
    cam.ring = !cam.ring;
  } else if (t.closest('#camMic')) {
    cam.mic = !cam.mic;
  } else if (t.closest('[data-mode]') && !camBusy && !recorder) {
    cam.mode = t.closest('[data-mode]').dataset.mode;
  } else return;
  saveCam();
  renderCam();
});

document.addEventListener('input', (e) => {
  if (e.target.id !== 'camZoom') return;
  cam.zoom = Math.min(3, Math.max(1, parseFloat(e.target.value) || 1));
  saveCam();
  renderCam();
});
