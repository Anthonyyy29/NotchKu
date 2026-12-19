// Lirik berjalan (sumber: LRCLIB, database lirik komunitas dengan timing per baris).
// Sama kayak versi Mac (mac/Sources/NotchKu/Lyrics.swift).

/** "For Whom The Bell Tolls - Remastered (feat. X)" → "For Whom The Bell Tolls" */
function cleanTitle(title) {
  return title.split(' - ')[0].replace(/\([^)]*\)|\[[^\]]*\]/g, '').replace(/\s+/g, ' ').trim();
}

/** Format LRC: "[01:23.45] teks" (bisa beberapa timestamp di satu baris) → [{ t, text }] urut waktu */
function parseLRC(lrc) {
  const out = [];
  for (const raw of lrc.split(/\r?\n/)) {
    let rest = raw;
    const times = [];
    let m;
    while ((m = /^\[(\d+):(\d+(?:\.\d+)?)\]/.exec(rest))) {
      times.push(Number(m[1]) * 60 + Number(m[2]));
      rest = rest.slice(m[0].length);
    }
    const text = rest.trim();
    for (const t of times) out.push({ t, text });
  }
  return out.sort((a, b) => a.t - b.t);
}

/** Baris yang lagi dinyanyiin di detik `pos` (-1 = belum mulai) */
function lyricIndex(lines, pos) {
  const t = pos + 0.25; // muncul sedikit lebih awal biar pas
  let lo = 0, hi = lines.length - 1, found = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].t <= t) { found = mid; lo = mid + 1; } else hi = mid - 1;
  }
  return found;
}

/** Pilih hasil yang punya lirik ber-timing & durasinya paling deket sama lagu yang diputar */
function pickBest(results, duration) {
  const list = results.filter((r) => r.syncedLyrics && !r.instrumental);
  list.sort((a, b) => Math.abs((a.duration || 0) - duration) - Math.abs((b.duration || 0) - duration));
  const best = list[0];
  if (!best || (duration > 0 && Math.abs((best.duration ?? duration) - duration) > 8)) return null;
  return best;
}

/** Cari di LRCLIB. Hasil [] = nggak ketemu, null = gagal konek (jangan di-cache, coba lagi nanti) */
async function fetchLyrics(title, artist, duration) {
  const track = cleanTitle(title);
  const mainArtist = artist.split(/[,&]/)[0].trim() || artist;
  const queries = [{ track_name: track, artist_name: mainArtist }, { q: `${mainArtist} ${track}` }];
  let reached = false;
  for (const q of queries) {
    try {
      const r = await fetch('https://lrclib.net/api/search?' + new URLSearchParams(q));
      if (!r.ok) continue;
      reached = true;
      const best = pickBest(await r.json(), duration);
      const lines = best ? parseLRC(best.syncedLyrics) : [];
      if (lines.length) return lines;
    } catch { /* offline / timeout → coba query berikutnya */ }
  }
  return reached ? [] : null;
}

if (typeof module !== 'undefined') module.exports = { cleanTitle, parseLRC, lyricIndex, pickBest };
