"""Build report-round5.html: the combined design (Screenplay+ Stage) and the file-layout
study.

    python3 -I design/explorations/build_report_round5.py "$PWD"
    python3 -I design/explorations/build_report_round5.py "$PWD" --t3 out.html
"""

import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
T3 = len(sys.argv) > 2 and sys.argv[2] == "--t3"
EXPLORE = os.path.join(ROOT, "design", "explorations")
OUT = sys.argv[3] if T3 else os.path.join(EXPLORE, "report-round5.html")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def esc(text):
    return html.escape(text, quote=False)


def md_inline(text):
    out = []
    for part in re.split(r"(`[^`]+`|\*\*[^*]+\*\*)", text):
        if part.startswith("`") and part.endswith("`") and len(part) > 1:
            out.append("<code>" + esc(part[1:-1]) + "</code>")
        elif part.startswith("**") and part.endswith("**") and len(part) > 4:
            out.append("<b>" + esc(part[2:-2]) + "</b>")
        else:
            out.append(esc(part))
    return "".join(out)


def prose_html(text):
    out, depth, buf = [], 0, ""
    for ch in text:
        if ch == "{":
            if depth == 0:
                out.append(esc(buf))
                buf = ""
            depth += 1
            buf += ch
        elif ch == "}" and depth > 0:
            depth -= 1
            buf += ch
            if depth == 0:
                out.append('<span class="lg">' + esc(buf) + "</span>")
                buf = ""
        else:
            buf += ch
    out.append(esc(buf) if depth == 0 else '<span class="lg">' + esc(buf) + "</span>")
    return "".join(out)


def find_text_start(line):
    """Index of the first `|` or `?` sigil outside quotes and braces, or -1."""
    quoted, depth = False, 0
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        elif not quoted and ch == "{":
            depth += 1
        elif not quoted and ch == "}":
            depth = max(depth - 1, 0)
        elif not quoted and depth == 0 and ch in "|?":
            return i
        elif not quoted and line.startswith("//", i):
            return -1
    return -1


def split_comment(line):
    quoted = False
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        if not quoted and line.startswith("//", i) and not line.startswith("///", i):
            return line[:i], line[i:]
    return line, ""


HEAD = re.compile(r"^(area|card|menu|formula|routine|host|character|kind|quality|fixed|"
                  r"VAR|CONST|LIST|EXTERNAL|===|=)\b|^(===|=)")
CLOSE = re.compile(r"^(end\b|else\b|also\b|-)")
CHOICE = re.compile(r"^(do|say|\*|\+)")


def is_comment(line):
    s = line.lstrip()
    return s.startswith("//") and not s.startswith("///")


def render_krt(text, ink=False):
    rows = []
    lines = text.rstrip("\n").split("\n")
    for number, line in enumerate(lines, 1):
        s = line.lstrip()
        blank = not s
        if is_comment(line):
            body, cls = f'<span class="cm">{esc(line)}</span>', "r c"
        elif s.startswith("///"):
            body, cls = f'<span class="nt">{esc(line)}</span>', "r"
        elif s.startswith("#"):
            body, cls = f'<span class="tg">{prose_html(line)}</span>', "r"
        elif s.startswith("|"):
            body, cls = f'<span class="pr">{prose_html(line)}</span>', "r"
        else:
            kind = ("hd" if HEAD.match(s) else "cl" if CLOSE.match(s)
                    else "ch" if CHOICE.match(s) else "cd")
            at = -1 if ink else find_text_start(line)
            code, comment = split_comment(line)
            if at >= 0 and (not comment or at < len(code)):
                sig = "pr" if line[at] == "|" else "ch"
                body = (f'<span class="{kind}">{esc(line[:at])}</span>'
                        f'<span class="{sig}">{prose_html(line[at:])}</span>')
            else:
                body = (f'<span class="{kind}">{esc(code)}</span>'
                        + (f'<span class="cm">{esc(comment)}</span>' if comment else ""))
            cls = "r"
        if blank:
            cls = "r b"
        rows.append(f'<span class="{cls}"><span class="ln">{number}</span>{body}</span>')
    return "".join(rows)


def render_plain(text):
    rows = []
    for number, line in enumerate(text.rstrip("\n").split("\n"), 1):
        s = line.lstrip()
        if s.startswith(("#", "<note", "</note")) or "<note " in s:
            cls = "cm"
        elif s.startswith(("msgstr", "<target")):
            cls = "lg"
        elif s.startswith(("msgid", "<source")):
            cls = "pr"
        else:
            cls = "cd"
        rows.append(f'<span class="r"><span class="ln">{number}</span>'
                    f'<span class="{cls}">{esc(line)}</span></span>')
    return "".join(rows)


def render_file(path):
    text = read(path)
    if path.endswith((".krt", ".kr")):
        return render_krt(text)
    if path.endswith(".ink"):
        return render_krt(text, ink=True)
    return render_plain(text)


def code_lines(path):
    count = 0
    for line in read(path).split("\n"):
        s = line.strip()
        if s and not s.startswith("//"):
            count += 1
    return count


def all_lines(path):
    return read(path).rstrip("\n").count("\n") + 1


def items(values):
    return "".join(f"<li>{md_inline(v)}</li>" for v in values)


def file_block(path, label, open_=False, hide=True):
    rel = os.path.relpath(path, os.path.join(ROOT, "design"))
    meta = f"{code_lines(path)} code lines, {all_lines(path)} in all"
    cls = "file hide" if hide else "file"
    return (f'<details class="{cls}"{" open" if open_ else ""}><summary><code>{esc(label)}'
            f'</code><span class="meta">{meta}</span></summary>'
            f'<pre><code>{render_file(path)}</code></pre>'
            f'<p class="path">design/{esc(rel)}</p></details>')


HEAD = re.compile(r"^(area|card|menu|formula|routine|host|character|kind|quality|fixed|public|"
                  r"event|on|actor|bark)\b")


def render_engine(text):
    rows = []
    for number, line in enumerate(text.rstrip("\n").split("\n"), 1):
        s = line.lstrip()
        if s.startswith((";", "//", "#")):
            cls = "cm"
        elif s.startswith("["):
            cls = "hd"
        elif s.startswith(("pub ", "const ", "fn ", "var ")):
            cls = "ch"
        else:
            cls = "cd"
        rows.append(f'<span class="r"><span class="ln">{number}</span>'
                    f'<span class="{cls}">{esc(line)}</span></span>')
    return "".join(rows)


def engine_block(path, label, open_=False):
    rel = os.path.relpath(path, os.path.join(ROOT, "design"))
    body = render_plain(read(path)) if path.endswith(".txt") else render_engine(read(path))
    return (f'<details class="file"{" open" if open_ else ""}><summary><code>{esc(label)}'
            f'</code><span class="meta">{all_lines(path)} lines</span></summary>'
            f'<pre><code>{body}</code></pre><p class="path">design/{esc(rel)}</p></details>')


def snippet(text):
    if not text:
        return ""
    return f'<pre class="snip"><code>{render_krt(text)}</code></pre>'



R5 = os.path.join(EXPLORE, "round5")
s = json.load(open(os.path.join(R5, "summary.json"), encoding="utf-8"))
BADGE = {"recommended": "st-new", "alternative": "st-chg", "rejected": "st-rem",
         "verified": "st-new", "assumed": "st-chg", "needs spike": "st-rem"}


def badge(word):
    return f'<span class="st {BADGE.get(word, "st-chg")}">{esc(word)}</span>'


def files_in(folder, main, krt_only=True):
    out = [file_block(main, os.path.relpath(main, folder), open_=True, hide=False)]
    for dirpath, _, names in sorted(os.walk(folder)):
        for name in sorted(names):
            path = os.path.join(dirpath, name)
            if path == main or (krt_only and not name.endswith(".krt")):
                continue
            rel = os.path.relpath(path, folder)
            if name.endswith(".krt"):
                out.append(file_block(path, rel, hide=False))
            else:
                out.append(engine_block(path, rel))
    return "".join(out)


parts = "".join(f'<tr><td><span class="from">{esc(p["from"])}</span></td>'
                f'<td><b>{md_inline(p["what"])}</b><p class="why">{md_inline(p["why"])}</p></td>'
                f'<td>{snippet(p.get("example", ""))}</td></tr>' for p in s["parts"])
dropped = "".join(f'<li><b>{md_inline(d["what"])}</b> <span class="from">{esc(d["from"])}'
                  f'</span>: {md_inline(d["why"])}</li>' for d in s["dropped"])
k = s["keywords"]
kw = (f'<p><b>{k["count"]} keywords</b> (Screenplay+: 36). Adds '
      + (" ".join(f"<code>{esc(w)}</code>" for w in k["added"]) or "none") + "; removes "
      + (" ".join(f"<code>{esc(w)}</code>" for w in k["removed"]) or "none") + ".</p>")
goals = "".join(f'<li><b>{md_inline(g["section"])}</b> {md_inline(g["change"])}</li>'
                for g in s["goals_changes"])
flow = "".join(f'<tr><td><b>{esc(f["step"])}</b></td><td>{md_inline(f["how"])}</td></tr>'
               for f in s["flow"])
engine = "".join(f'<tr><td><b>{md_inline(e["name"])}</b></td><td>{md_inline(e["role"])}</td>'
                 f'<td>{badge(e["status"])}</td></tr>' for e in s["engine_parts"])
safety = "".join(f'<tr><td>{md_inline(x["change"])}</td><td>{md_inline(x["detected"])}</td>'
                 f'<td>{md_inline(x["shown"])}</td></tr>' for x in s["safety"])

layout_names = [l["name"] for l in s["layouts"]]
layout_cards = "".join(f"""
<article class="box lay {'lay-rec' if l['verdict'] == 'recommended' else ''}">
  <header><h3>{md_inline(l['name'])}</h3>{badge(l['verdict'])}</header>
  <pre class="snip"><code>{esc(l['tree'])}</code></pre>
  <ul class="pros">{items(l['pros'])}</ul><ul class="cons">{items(l['cons'])}</ul>
</article>""" for l in s["layouts"])
mhead = "".join(f"<th>{md_inline(n)}</th>" for n in layout_names)
mrows = "".join(
    f'<tr><th scope="row">{md_inline(r["aspect"])}</th>'
    + "".join(f'<td>{md_inline(r["values"].get(n, "—"))}</td>' for n in layout_names)
    + "</tr>" for r in s["layout_matrix"])

f = s["files"]
story_html = files_in(os.path.join(R5, "story"), os.path.join(R5, f["story_main"]),
                      krt_only=False)
alt_html = files_in(os.path.join(R5, "story-alt"), os.path.join(R5, f["alt_main"]))
godot = (engine_block(os.path.join(R5, f["ui"]), f["ui"], open_=True)
         + engine_block(os.path.join(R5, f["tscn"]), f["tscn"])
         + engine_block(os.path.join(R5, f["zig"]), f["zig"]))
LIGHT = """--bg:#f7f6f2; --panel:#ffffff; --ink:#1d1c1a; --muted:#6b6862; --line:#e3e0d8;
  --code-bg:#fbfaf7; --ln:#b3aea4; --up:#2f8a57; --down:#b4351c; --accent:#2a62b8;
  --pr:#1d1c1a; --lg:#8a3fb0; --cm:#9a958b; --tg:#a06a00; --ch:#b4351c; --hd:#2a62b8;
  --cl:#8f8a80; --cd:#3d5a73; --nt:#2f8a57; --mid:#a06a00;
  --cards:#3d7a9c; --plus:#2f8a57; --godot:#478cbf;"""
DARK = """--bg:#141413; --panel:#1c1c1a; --ink:#ecebe6; --muted:#a19d94; --line:#2f2e2a;
  --code-bg:#181817; --ln:#5b5852; --up:#6cc795; --down:#f08a70; --accent:#7aa7f0;
  --pr:#ecebe6; --lg:#c992ea; --cm:#77736b; --tg:#e0b050; --ch:#f08a70; --hd:#7aa7f0;
  --cl:#8a867d; --cd:#9fb8cc; --nt:#6cc795; --mid:#e0b050;
  --cards:#7ab8d9; --plus:#6cc795; --godot:#7fb4e0;"""
T3_VARS = """--bg:transparent; --panel:var(--card); --ink:var(--foreground);
  --muted:var(--muted-foreground); --line:var(--border); --code-bg:var(--code-background);
  --ln:var(--muted-foreground); --up:var(--success); --down:var(--destructive);
  --accent:var(--info); --pr:var(--foreground); --lg:var(--chart-5);
  --cm:var(--muted-foreground); --tg:var(--warning); --ch:var(--destructive); --hd:var(--info);
  --cl:var(--muted-foreground); --cd:var(--chart-4); --nt:var(--success); --mid:var(--warning);
  --cards:var(--chart-1); --plus:var(--success); --godot:var(--info);"""

if T3:
    theme = ":root {" + T3_VARS + "}"
else:
    theme = (":root {" + LIGHT + "}\n@media (prefers-color-scheme: dark) { "
             ":root:not([data-theme=\"light\"]) {" + DARK + "} }\n"
             ":root[data-theme=\"dark\"] {" + DARK + "}")
radius = "var(--radius)" if T3 else "10px"

CSS = theme + """
* { box-sizing:border-box; }
body { margin:0; """ + ("" if T3 else "background:var(--bg); ") + """color:var(--ink);
  font:14px/1.5 ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; }
main { """ + ("padding:0 0 16px;" if T3 else
              "max-width:1500px; margin:0 auto; padding:28px 16px 64px;") + """ }
h1 { font-size:24px; margin:0 0 6px; } h2 { font-size:19px; margin:0 0 6px; }
h3 { font-size:15px; margin:0 0 6px; }
code { font:12.5px/1.45 ui-monospace, SFMono-Regular, Menlo, monospace; }
p code, li code, td code, h2 code { background:var(--code-bg);
  border:1px solid var(--line); border-radius:4px; padding:0 3px; }
.lead { color:var(--muted); max-width:920px; }
.part { font-size:22px; margin:40px 0 4px; padding-top:18px; border-top:3px solid var(--ink); }
section { border-top:2px solid var(--line); margin-top:26px; padding-top:14px; }
section > p.intro { max-width:920px; color:var(--muted); margin:0 0 12px; }
.grid2 { display:grid; grid-template-columns:repeat(2, minmax(0, 1fr)); gap:12px; margin:10px 0; }
.cards2 { display:grid; grid-template-columns:repeat(auto-fill, minmax(min(100%, 420px), 1fr));
  gap:12px; }
@media (max-width:900px) { .grid2 { grid-template-columns:1fr; } }
.box, .col, .topic { background:var(--panel); border:1px solid var(--line);
  border-radius:RADIUS; padding:12px 14px; min-width:0; }
.box p { margin:4px 0 0; font-size:13.5px; }
.col { border-top:4px solid var(--tone); } .col > h3 { color:var(--tone); }
.c-cards { --tone:var(--cards); } .c-plus { --tone:var(--plus); } .c-godot { --tone:var(--godot); }
h3.pair { margin:18px 0 0; }
.topics { display:grid; grid-template-columns:repeat(auto-fill, minmax(min(100%, 640px), 1fr));
  gap:12px; }
.topic header { display:flex; justify-content:space-between; align-items:baseline; gap:8px; }
.two { display:grid; grid-template-columns:repeat(2, minmax(0, 1fr)); gap:10px; }
.two > div { min-width:0; } .two p { margin:2px 0 4px; font-size:13px; }
.two .plus { border-left:3px solid var(--plus); padding-left:8px; }
.two > div:first-child { border-left:3px solid var(--cards); padding-left:8px; }
@media (max-width:640px) { .two { grid-template-columns:1fr; } }
.st { font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:.05em; }
.st-same { color:var(--muted); } .st-chg { color:var(--mid); } .st-new { color:var(--up); }
.st-rem { color:var(--down); }
.sub { font-size:11px; color:var(--muted); text-transform:uppercase; letter-spacing:.05em;
  font-weight:600; margin-top:6px; }
.up, .down { margin:4px 0; font-size:13px; }
.up span, .down span { display:inline-block; width:1.2em; font-weight:700; }
.up span { color:var(--up); } .down span { color:var(--down); }
ul, ol { padding-left:20px; margin:4px 0; } li { margin:4px 0; font-size:13.5px; }
.pros li::marker { color:var(--up); } .cons li::marker { color:var(--down); }
.scroll { overflow-x:auto; border:1px solid var(--line); border-radius:RADIUS;
  background:var(--panel); }
table { border-collapse:collapse; width:100%; }
th, td { text-align:left; vertical-align:top; padding:8px 10px;
  border-bottom:1px solid var(--line); font-size:13px; }
th { color:var(--muted); font-size:12px; text-transform:uppercase; letter-spacing:.04em; }
table.over { min-width:860px; } table.chg { min-width:640px; } table.safe { min-width:560px; }
table.over td a { color:var(--accent); text-decoration:none; }
.dir { display:block; font-size:12px; color:var(--godot); font-weight:600; }
h2 .dir { display:inline; margin-left:8px; }
.pitch { max-width:980px; font-size:14.5px; }
.who { border-left:3px solid var(--godot); padding:4px 12px; margin:8px 0 12px;
  background:var(--code-bg); border-radius:6px; }
.who p { margin:2px 0; }
.comb { max-width:980px; font-size:13.5px; }
pre { margin:6px 0; background:var(--code-bg); border:1px solid var(--line); border-radius:6px;
  padding:8px 10px; overflow:auto; max-height:CODEH; }
pre code { display:block; white-space:pre; font-size:11.5px; }
pre.snip { margin:4px 0; } pre.snip code { font-size:11px; }
.r { display:block; min-height:1.45em; }
.ln { display:inline-block; width:3ch; margin-right:10px; text-align:right; color:var(--ln);
  user-select:none; }
.pr { color:var(--pr); } .lg { color:var(--lg); } .cm { color:var(--cm); font-style:italic; }
.tg { color:var(--tg); } .ch { color:var(--ch); } .hd { color:var(--hd); font-weight:600; }
.cl { color:var(--cl); } .cd { color:var(--cd); } .nt { color:var(--nt); font-style:italic; }
details { margin:8px 0; } summary { cursor:pointer; color:var(--accent); font-weight:600; }
details.file summary { font-weight:400; color:var(--ink); }
.meta { color:var(--muted); font-size:12px; margin-left:8px; display:inline-block; }
.path { color:var(--muted); font-size:11.5px; margin:2px 0 0; word-break:break-all; }
""".replace("RADIUS", radius)
CSS = CSS.replace("CODEH", "640px" if T3 else "80vh")

CSS += """
.lay header { display:flex; justify-content:space-between; align-items:baseline; gap:8px; }
.lay-rec { border-color:var(--up); box-shadow:inset 0 3px 0 var(--up); }
.lays { display:grid; grid-template-columns:repeat(auto-fill, minmax(min(100%, 330px), 1fr));
  gap:12px; }
.from { font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:.05em;
  color:var(--godot); white-space:nowrap; }
.why { margin:2px 0 0; color:var(--muted); }
table.parts { min-width:640px; table-layout:fixed; }
table.parts th:nth-child(1) { width:13%; } table.parts th:nth-child(2) { width:42%; }
table.matrix { min-width:900px; }
table.matrix tbody th { width:14%; text-transform:none; letter-spacing:0; font-size:13px;
  color:var(--ink); }
.rec { background:var(--code-bg); border-left:3px solid var(--up); border-radius:6px;
  padding:10px 14px; margin:12px 0; max-width:980px; }
.rec p { margin:4px 0 0; }
.gd li { font-size:14px; }
"""

title = "Screenplay+ Stage"
page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>{CSS}</style></head>
<body><main>
{"" if T3 else "<h1>" + title + "</h1>"}
<p class="lead">{md_inline(s['pitch'])} Written by a subagent from
<code>round5/BRIEF.md</code>; checked by reading only, no parser or Godot build exists.</p>

<section><h2>What it is made of</h2>
<div class="scroll"><table class="parts"><thead><tr><th>From</th><th>Part</th><th>Example</th>
</tr></thead><tbody>{parts}</tbody></table></div>
<div class="grid2">
  <div class="box"><h3>Keywords and goals.md</h3>{kw}<ul>{goals}</ul></div>
  <div class="box"><h3>Left out ({len(s['dropped'])})</h3><ul>{dropped}</ul></div>
</div></section>

<section><h2>One file per level?</h2>
<p class="intro">Every layout compiles to the same story: each <code>.krt</code> imports on its
own and the story is linked in memory, so the choice is about people and tools, not about the
language.</p>
<div class="rec"><div class="sub">Recommendation</div>
<p>{md_inline(s['layout_recommendation'])}</p></div>
<div class="lays">{layout_cards}</div>
<h3 style="margin-top:16px">Implications side by side</h3>
<div class="scroll"><table class="matrix"><thead><tr><th>Aspect</th>{mhead}</tr></thead>
<tbody>{mrows}</tbody></table></div></section>

<section><h2>What it means for the gdzig plugin</h2>
<div class="grid2">
  <div class="box"><h3>Implications, most important first</h3>
    <ol class="gd">{items(s['gdzig_implications'])}</ol></div>
  <div class="box"><h3>Engine parts</h3><div class="scroll" style="border:0">
    <table><tbody>{engine}</tbody></table></div></div>
</div></section>

<section><h2>How a conversation runs</h2>
<div class="scroll"><table><tbody>{flow}</tbody></table></div>
<div class="grid2 steps">
  <div class="box"><h3>Writer</h3><ol>{items(s['writer_steps'])}</ol></div>
  <div class="box"><h3>Level designer</h3><ol>{items(s['designer_steps'])}</ol></div>
</div>
<details><summary>What breaks when something is renamed or deleted ({len(s['safety'])})
</summary><div class="scroll"><table class="safe"><thead><tr><th>Change</th><th>Detected</th>
<th>Shown</th></tr></thead><tbody>{safety}</tbody></table></div></details></section>

<section><h2>The story, two layouts</h2>
<p class="intro">Left: the recommended layout, a level file per level folder with Pip split
into his own file. Right: the market as a file per character.</p>
<div class="grid2">
  <div class="col c-plus"><h3>Recommended: level file + splits</h3>{story_html}</div>
  <div class="col c-cards"><h3>Alternative: file per character</h3>{alt_html}</div>
</div></section>

<section><h2>In Godot</h2>
<div class="col c-godot">{godot}</div></section>

<section><h2>Gains, costs, doubts</h2>
<div class="grid2">
  <div class="box"><h3>Gains</h3><ul class="pros">{items(s['pros'])}</ul></div>
  <div class="box"><h3>Costs</h3><ul class="cons">{items(s['cons'])}</ul></div>
</div>
<div class="box"><h3>Unsure</h3><ul>{items(s['unsure'])}</ul></div>
<p class="path">Full draft: design/explorations/round5/DRAFT.md</p></section>
</main></body></html>
"""

with open(OUT, "w", encoding="utf-8") as fh:
    fh.write(page)
print(OUT, len(page))
