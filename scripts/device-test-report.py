#!/usr/bin/env python3
"""Device UI test report: every step's screenshot, laid out as a state machine (prompt 319).

Reads one or more folders written by

    xcrun xcresulttool export attachments --path <run.xcresult> --output-path <folder>
    xcrun xcresulttool get test-results tests --path <run.xcresult> > <folder>/tests.json   (optional)

and writes ONE folder holding `index.html` and `shots/` (the screenshots as JPEG; zip the folder
to pass it on). Python 3 standard library only; run with `python3 -I`. The JPEG conversion uses
macOS `sips` when it is there, and copies the PNGs otherwise.

Steps come from attachments named by `DeviceStepTestCase` (SnappetUITests/DeviceTestSteps.swift):

    <TestClass>.<testMethod>|<NN>|<action>|<screen>

Any other image attachment of a test (an older test's `snap("…")`, XCTest's automatic failure
screenshot) is left out: it could show anything on the phone. A step kept as text (its screenshot
was not taken: another app or the share sheet was showing) is a card without a picture. Two runs of
one test are two sections, never interleaved; a folder without a readable manifest.json is skipped
with a note on stderr.

Usage:
    python3 -I scripts/device-test-report.py --out <dir> [--title T] [--phone P] [--commit C]
        [--items items.json] <attachments folder> [<attachments folder> …]

`items.json` maps "Class.method" (or "Class") to {"items": "7, 8", "order": 7}: the phone-list items
a test covers and where its section goes. Tests without an entry come last, by name.
"""
import argparse
import datetime
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys

STEP_NAME = re.compile(r"^(?P<test>[^|]+)\|(?P<n>\d+)\|(?P<action>[^|]*)\|(?P<screen>[^|]*)$")
# What xcresulttool adds to an exported attachment's name: "_<n>_<UUID>", put before the LAST dot of the name
# (which can be inside the name itself, between the class and the method) or at its end, plus an extension.
# It also drops colons, so the tests write none (`DeviceStepTestCase` turns ": " into " — ").
EXPORT_SUFFIX = re.compile(r"_\d+_[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")


def clean_name(human):
    """The attachment's name as the test gave it, from xcresulttool's suggested file name."""
    name = EXPORT_SUFFIX.sub("", human)
    return re.sub(r"\.(png|jpe?g|heic)$", "", name, flags=re.IGNORECASE)


def read_manifest(folder):
    """The folder's manifest.json, or None (with a note on stderr) when it is missing or unreadable."""
    path = os.path.join(folder, "manifest.json")
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        print(f"skipped {folder}: no readable manifest.json ({e})", file=sys.stderr)
        return None


def test_key(identifier):
    """'SnappetUITests/StudioPhotosDeviceUITests/testX()' or 'Class/testX()' → 'Class.testX'."""
    parts = [p for p in identifier.replace("()", "").split("/") if p]
    if len(parts) >= 2:
        return f"{parts[-2]}.{parts[-1]}"
    return identifier


def read_results(folder):
    """{'Class.method': ('Passed'|'Failed'|'Skipped', [failure messages])} from tests.json, if present."""
    path = os.path.join(folder, "tests.json")
    out = {}
    if not os.path.exists(path):
        return out

    def walk(node):
        if node.get("nodeType") == "Test Case":
            messages = []
            for child in node.get("children", []) or []:
                if child.get("nodeType") == "Failure Message":
                    messages.append(child.get("name", ""))
            out[test_key(node.get("nodeIdentifier", node.get("name", "")))] = (node.get("result", "?"), messages)
        for child in node.get("children", []) or []:
            walk(child)

    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    for node in data.get("testNodes", []):
        walk(node)
    return out


def convert(src, dst_dir, stem):
    """A JPEG (or the PNG) of `src` in `dst_dir`; returns its file name."""
    if shutil.which("sips"):
        name = stem + ".jpg"
        dst = os.path.join(dst_dir, name)
        r = subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "70", "-Z", "1400",
                            src, "--out", dst], capture_output=True)
        if r.returncode == 0 and os.path.exists(dst):
            return name
    name = stem + os.path.splitext(src)[1]
    shutil.copyfile(src, os.path.join(dst_dir, name))
    return name


def collect(folders, shots_dir):
    """Tests keyed by "<Class.method>@<run folder>", so two runs of one test are never interleaved.

    Only named steps are shown: an image attachment that is not a step (an automatic failure
    screenshot, an older test's snap) could show anything on the phone, so it is left out."""
    tests = {}

    def test(key, folder):
        return tests.setdefault(f"{key}@{folder}", {"name": key, "run": folder, "steps": [],
                                                    "result": None, "messages": []})

    for folder in folders:
        manifest = read_manifest(folder)
        if manifest is None:
            continue
        results = read_results(folder)
        for entry in manifest:
            key = test_key(entry.get("testIdentifier", "?"))
            t = test(key, folder)
            for a in entry.get("attachments", []):
                file_name = a.get("exportedFileName")
                if not file_name:
                    continue
                human = a.get("suggestedHumanReadableName", file_name)
                m = STEP_NAME.match(clean_name(re.sub(r"\.txt$", "", human)))
                if not m:
                    continue   # not a named step: never shown
                is_image = file_name.lower().endswith((".png", ".jpg", ".jpeg", ".heic"))
                if not is_image and not file_name.lower().endswith(".txt"):
                    continue
                src = os.path.join(folder, file_name)
                if not os.path.exists(src):
                    continue
                # A short hash of where it came from keeps two shots from ever sharing a file name.
                digest = hashlib.sha1(f"{folder}/{file_name}".encode()).hexdigest()[:8]
                stem = re.sub(r"[^A-Za-z0-9]+", "-", key)[:60] + f"-{m.group('n')}-{digest}"
                image = convert(src, shots_dir, stem) if is_image else None
                t["steps"].append({"image": image, "time": a.get("timestamp", 0),
                                   "failure": bool(a.get("isAssociatedWithFailure")),
                                   "n": int(m.group("n")), "action": m.group("action"),
                                   "screen": m.group("screen")})
        for key, (result, messages) in results.items():
            t = test(key, folder)
            t["result"], t["messages"] = result, messages
    for t in tests.values():
        t["steps"].sort(key=lambda s: (s["n"], s["time"]))
        if t["result"] is None:
            ends = [s for s in t["steps"] if s["action"].startswith("End")]
            t["result"] = "Failed" if any("FAILED" in s["action"] for s in ends) else ("Passed" if ends else "?")
    return tests


CSS = """
:root{--bg:#fff;--fg:#1b1d22;--muted:#5d6370;--card:#f4f5f8;--line:#d5d8df;--accent:#4a5fd8;--ok:#13804b;--bad:#c62828;--badbg:#fdecec}
@media (prefers-color-scheme: dark){:root{--bg:#121317;--fg:#e8e9ee;--muted:#9aa0ad;--card:#1d1f25;--line:#343842;--accent:#8ea2ff;--ok:#4cc38a;--bad:#ff6b6b;--badbg:#3a1d1f}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.45 -apple-system,system-ui,sans-serif}
main{max-width:1280px;margin:0 auto;padding:24px 16px 80px}h1{font-size:24px;margin:0 0 4px}h2{font-size:19px;margin:0}
.muted{color:var(--muted)}a{color:var(--accent)}table{border-collapse:collapse;width:100%;margin:12px 0}
td,th{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}
.pass{color:var(--ok);font-weight:700}.fail{color:var(--bad);font-weight:700}.skip{color:var(--muted);font-weight:700}
section{border-top:2px solid var(--line);margin-top:36px;padding-top:18px}
.head{display:flex;flex-wrap:wrap;gap:8px 16px;align-items:baseline}
.msg{background:var(--badbg);border-left:4px solid var(--bad);padding:8px 10px;margin:10px 0;white-space:pre-wrap;font-size:13px}
.diagram{background:var(--card);border-radius:10px;padding:8px;margin:14px 0;overflow-x:auto}
.diagram svg{display:block;margin:0 auto;max-width:100%;height:auto}
.diagram text{fill:var(--fg);font-size:12px}.diagram .node rect{fill:var(--bg);stroke:var(--accent);stroke-width:1.5}
.diagram .edge{stroke:var(--muted);fill:none;stroke-width:1.2}.diagram .elabel{fill:var(--muted);font-size:10px}
.strip{display:flex;flex-wrap:wrap;align-items:center;gap:10px 0}
.card{width:190px;background:var(--card);border:2px solid transparent;border-radius:10px;padding:6px;font-size:12px}
.card.bad{border-color:var(--bad)}.card img{width:100%;border-radius:6px;display:block;cursor:zoom-in;background:#000}
.card .n{font-weight:700;color:var(--accent)}.card .s{font-weight:600;margin:2px 0 4px;min-height:2.6em}
.arrow{width:120px;padding:0 6px;font-size:11px;color:var(--muted);text-align:center}
.arrow::after{content:"→";display:block;font-size:22px;color:var(--accent);line-height:1}
.arrow.bad{color:var(--bad)}
.noshot{aspect-ratio:9/19.5;display:flex;align-items:center;justify-content:center;text-align:center;padding:8px;border-radius:6px;border:1px dashed var(--line);color:var(--muted);font-size:11px}
#lb{position:fixed;inset:0;background:rgba(0,0,0,.85);display:none;align-items:center;justify-content:center;z-index:9;cursor:zoom-out}
#lb img{max-width:96vw;max-height:94vh}#lb.on{display:flex}
@media (max-width:600px){.card{width:44vw}.arrow{width:100%;}.arrow::after{content:"↓"}}
"""

JS = """
document.addEventListener('click',e=>{const t=e.target;const lb=document.getElementById('lb');
if(t.matches('.card img')){lb.querySelector('img').src=t.src;lb.classList.add('on');}
else if(t.closest('#lb')){lb.classList.remove('on');}});
document.addEventListener('keydown',e=>{if(e.key==='Escape')document.getElementById('lb').classList.remove('on')});
"""


def result_class(result):
    return {"Passed": "pass", "Failed": "fail", "Skipped": "skip"}.get(result, "skip")


def diagram(steps):
    """Inline SVG: distinct screens as nodes on a circle, transitions as arrows labelled with step numbers."""
    screens = []
    for s in steps:
        if s["screen"] and s["screen"] not in screens:
            screens.append(s["screen"])
    if not screens:
        return ""
    edges = {}
    prev = None
    for s in steps:
        if not s["screen"]:
            continue
        if prev is not None:
            edges.setdefault((prev, s["screen"]), []).append(s["n"])
        prev = s["screen"]
    import math
    n = len(screens)
    w, h = 900, max(260, 120 + n * 34)
    cx, cy, r = w / 2, h / 2, min(w / 2 - 120, h / 2 - 40)
    pos = {}
    for i, name in enumerate(screens):
        a = -math.pi / 2 + 2 * math.pi * i / n
        pos[name] = (cx + r * math.cos(a), cy + r * math.sin(a))
    out = [f'<svg viewBox="0 0 {w} {h}" width="{w}" role="img" aria-label="Screens and the actions between them">',
           '<defs><marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">'
           '<path d="M0,0 L10,5 L0,10 z" fill="currentColor" class="ahp"/></marker></defs>']
    for (a, b), nums in edges.items():
        label = ",".join(str(x) for x in nums[:6]) + ("…" if len(nums) > 6 else "")
        x1, y1 = pos[a]
        x2, y2 = pos[b]
        if a == b:   # a step that stays on its screen: a small loop above the node
            out.append(f'<path class="edge" d="M{x1-20},{y1-14} C{x1-40},{y1-60} {x1+40},{y1-60} {x1+20},{y1-14}" marker-end="url(#ah)"/>')
            out.append(f'<text class="elabel" x="{x1}" y="{y1-52}" text-anchor="middle">{html.escape(label)}</text>')
            continue
        mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        dx, dy = x2 - x1, y2 - y1
        length = math.hypot(dx, dy) or 1
        ox, oy = -dy / length * 24, dx / length * 24   # bend, so A→B and B→A do not overlap
        sx, sy = x1 + dx / length * 30, y1 + dy / length * 16
        ex, ey = x2 - dx / length * 30, y2 - dy / length * 16
        out.append(f'<path class="edge" d="M{sx:.0f},{sy:.0f} Q{mx+ox:.0f},{my+oy:.0f} {ex:.0f},{ey:.0f}" marker-end="url(#ah)" style="color:var(--muted)"/>')
        out.append(f'<text class="elabel" x="{mx+ox:.0f}" y="{my+oy:.0f}" text-anchor="middle">{html.escape(label)}</text>')
    for name, (x, y) in pos.items():
        tw = min(220, 14 + 7 * len(name))
        out.append(f'<g class="node"><rect x="{x-tw/2:.0f}" y="{y-14:.0f}" width="{tw:.0f}" height="28" rx="8"/>'
                   f'<text x="{x:.0f}" y="{y+4:.0f}" text-anchor="middle">{html.escape(name[:32])}</text></g>')
    out.append("</svg>")
    return '<div class="diagram">' + "".join(out) + '<div class="muted" style="font-size:12px;text-align:center">' \
           'Each arrow is labelled with the step numbers that took that transition.</div></div>'


def strip(steps):
    parts = ['<div class="strip">']
    for i, s in enumerate(steps):
        bad = s["failure"] or "FAILED" in s["action"]
        if i > 0:
            parts.append(f'<div class="arrow{" bad" if bad else ""}">{html.escape(s["action"])}</div>')
        num = f'{s["n"]:02d}'
        screen = s["screen"] or s["action"]
        note = f'<div class="fail" style="font-size:11px">{html.escape(s["action"])}</div>' if bad else ""
        picture = (f'<img loading="lazy" src="shots/{html.escape(s["image"])}" alt="Step {num}: {html.escape(screen)}">'
                   if s["image"] else '<div class="noshot">screenshot removed: showed another app or the share sheet</div>')
        parts.append(f'<div class="card{" bad" if bad else ""}"><span class="n">{num}</span>'
                     f'<div class="s">{html.escape(screen)}</div>{picture}{note}</div>')
    parts.append("</div>")
    return "".join(parts)


def main(argv):
    p = argparse.ArgumentParser()
    p.add_argument("--out", required=True)
    p.add_argument("--title", default="Device UI test report")
    p.add_argument("--phone", default="")
    p.add_argument("--commit", default="")
    p.add_argument("--items", default=None)
    p.add_argument("folders", nargs="+")
    a = p.parse_args(argv)
    shots = os.path.join(a.out, "shots")
    os.makedirs(shots, exist_ok=True)
    tests = collect(a.folders, shots)
    items = {}
    if a.items:
        with open(a.items, encoding="utf-8") as f:
            items = json.load(f)

    def meta(k):
        name = tests[k]["name"]
        return items.get(name) or items.get(name.split(".")[0]) or {}

    names = [t["name"] for t in tests.values()]

    def label(k):
        t = tests[k]
        if names.count(t["name"]) > 1:   # the same test in more than one run: say which
            return f'{t["name"]} — run {os.path.basename(os.path.dirname(t["run"].rstrip("/"))) or t["run"]}'
        return t["name"]

    def anchor(k):
        return re.sub(r"[^A-Za-z0-9]+", "-", k).strip("-")

    order = sorted(tests, key=lambda k: (meta(k).get("order", 999), tests[k]["name"], tests[k]["run"]))
    order = [k for k in order if tests[k]["steps"] or tests[k]["result"] not in (None, "Skipped")]
    now = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    body = [f"<h1>{html.escape(a.title)}</h1>",
            f'<div class="muted">{now} · {html.escape(a.phone)} · build {html.escape(a.commit)}</div>',
            "<table><tr><th>Test</th><th>Phone-list items</th><th>Result</th><th>Steps</th></tr>"]
    for k in order:
        t = tests[k]
        body.append(f'<tr><td><a href="#{anchor(k)}">{html.escape(label(k))}</a></td><td>{html.escape(str(meta(k).get("items", "")))}</td>'
                    f'<td class="{result_class(t["result"])}">{html.escape(t["result"] or "?")}</td>'
                    f'<td>{len(t["steps"])}</td></tr>')
    body.append("</table>")
    for k in order:
        t = tests[k]
        body.append(f'<section id="{anchor(k)}"><div class="head"><h2>{html.escape(label(k))}</h2>'
                    f'<span class="muted">items {html.escape(str(meta(k).get("items", "—")))}</span>'
                    f'<span class="{result_class(t["result"])}">{html.escape(t["result"] or "?")}</span></div>')
        if meta(k).get("note"):
            body.append(f'<p class="muted">{html.escape(meta(k)["note"])}</p>')
        for msg in t["messages"]:
            body.append(f'<div class="msg">{html.escape(msg)}</div>')
        if t["steps"]:
            body.append(diagram(t["steps"]))
            body.append(strip(t["steps"]))
        else:
            body.append('<p class="muted">No screenshots: this test has no step recording.</p>')
        body.append("</section>")
    page = (f'<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            f'<title>{html.escape(a.title)}</title><style>{CSS}</style></head><body><main>{"".join(body)}</main>'
            f'<div id="lb"><img alt="Full-size screenshot"></div><script>{JS}</script></body></html>')
    with open(os.path.join(a.out, "index.html"), "w", encoding="utf-8") as f:
        f.write(page)
    print(os.path.join(a.out, "index.html"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
