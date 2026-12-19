// Jalanin: node windows/tests/lyrics.test.js
const assert = require('assert');
const { cleanTitle, parseLRC, lyricIndex, pickBest } = require('../src/lyrics.js');

assert.strictEqual(cleanTitle('For Whom The Bell Tolls - Remastered'), 'For Whom The Bell Tolls');
assert.strictEqual(cleanTitle('Song (feat. X) [Live]'), 'Song');

const lines = parseLRC('[ar:Queen]\n[00:05.00]Satu\n[00:01.50][00:10.00]Dua\n[00:20.00]\r\n');
assert.deepStrictEqual(lines.map((l) => [l.t, l.text]), [[1.5, 'Dua'], [5, 'Satu'], [10, 'Dua'], [20, '']]);

assert.strictEqual(lyricIndex(lines, 0), -1);
assert.strictEqual(lyricIndex(lines, 1.3), 0);   // +0.25 detik lebih awal
assert.strictEqual(lyricIndex(lines, 7), 1);
assert.strictEqual(lyricIndex(lines, 99), 3);
assert.strictEqual(lyricIndex([], 5), -1);

const res = [
  { duration: 200, syncedLyrics: '[00:01.00]a' },
  { duration: 181, syncedLyrics: '[00:01.00]b' },
  { duration: 180, syncedLyrics: null },
  { duration: 180, syncedLyrics: '[00:01.00]c', instrumental: true },
];
assert.strictEqual(pickBest(res, 180).duration, 181);
assert.strictEqual(pickBest(res, 100), null);        // beda durasi > 8 detik
assert.ok(pickBest(res, 0));  // durasi belum ketauan → tetep ambil
assert.strictEqual(pickBest([], 180), null);

console.log('lyrics ok');
