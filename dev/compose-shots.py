#!/usr/bin/env python3
"""Composes the App Store screenshots from dev/store-shots.py's captures.

  python3 dev/compose-shots.py <iphone captures> <ipad captures> <output folder>

iPhone 1320x2868 and iPad 2064x2752. The look of the live set: near-black ground with a field
of squares, a cyan mono kicker, a large headline, then the app or what it makes. The first one
leads with open source. No price words here (App Review Guideline 2.3.7): "free" is said in the
description and the promotional text. Every person and message is made up.
"""
import concurrent.futures, csv, hashlib, html, io, json, os, random, subprocess, sys, tempfile, zipfile

PHONE, PAD, OUT = (os.path.abspath(p) for p in sys.argv[1:4])
FONTS = os.path.expanduser('~/aso-final/compose-unbubble/fonts')
CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
os.makedirs(OUT, exist_ok=True)

# name, kicker, headline, line, what it shows
IPHONE = [
    ('u01-open-source', 'No account · No tracking · No computer', 'Open source<br>text export.', 'Save a whole conversation as a PDF or CSV, right on your iPhone.', ('screen', 'home')),
    ('u02-pdf-csv', 'PDF / CSV / Photos', 'Save texts as<br>PDF or CSV.', 'Every date, time and sender, sent and received.', ('screen', 'finished')),
    ('u03-print', 'Print text messages', 'A printable record,<br>page by page.', 'Numbered messages and pages, ready to print from your iPhone.', ('pages', (1, 2))),
    ('u04-years', 'iMessage &amp; SMS', 'Years of texts,<br>read in one go.', 'One whole conversation, back to its first message.', ('screen', 'reading')),
    ('u05-court', 'For court and records', 'Text messages<br>for court.', 'A dated transcript with numbered pages and a SHA-256 fingerprint.', ('page', 1)),
    ('u06-photos', 'Photos, videos and files', 'Photos, right where<br>they were sent.', 'Shown in place in the PDF, and saved as files in the zip.', ('page', 2)),
    ('u07-spreadsheet', 'CSV for Excel and Sheets', 'One row per<br>message.', 'Date, time, sender and direction for every text, ready to sort.', ('sheet', None)),
    ('u08-notes', 'Notes to Markdown, PDF or CSV', 'Export your<br>notes too.', 'All of them at once, in their folders.', ('screen', 'notes-finished')),
]
IPAD = [
    ('i01-open-source', 'No account · No tracking · No computer', 'Open source text export.', 'Save a whole conversation as a PDF or CSV, right on your iPad.', ('screen', 'home')),
    ('i02-pdf-csv', 'PDF / CSV / Photos', 'Save texts as PDF or CSV.', 'Every date, time and sender, sent and received.', ('screen', 'finished')),
    ('i03-print', 'Print text messages', 'Printable, page by page.', 'Numbered messages and pages, with photos where they were sent.', ('pages', (1, 2))),
    ('i04-notes', 'Notes to Markdown, PDF or CSV', 'Export your notes too.', 'All of them at once, in their folders.', ('screen', 'notes-finished')),
]


def field(w, h, seed):
    """The squares behind everything, brightest at the top and gone by the middle."""
    rng, step, size, out = random.Random(seed), 44, 22, []
    for y in range(8, h, step):
        for x in range(8, w, step):
            if rng.random() < .52: continue
            light = (.10 if rng.random() < .1 else .05) * max(.22, 1 - y / (h * .5))
            out.append(f'<rect x="{x}" y="{y}" width="{size}" height="{size}" fill="#E4DFD2" fill-opacity="{light:.3f}"/>')
    return f'<svg class="field" width="{w}" height="{h}">{"".join(out)}</svg>'


def pdf_pages(folder):
    """The export's own first pages, as pictures."""
    pdf = next(os.path.join(folder, 'export', f) for f in os.listdir(os.path.join(folder, 'export')) if f.endswith('.pdf'))
    subprocess.run(['swift', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'pdf-pages.swift'), pdf, os.path.join(folder, 'page'), '3'], check=True)
    return sorted(os.path.join(folder, f) for f in os.listdir(folder) if f.startswith('page-'))


def sheet(folder):
    # With photos saved, the spreadsheet comes in the zip beside them.
    name = next(f for f in os.listdir(os.path.join(folder, 'export')) if f.endswith('.zip'))
    with zipfile.ZipFile(os.path.join(folder, 'export', name)) as z:
        with z.open(next(n for n in z.namelist() if n.endswith('.csv'))) as raw:
            rows = [r for _, r in zip(range(24), csv.DictReader(io.TextIOWrapper(raw, encoding='utf-8-sig', newline='')))]
    stamp = next(k for k in rows[0] if k.lower() in ('timestamp', 'date', 'time'))
    body = ''.join(f'<tr><td>{html.escape(r[stamp][:10])}</td><td>{html.escape(r[stamp][11:16])}</td><td>{html.escape(r["Sender"])}</td>'
                   f'<td class="{r["Direction"].lower()}">{r["Direction"]}</td><td>{html.escape(r["Message"]) or "&nbsp;"}</td></tr>' for r in rows)
    return f'<div class="sheet"><b>Messages.csv</b><table><tr><th>Date</th><th>Time</th><th>Sender</th><th>Direction</th><th>Message</th></tr>{body}</table></div>'


def body(kind, what, folder, pages):
    if kind == 'screen': assert os.path.isfile(f'{folder}/{what}.png'), what
    if kind == 'screen': return f'<div class="device"><img src="file://{folder}/{what}.png"></div>'
    if kind == 'pages': return ''.join(f'<img class="paper p{i}" src="file://{pages[n - 1]}">' for i, n in enumerate(what))
    if kind == 'page': return f'<img class="paper one" src="file://{pages[what - 1]}">'
    return sheet(folder)


def page(slide, pad, folder, pages):
    name, kicker, title, line, (kind, what) = slide
    w, h = (2064, 2752) if pad else (1320, 2868)
    s = dict(left=150, top=150, kick=44, head=132, sub=58, art=708, device=1800, radius=54) if pad else \
        dict(left=96, top=152, kick=37, head=124, sub=52, art=850, device=1044, radius=96)
    return f'''<!doctype html><meta charset="utf-8"><style>
@font-face {{ font-family: Geist; src: url(file://{FONTS}/geist-sans-latin-var.woff2); font-weight: 100 900; }}
@font-face {{ font-family: Plex; src: url(file://{FONTS}/ibm-plex-mono-latin-500-normal.woff2); }}
* {{ box-sizing: border-box; }}
body {{ margin: 0; width: {w}px; height: {h}px; overflow: hidden; background: #050607; position: relative; font-family: Geist; }}
.field {{ position: absolute; inset: 0; }}
.copy {{ position: absolute; left: {s['left']}px; right: {s['left'] - 30}px; top: {s['top']}px; }}
.kick {{ font: 500 {s['kick']}px Plex; letter-spacing: .13em; text-transform: uppercase; color: #22D3EE; white-space: nowrap; }}
h1 {{ font-weight: 600; font-size: {s['head']}px; line-height: 1.0; letter-spacing: -.035em; color: #E4DFD2; margin: 38px 0 34px; white-space: nowrap; }}
p {{ font-size: {s['sub']}px; line-height: 1.32; color: #B9B5AB; margin: 0; text-wrap: balance; }}
.device {{ position: absolute; left: 50%; top: {s['art']}px; width: {s['device']}px; transform: translateX(-50%); border-radius: {s['radius']}px;
  overflow: hidden; border: 3px solid rgba(228,223,210,.26); background: #050607; box-shadow: 0 0 120px rgba(34,211,238,.20); }}
.device img {{ display: block; width: 100%; }}
.paper {{ position: absolute; background: #fff; box-shadow: 0 30px 90px rgba(0,0,0,.65); }}
.one {{ left: 96px; width: 1480px; top: {s['art'] + 20}px; }}
.p0 {{ left: {130 if pad else 70}px; top: {s['art'] + 40}px; width: {1080 if pad else 880}px; transform: rotate(-3deg); }}
.p1 {{ right: {130 if pad else 60}px; top: {s['art'] + (470 if pad else 640)}px; width: {1080 if pad else 880}px; transform: rotate(2.4deg); }}
.sheet {{ position: absolute; left: 60px; right: 60px; top: {s['art'] + 10}px; background: #fff; border-radius: 28px; overflow: hidden; color: #1b1b1d; font-size: 31px; }}
.sheet b {{ display: block; font: 500 31px Plex; padding: 24px 28px; background: #E9E9EC; }}
.sheet table {{ border-collapse: collapse; width: 100%; }}
.sheet th {{ text-align: left; background: #F4F4F6; font-weight: 600; }}
.sheet th, .sheet td {{ padding: 19px 10px 19px 28px; border-bottom: 1px solid #E3E3E6; white-space: nowrap; }}
.sheet td:last-child {{ max-width: 430px; overflow: hidden; text-overflow: ellipsis; }}
.sent {{ color: #0A66C2; }} .received {{ color: #14803C; }}
</style>{field(w, h, name)}<div class="copy"><div class="kick">{kicker}</div><h1>{title}</h1><p>{line}</p></div>{body(kind, what, folder, pages)}'''


def render(job):
    slide, pad, folder, pages = job
    w, h = (2064, 2752) if pad else (1320, 2868)
    out = os.path.join(OUT, slide[0] + '.png')
    if os.path.exists(out): os.remove(out)
    with tempfile.TemporaryDirectory() as tmp:
        source = os.path.join(tmp, 'page.html')
        open(source, 'w').write(page(slide, pad, folder, pages))
        # Judged by the picture below, not by Chrome's exit: it can write one and then crash closing.
        subprocess.run([CHROME, '--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1', '--allow-file-access-from-files',
                        '--virtual-time-budget=4000', f'--user-data-dir={tmp}/profile', f'--screenshot={out}', f'--window-size={w},{h}', f'file://{source}'],
                       timeout=60, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    said = subprocess.run(['sips', '-g', 'pixelWidth', '-g', 'pixelHeight', '-g', 'hasAlpha', out], capture_output=True, text=True).stdout
    assert open(out, 'rb').read().endswith(b'IEND\xaeB`\x82'), f'{out} is cut short'
    assert f'pixelWidth: {w}' in said and f'pixelHeight: {h}' in said and 'hasAlpha: no' in said, said
    return out


if __name__ == '__main__':
    jobs = []
    for slides, pad, folder in ((IPHONE, False, PHONE), (IPAD, True, PAD)):
        if not os.path.isdir(folder): print('no captures in', folder); continue
        pages = pdf_pages(folder)
        jobs += [(slide, pad, folder, pages) for slide in slides]
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for out in pool.map(render, jobs): print(out)
    # What submit-1.3.2.sh sends, in this order.
    made = lambda slides: [[f'{s[0]}.png', hashlib.md5(open(os.path.join(OUT, f'{s[0]}.png'), 'rb').read()).hexdigest()] for s in slides]
    if os.path.isdir(PHONE) and os.path.isdir(PAD):
        json.dump({'iphone': made(IPHONE), 'ipad': made(IPAD)}, open(os.path.join(OUT, 'manifest.json'), 'w'), indent=1)
