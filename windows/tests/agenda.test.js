// node windows/tests/agenda.test.js
process.env.TZ = 'Asia/Jakarta';
const assert = require('assert');
const A = require('../src/agenda.js');

const wrap = (body) => `BEGIN:VCALENDAR\r\nVERSION:2.0\r\n${body}END:VCALENDAR\r\n`;
const ev = (lines) => `BEGIN:VEVENT\r\n${lines.join('\r\n')}\r\nEND:VEVENT\r\n`;
const now = new Date(2026, 11, 21, 8, 0); // Senin 21 Des 2026 08:00 WIB
const titles = (txt) => A.eventsToday([wrap(txt)], now).map((e) => e.title);

// acara biasa hari ini (UTC → WIB), yang udah lewat & besok nggak ikut
assert.deepStrictEqual(titles(
  ev(['UID:1', 'SUMMARY:Rapat\\, tim', 'DTSTART:20261221T030000Z', 'DTEND:20261221T040000Z']) +
  ev(['UID:2', 'SUMMARY:Udah lewat', 'DTSTART:20261221T000000Z', 'DTEND:20261221T003000Z']) +
  ev(['UID:3', 'SUMMARY:Besok', 'DTSTART:20261222T030000Z', 'DTEND:20261222T040000Z'])), ['Rapat, tim']);

// TZID + baris terlipat
const tz = A.eventsToday([wrap(ev(['UID:4', 'SUMMARY:Makan', '  siang', 'DTSTART;TZID=Asia/Jakarta:20261221T120000', 'DURATION:PT1H']))], now);
assert.strictEqual(tz[0].title, 'Makan siang');
assert.strictEqual(tz[0].start.getHours(), 12);
// zona ala Windows
assert.strictEqual(A.parseIcsDate('20261221T120000', { TZID: 'SE Asia Standard Time' }).date.getHours(), 12);
assert.strictEqual(A.parseIcsDate('20261221T120000', { TZID: 'Europe/London' }).date.getHours(), 19);

// seharian
assert.deepStrictEqual(titles(ev(['UID:5', 'SUMMARY:Libur', 'DTSTART;VALUE=DATE:20261221', 'DTEND;VALUE=DATE:20261222'])), ['Libur']);

// mingguan Senin & Rabu sejak 2 minggu lalu, kecuali satu tanggal
const weekly = ['UID:6', 'SUMMARY:Gym', 'DTSTART;TZID=Asia/Jakarta:20261207T180000', 'DTEND;TZID=Asia/Jakarta:20261207T190000', 'RRULE:FREQ=WEEKLY;BYDAY=MO,WE'];
assert.deepStrictEqual(titles(ev(weekly)), ['Gym']);
assert.deepStrictEqual(titles(ev([...weekly, 'EXDATE;TZID=Asia/Jakarta:20261221T180000'])), [], 'EXDATE');
assert.deepStrictEqual(titles(ev([...weekly.slice(0, 4), 'RRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=4'])), [], 'COUNT habis (7,9,14,16)');
assert.deepStrictEqual(titles(ev([...weekly.slice(0, 4), 'RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO'])), ['Gym'], 'tiap 2 minggu: 7, 21');
assert.deepStrictEqual(titles(ev([...weekly.slice(0, 4), 'RRULE:FREQ=WEEKLY;UNTIL=20261215T000000Z'])), [], 'UNTIL');

// harian, satu kejadian dipindah jam (RECURRENCE-ID)
assert.deepStrictEqual(A.eventsToday([wrap(
  ev(['UID:7', 'SUMMARY:Standup', 'DTSTART:20261201T020000Z', 'DTEND:20261201T021500Z', 'RRULE:FREQ=DAILY']) +
  ev(['UID:7', 'SUMMARY:Standup (geser)', 'RECURRENCE-ID:20261221T020000Z', 'DTSTART:20261221T060000Z', 'DTEND:20261221T061500Z']))], now)
  .map((e) => `${e.title} ${e.start.getHours()}`), ['Standup (geser) 13']);

// bulanan Senin ke-3 & tahunan
assert.deepStrictEqual(titles(ev(['UID:8', 'SUMMARY:Arisan', 'DTSTART:20260119T100000', 'DTEND:20260119T110000', 'RRULE:FREQ=MONTHLY;BYDAY=3MO'])), ['Arisan']);
assert.deepStrictEqual(titles(ev(['UID:9', 'SUMMARY:Ultah', 'DTSTART;VALUE=DATE:20001221', 'RRULE:FREQ=YEARLY'])), ['Ultah']);
assert.strictEqual(A.nthWeekday(2026, 11, 1, -1).getDate(), 28, 'Senin terakhir Des 2026');

// batal
assert.deepStrictEqual(titles(ev(['UID:10', 'SUMMARY:Batal', 'STATUS:CANCELLED', 'DTSTART:20261221T030000Z'])), []);

// reminder
assert.deepStrictEqual(A.parseReminderInput(' 9.05 minum obat '), { title: 'minum obat', time: '09:05' });
assert.deepStrictEqual(A.parseReminderInput('beli susu'), { title: 'beli susu', time: null });
assert.deepStrictEqual(A.parseReminderInput('25:00 aneh'), { title: '25:00 aneh', time: null });
const list = [
  { id: 1, title: 'besok', day: '2026-12-22', time: null, done: false },
  { id: 2, title: 'sore', day: '2026-12-21', time: '17:00', done: false },
  { id: 3, title: 'kemarin', day: '2026-12-20', time: null, done: false },
  { id: 4, title: 'selesai', day: '2026-12-21', time: null, done: true },
];
assert.deepStrictEqual(A.remindersDue(list, now).map((r) => r.title), ['kemarin', 'sore']);

console.log('agenda: semua tes lulus');
