#!/usr/bin/env python3
"""Bikin ulang lembar gambar kucing (<ras>.png) dari contoh yang disetujui.
Baris = urutan PetPose di PetSprites.swift, kolom = 30 gambar (10/detik), 80x80 per gambar.
Butuh Google Chrome. Cuma dijalanin kalau gambarnya diubah:  python3 make-sprites.py"""
import base64, pathlib, re, subprocess, tempfile

HERE = pathlib.Path(__file__).resolve().parent
MOCKUP = HERE.parents[2] / "docs/superpowers/specs/2026-12-24-pet-rumah-mockup.html"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
POSES = ("walk run sit sleep happy purr purrLeft purrlie purrlieLeft sulk drag yawn stretch lick scratch "
         "roll shock limp eat bath ball music peek pounce").split()

page = MOCKUP.read_text()
engine = page[page.index("// Tiap model"):page.index("const $=i=>")]
script = engine + """
const cell=document.createElement('canvas');cell.width=cell.height=80;
for(const k in ST){const sheet=document.createElement('canvas');sheet.width=2400;sheet.height=80*POSES.length;const g=sheet.getContext('2d');
 POSES.forEach((p,row)=>{side=p.endsWith('Left')?-1:1;for(let f=0;f<30;f++){draw(cell,k,p.replace('Left',''),f/10+.001,false);g.drawImage(cell,f*80,row*80)}});
 const out=document.createElement('pre');out.id=k;out.textContent=sheet.toDataURL('image/png');document.body.append(out)}
document.body.append('SELESAI');"""
html = f"<!doctype html><body><script>const POSES={POSES!r};{{{script}}}</script></body>"

with tempfile.TemporaryDirectory() as tmp:
    src = pathlib.Path(tmp, "page.html")
    src.write_text(html)
    dom = subprocess.run([CHROME, "--headless=new", f"--user-data-dir={tmp}/profile", "--no-first-run",
                          "--dump-dom", src.as_uri()], capture_output=True, text=True, timeout=120).stdout
sheets = re.findall(r'<pre id="(\w+)">data:image/png;base64,([^<]+)</pre>', dom)
assert len(sheets) == 8 and "SELESAI" in dom, "Chrome nggak ngasih 8 lembar"
for name, data in sheets:
    (HERE / f"{name}.png").write_bytes(base64.b64decode(data))
    print(name, len(data) * 3 // 4 // 1024, "KB")
