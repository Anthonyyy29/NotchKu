// NotchKu — agenda: baca kalender iCal (.ics) + logika reminder lokal.
// Fungsi murni (tanpa DOM) biar bisa dites di Node: `node windows/tests/agenda.test.js`

// Nama zona waktu ala Windows/Outlook → IANA (yang dikenal Intl)
const WIN_TZ = {
  'SE Asia Standard Time': 'Asia/Jakarta',
  'Singapore Standard Time': 'Asia/Singapore',
  'Tokyo Standard Time': 'Asia/Tokyo',
  'China Standard Time': 'Asia/Shanghai',
  'India Standard Time': 'Asia/Kolkata',
  'GMT Standard Time': 'Europe/London',
  'W. Europe Standard Time': 'Europe/Berlin',
  'Pacific Standard Time': 'America/Los_Angeles',
  'Eastern Standard Time': 'America/New_York',
  'UTC': 'UTC',
};
const DAYS = { SU: 0, MO: 1, TU: 2, WE: 3, TH: 4, FR: 5, SA: 6 };
const DAY_MS = 86400000;

/** Selisih zona waktu (ms) di suatu saat; null kalau zonanya nggak dikenal */
function tzOffset(tz, ms) {
  try {
    const parts = new Intl.DateTimeFormat('en-US', {
      timeZone: WIN_TZ[tz] || tz, hourCycle: 'h23',
      year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric',
    }).formatToParts(new Date(ms));
    const v = Object.fromEntries(parts.map((p) => [p.type, +p.value]));
    return Date.UTC(v.year, v.month - 1, v.day, v.hour, v.minute, v.second) - Math.floor(ms / 1000) * 1000;
  } catch { return null; }
}

/** Nilai tanggal iCal → { date, allDay } */
function parseIcsDate(value, params = {}) {
  const m = /^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$/.exec(value.trim());
  if (!m) return null;
  const [y, mo, d] = [+m[1], +m[2] - 1, +m[3]];
  if (m[4] === undefined) return { date: new Date(y, mo, d), allDay: true };
  const [h, mi, s] = [+m[4], +m[5], +m[6]];
  if (m[7]) return { date: new Date(Date.UTC(y, mo, d, h, mi, s)), allDay: false };
  if (params.TZID) {
    const guess = Date.UTC(y, mo, d, h, mi, s);
    const off = tzOffset(params.TZID, guess);
    if (off !== null) {
      const ms = guess - off;
      const off2 = tzOffset(params.TZID, ms); // koreksi sekali di sekitar pergantian DST
      return { date: new Date(guess - (off2 ?? off)), allDay: false };
    }
  }
  return { date: new Date(y, mo, d, h, mi, s), allDay: false }; // waktu "mengambang" = waktu lokal
}

function parseDuration(v) {
  const m = /^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/.exec(v || '');
  if (!m) return 0;
  const ms = ((+m[2] || 0) * 7 * 86400 + (+m[3] || 0) * 86400 + (+m[4] || 0) * 3600 + (+m[5] || 0) * 60 + (+m[6] || 0)) * 1000;
  return m[1] === '-' ? -ms : ms;
}

function unescapeText(s) {
  return s.replace(/\\n/gi, ' ').replace(/\\([,;\\])/g, '$1');
}

/** Teks .ics → daftar acara mentah */
function parseICS(text) {
  const lines = text.replace(/\r\n[ \t]/g, '').replace(/\n[ \t]/g, '').split(/\r?\n/);
  const events = [];
  let ev = null;
  for (const line of lines) {
    if (line === 'BEGIN:VEVENT') { ev = { exdates: [] }; continue; }
    if (line === 'END:VEVENT') { if (ev && ev.start) events.push(ev); ev = null; continue; }
    if (!ev) continue;
    const colon = line.indexOf(':');
    if (colon < 0) continue;
    const [name, ...rawParams] = line.slice(0, colon).split(';');
    const value = line.slice(colon + 1);
    const params = Object.fromEntries(rawParams.map((p) => {
      const i = p.indexOf('=');
      return [p.slice(0, i).toUpperCase(), p.slice(i + 1).replace(/^"|"$/g, '')];
    }));
    switch (name.toUpperCase()) {
      case 'UID': ev.uid = value; break;
      case 'SUMMARY': ev.title = unescapeText(value); break;
      case 'STATUS': ev.cancelled = value.toUpperCase() === 'CANCELLED'; break;
      case 'DTSTART': { const d = parseIcsDate(value, params); if (d) { ev.start = d.date; ev.allDay = d.allDay; } break; }
      case 'DTEND': { const d = parseIcsDate(value, params); if (d) ev.end = d.date; break; }
      case 'DURATION': ev.duration = parseDuration(value); break;
      case 'RRULE': ev.rrule = Object.fromEntries(value.split(';').map((p) => p.split('='))); break;
      case 'EXDATE': for (const v of value.split(',')) { const d = parseIcsDate(v, params); if (d) ev.exdates.push(d.date.getTime()); } break;
      case 'RECURRENCE-ID': { const d = parseIcsDate(value, params); if (d) ev.recurrenceId = d.date.getTime(); break; }
    }
  }
  return events;
}

function sameTime(base, day) {
  const d = new Date(day);
  d.setHours(base.getHours(), base.getMinutes(), base.getSeconds(), 0);
  return d;
}

/** Hari ke-n (1 = pertama, -1 = terakhir) dengan hari `wd` di bulan tsb */
function nthWeekday(y, mo, wd, n) {
  if (n > 0) {
    const first = new Date(y, mo, 1).getDay();
    const d = new Date(y, mo, 1 + ((wd - first + 7) % 7) + (n - 1) * 7);
    return d.getMonth() === mo ? d : null;
  }
  const lastDay = new Date(y, mo + 1, 0);
  const d = new Date(y, mo, lastDay.getDate() - ((lastDay.getDay() - wd + 7) % 7) + (n + 1) * 7);
  return d.getMonth() === mo ? d : null;
}

/**
 * Semua jam mulai acara berulang sampai `until`.
 * shortcut: aturan dihitung di waktu lokal & cuma FREQ + INTERVAL/COUNT/UNTIL/BYDAY/BYMONTHDAY;
 * BYSETPOS, BYWEEKNO, dll. belum — acara kayak gitu cuma muncul di tanggal mulainya.
 */
function* occurrences(ev, until) {
  const r = ev.rrule;
  if (!r) { yield ev.start; return; }
  const interval = Math.max(1, +r.INTERVAL || 1);
  const count = r.COUNT ? +r.COUNT : Infinity;
  const limit = Math.min(until, r.UNTIL ? parseIcsDate(r.UNTIL)?.date.getTime() ?? until : until);
  const s = ev.start;
  let n = 0;
  const ok = (d) => d && d >= s && d.getTime() <= limit;

  if (r.FREQ === 'WEEKLY') {
    const days = (r.BYDAY ? r.BYDAY.split(',').map((x) => DAYS[x.slice(-2)]) : [s.getDay()])
      .sort((a, b) => ((a + 6) % 7) - ((b + 6) % 7)); // urut Senin → Minggu
    const monday = new Date(s.getFullYear(), s.getMonth(), s.getDate() - ((s.getDay() + 6) % 7));
    for (let w = 0; w < 5000; w += interval) {
      for (const wd of days) {
        const d = sameTime(s, new Date(monday.getFullYear(), monday.getMonth(), monday.getDate() + w * 7 + ((wd + 6) % 7)));
        if (d < s) continue;
        if (d.getTime() > limit || n >= count) return;
        n++;
        yield d;
      }
    }
    return;
  }

  for (let i = 0; i < 20000; i += interval) {
    let d = null;
    if (r.FREQ === 'DAILY') d = sameTime(s, new Date(s.getFullYear(), s.getMonth(), s.getDate() + i));
    else if (r.FREQ === 'MONTHLY') {
      const y = s.getFullYear(), mo = s.getMonth() + i;
      const by = r.BYDAY && /^([+-]?\d)?(\w\w)$/.exec(r.BYDAY);
      if (by) {
        const base = nthWeekday(new Date(y, mo, 1).getFullYear(), new Date(y, mo, 1).getMonth(), DAYS[by[2]], +(by[1] || 1));
        d = base && sameTime(s, base);
      } else {
        const day = +(r.BYMONTHDAY || s.getDate());
        const c = new Date(y, mo, day);
        d = c.getDate() === day ? sameTime(s, c) : null; // 31 Feb → dilewat
      }
    } else if (r.FREQ === 'YEARLY') {
      const c = new Date(s.getFullYear() + i, s.getMonth(), s.getDate());
      d = c.getMonth() === s.getMonth() ? sameTime(s, c) : null;
    } else { yield s; return; }
    if (d && d.getTime() > limit) return;
    if (!ok(d)) continue;
    if (n >= count) return;
    n++;
    yield d;
  }
}

/** Acara hari ini yang belum selesai, urut jam mulai: [{ title, start, end, allDay }] */
function eventsToday(icsTexts, now = new Date()) {
  const dayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const dayEnd = dayStart + DAY_MS;
  const all = icsTexts.flatMap(parseICS);
  // acara yang diubah satu kali (RECURRENCE-ID) gantiin kejadian aslinya
  const moved = new Set(all.filter((e) => e.recurrenceId).map((e) => `${e.uid}|${e.recurrenceId}`));
  const out = [];
  for (const ev of all) {
    if (ev.cancelled && !ev.recurrenceId) continue;
    const dur = ev.end ? ev.end - ev.start : ev.duration || (ev.allDay ? DAY_MS : 0);
    if (ev.recurrenceId && ev.cancelled) continue;
    for (const st of occurrences(ev, dayEnd - 1)) {
      const t = st.getTime();
      if (ev.exdates.includes(t)) continue;
      if (!ev.recurrenceId && moved.has(`${ev.uid}|${t}`)) continue;
      const end = t + dur;
      if (t < dayEnd && end > now.getTime() && end > dayStart) {
        out.push({ title: ev.title || '(Tanpa judul)', start: new Date(t), end: new Date(end), allDay: !!ev.allDay });
      }
    }
  }
  return out.sort((a, b) => a.start - b.start);
}

// ---------- reminder lokal ----------

/** "14:30 Meeting" / "14.30 meeting" → { title, time: "14:30" } (jam opsional) */
function parseReminderInput(text) {
  const t = text.trim();
  const m = /^(\d{1,2})[:.](\d{2})\s+(.+)$/.exec(t);
  if (m && +m[1] < 24 && +m[2] < 60) return { title: m[3].trim(), time: `${m[1].padStart(2, '0')}:${m[2]}` };
  return { title: t, time: null };
}

function dayKey(d) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

/** Waktu jatuh tempo reminder (Date) */
function reminderDue(r) {
  const [y, mo, d] = r.day.split('-').map(Number);
  const [h, mi] = (r.time || '23:59').split(':').map(Number);
  return new Date(y, mo - 1, d, h, mi);
}

/** Reminder yang belum selesai & jatuh temponya hari ini atau udah lewat (telat duluan) */
function remindersDue(list, now = new Date()) {
  const today = dayKey(now);
  return list.filter((r) => !r.done && r.day <= today).sort((a, b) => reminderDue(a) - reminderDue(b));
}

if (typeof module !== 'undefined') {
  module.exports = { parseICS, parseIcsDate, occurrences, eventsToday, parseReminderInput, remindersDue, reminderDue, dayKey, nthWeekday };
}
