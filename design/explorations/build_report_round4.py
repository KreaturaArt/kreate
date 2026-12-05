"""Build report-round4.html: cards.md against Screenplay+, and three ideas for linking dialogs
to Godot nodes.

    python3 -I design/explorations/build_report_round4.py "$PWD"
    python3 -I design/explorations/build_report_round4.py "$PWD" --t3 out.html
"""

import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
T3 = len(sys.argv) > 2 and sys.argv[2] == "--t3"
EXPLORE = os.path.join(ROOT, "design", "explorations")
R4 = os.path.join(EXPLORE, "round4")
PLUS = os.path.join(EXPLORE, "round3-drafts", "screenplay-plus")
OUT = sys.argv[3] if T3 else os.path.join(EXPLORE, "report-round4.html")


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


def boxes(pairs):
    return "".join(f'<div class="box"><h3>{md_inline(t)}</h3><p>{md_inline(b)}</p></div>'
                   for t, b in pairs)


IDEAS = [("a-script-names-node", "A", "script → scene"),
         ("b-node-names-dialog", "B", "scene → script"),
         ("c-events-story-decides", "C", "both → shared events")]

SHARED_NEEDS = [
    ("Prove gdzig can host an editor plugin first",
     "All three need an editor plugin (dock, inspector, importer). Godot's GDExtension interface "
     "has `editor_add_plugin` since 4.1, but none of the agents found a gdzig wrapper for it or "
     "an example overriding editor virtuals (`_import`, `_parse_property`). A one-day spike, or "
     "a tiny GDScript shim that registers the plugin, settles this before any design is picked."),
    ("A story is a folder; Godot imports files",
     "Screenplay+ compiles a folder; Godot's importer works per file. Every idea needs the same "
     "workaround: each `.krt` imports as a stub, and the story file is reimported when any of "
     "them changes."),
    ("Stable IDs exist already",
     "Screenplay+'s `lines.lock` already gives every text line a generated ID for translation "
     "and voice-over. Characters and areas can get theirs from the same file, so a link survives "
     "renames in any of the three ideas."),
    ("`EditorDock` is new",
     "Godot 4.7 marks `EditorDock` experimental; the older dock call is deprecated. The dock "
     "should be a thin layer that can move between the two."),
]

DECISION = [
    ("Where does a link live?",
     "In the script (A, C): the writer owns it, reviews show it as a text diff, scenes stay plain. "
     "In the scene (B): the writer links by dragging in the editor, the script stays free of the "
     "engine, but links sit in `.tscn` files that level designers also edit."),
    ("Who decides what plays?",
     "A: one area per event and character, fixed in the script. B: the node names one "
     "conversation. C: the story picks from a priority list per event, so a story beat can cut "
     "in on several characters without flags."),
    ("A combination that keeps each idea's strength",
     "A's identity (a character names its node group; scenes hold only Godot groups) plus C's "
     "dispatch (`on talk: standoff, wren_stall` in the character's file) plus B's dock as the "
     "browse, link and check tool. The agents' own notes say A and C combine directly, and B's "
     "dock and pickers serve both."),
]

cmp = json.load(open(os.path.join(R4, "compare", "summary.json"), encoding="utf-8"))
ideas = {slug: json.load(open(os.path.join(R4, slug, "summary.json"), encoding="utf-8"))
         for slug, _, _ in IDEAS}

STATUS = {"unchanged": "st-same", "changed": "st-chg", "new": "st-new", "removed": "st-rem"}

# ------------------------------------------------------------------ part 1
metrics = "".join(f'<tr><td>{md_inline(m["what"])}</td><td>{md_inline(m["cards"])}</td>'
                  f'<td>{md_inline(m["plus"])}</td></tr>' for m in cmp["metrics"])
topics = []
for r in cmp["rows"]:
    st = STATUS.get(r["status"], "st-chg")
    topics.append(f"""
<article class="topic">
  <header><h3>{md_inline(r['topic'])}</h3><span class="st {st}">{esc(r['status'])}</span></header>
  <div class="two">
    <div><div class="sub">cards.md</div><p>{md_inline(r['cards_rule'])}</p>
      {snippet(r.get('cards_example', ''))}</div>
    <div class="plus"><div class="sub">Screenplay+</div><p>{md_inline(r['plus_rule'])}</p>
      {snippet(r.get('plus_example', ''))}</div>
  </div>
  <p class="up"><span>+</span>{md_inline(r['gain'])}</p>
  <p class="down"><span>−</span>{md_inline(r['cost'])}</p>
</article>""")

cards_dir = os.path.join(R4, "compare", "cards")
plus_story = os.path.join(PLUS, "showcase")
same = []
for label, cards_file, plus_files in [
        ("Harbour: Mara and Pip", "harbour.krt", ["harbour/mara.krt", "harbour/pip.krt"]),
        ("Market: the square and three merchants", "market.krt",
         ["market/square.krt", "market/wren.krt", "market/oskar.krt", "market/hilde.krt"])]:
    left = file_block(os.path.join(cards_dir, cards_file), "cards/" + cards_file, open_=True,
                      hide=False)
    right = "".join(file_block(os.path.join(plus_story, f), f, open_=(i == 0), hide=False)
                    for i, f in enumerate(plus_files))
    same.append(f'<h3 class="pair">{esc(label)}</h3><div class="grid2">'
                f'<div class="col c-cards"><h3>cards.md</h3>{left}</div>'
                f'<div class="col c-plus"><h3>Screenplay+</h3>{right}</div></div>')

# ------------------------------------------------------------------ part 2
over = []
for slug, letter, direction in IDEAS:
    j = ideas[slug]
    kws = " ".join(f"<code>{esc(k)}</code>" for k in j["keywords_added"]) or "none"
    over.append(f'<tr><td><a href="#i-{slug}"><b>{letter} · {esc(j["name"])}</b></a>'
                f'<span class="dir">{esc(direction)}</span></td>'
                f'<td>{md_inline(j["who_links"])}</td><td>{kws}<span class="meta">'
                f'{36 + len(j["keywords_added"])} in all</span></td>'
                f'<td>{len(j["goals_changes"])}</td>'
                f'<td><p class="up"><span>+</span>{md_inline(j["pros"][0])}</p>'
                f'<p class="down"><span>−</span>{md_inline(j["cons"][0])}</p></td></tr>')

idea_sections = []
for slug, letter, direction in IDEAS:
    j = ideas[slug]
    base = os.path.join(R4, slug)
    changes = "".join(f'<tr><td><b>{md_inline(c["change"])}</b></td><td>{snippet(c["example"])}'
                      f'</td><td>{md_inline(c["cost"])}</td></tr>' for c in j["krt_changes"])
    parts = "".join(f'<li><b>{md_inline(p["name"])}</b>: {md_inline(p["role"])}</li>'
                    for p in j["engine_parts"])
    safety = "".join(f'<tr><td>{md_inline(s["change"])}</td><td>{md_inline(s["detected"])}</td>'
                     f'<td>{md_inline(s["shown"])}</td></tr>' for s in j["safety"])
    goals = "".join(f'<li><b>{md_inline(g["section"])}</b> {md_inline(g["change"])}</li>'
                    for g in j["goals_changes"]) or "<li>none</li>"
    main = os.path.join(base, j["market_main"])
    files = [file_block(main, j["market_main"], open_=True, hide=False)]
    for dirpath, _, names in sorted(os.walk(base)):
        for name in sorted(names):
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, base)
            if path == main or not name.endswith(".krt"):
                continue
            files.append(file_block(path, rel, hide=False))
    godot = [engine_block(os.path.join(base, j["ui"]), j["ui"], open_=True),
             engine_block(os.path.join(base, j["tscn"]), j["tscn"])]
    for name in sorted(os.listdir(os.path.join(base, "godot"))):
        rel = "godot/" + name
        if rel not in (j["ui"], j["tscn"]):
            godot.append(engine_block(os.path.join(base, rel), rel))
    idea_sections.append(f"""
<section class="idea" id="i-{slug}">
  <h2>{letter} · {esc(j['name'])} <span class="dir">{esc(direction)}</span></h2>
  <p class="pitch">{md_inline(j['pitch'])}</p>
  <div class="who"><div class="sub">Who links</div><p>{md_inline(j['who_links'])}</p></div>
  <h3>Screenplay+ adjustments</h3>
  <div class="scroll"><table class="chg"><thead><tr><th>Change</th><th>Example</th>
    <th>Cost</th></tr></thead><tbody>{changes}</tbody></table></div>
  <div class="grid2 steps">
    <div class="box"><h3>Writer</h3><ol>{items(j['writer_steps'])}</ol></div>
    <div class="box"><h3>Level designer</h3><ol>{items(j['designer_steps'])}</ol></div>
  </div>
  <div class="grid2">
    <div class="box"><h3>Gains</h3><ul class="pros">{items(j['pros'])}</ul></div>
    <div class="box"><h3>Costs</h3><ul class="cons">{items(j['cons'])}</ul></div>
  </div>
  <p class="comb"><b>With the other ideas:</b> {md_inline(j['combines'])}</p>
  <details><summary>What breaks when something is renamed or deleted ({len(j['safety'])})</summary>
    <div class="scroll"><table class="safe"><thead><tr><th>Change</th><th>Detected</th>
    <th>Shown</th></tr></thead><tbody>{safety}</tbody></table></div></details>
  <details><summary>Engine parts ({len(j['engine_parts'])})</summary><ul>{parts}</ul></details>
  <details><summary>goals.md changes ({len(j['goals_changes'])})</summary><ul>{goals}</ul>
    </details>
  <details><summary>Unsure ({len(j['unsure'])})</summary><ul>{items(j['unsure'])}</ul></details>
  <div class="grid2 files">
    <div class="col c-plus"><h3>The market, adjusted</h3>{''.join(files)}</div>
    <div class="col c-godot"><h3>In Godot</h3>{''.join(godot)}</div>
  </div>
  <p class="path">Notes: design/explorations/round4/{esc(slug)}/NOTES.md</p>
</section>""")

# ------------------------------------------------------------------ style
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

title = "Round 4: Screenplay+ and Godot"
page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>{CSS}</style></head>
<body><main>
{"" if T3 else "<h1>" + title + "</h1>"}
<p class="lead">Two parts. First, today's card design (<code>design/cards.md</code>) against the
Screenplay+ draft, topic by topic, with the same story written in both. Second, three ideas
for linking characters' dialogs to nodes in a Godot game through a gdzig plugin, each with the
changes to Screenplay+ it needs. Each part was written by separate subagents from
<code>round4/BRIEF.md</code>. Nothing was run through a parser or built in Godot.</p>

<h2 class="part">Part 1 · cards.md against Screenplay+</h2>
<section><h2>Numbers</h2>
<p class="intro">The same three samples and the same showcase story in both designs. The
cards.md version of the showcase was written for this comparison; <code>// GAP:</code> marks
what cards.md can't express.</p>
<div class="scroll"><table><thead><tr><th>Measure</th><th>cards.md</th><th>Screenplay+</th>
</tr></thead><tbody>{metrics}</tbody></table></div></section>

<section><h2>Topic by topic</h2>
<p class="intro">Each card: both rules, a short example from the showcase, what a writer gains
with Screenplay+ (+) and what it costs (−).</p>
<div class="topics">{''.join(topics)}</div></section>

<section><h2>The same story in both</h2>
<p class="intro">Same lines, same behaviour as far as cards.md allows. cards.md has no folders,
so its version is two files that only run as one.</p>
{''.join(same)}</section>

<section><h2>What cards.md can't express, risks, migration</h2>
<div class="grid2">
  <div class="box"><h3>Gaps in the cards.md version ({len(cmp['gaps'])})</h3>
    <ul>{items(cmp['gaps'])}</ul></div>
  <div class="box"><h3>Risks of switching</h3><ul class="cons">{items(cmp['risks'])}</ul>
    <h3 style="margin-top:12px">Migration</h3><ul>{items(cmp['migration'])}</ul></div>
</div>
<p class="path">Full comparison: design/explorations/round4/compare/COMPARISON.md</p></section>

<h2 class="part">Part 2 · Linking dialogs to Godot nodes</h2>
<section><h2>Three ideas</h2>
<p class="intro">Every idea covers starting a conversation from a node, a spoken line reaching
the speaking node, options, engine calls, story state and saves, and what happens on a rename.
Keyword totals count from Screenplay+'s 36.</p>
<div class="scroll"><table class="over"><thead><tr><th>Idea</th><th>Who links, where</th>
<th>Keywords added</th><th>goals.md</th><th>Best and worst</th></tr></thead>
<tbody>{''.join(over)}</tbody></table></div></section>

<section><h2>Deciding between them</h2>
<div class="cards2">{boxes(DECISION)}</div>
<h3 style="margin-top:16px">Needed whichever idea wins</h3>
<div class="cards2">{boxes(SHARED_NEEDS)}</div></section>

{''.join(idea_sections)}
</main></body></html>
"""

with open(OUT, "w", encoding="utf-8") as f:
    f.write(page)
print(OUT, len(page))
