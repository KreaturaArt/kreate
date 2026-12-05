"""Build report-drafts.html: the three whole-language drafts of round 3, side by side.

    python3 -I design/explorations/build_report_drafts.py "$PWD"
    python3 -I design/explorations/build_report_drafts.py "$PWD" --t3 out.html
"""

import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
T3 = len(sys.argv) > 2 and sys.argv[2] == "--t3"
EXPLORE = os.path.join(ROOT, "design", "explorations")
DRAFTS_DIR = os.path.join(EXPLORE, "round3-drafts")
ROUND = os.path.join(EXPLORE, "round3")
OUT = sys.argv[3] if T3 else os.path.join(EXPLORE, "report-drafts.html")

DRAFTS = ["lean", "screenplay", "explicit"]
PLUS = "screenplay-plus"
if os.path.isdir(os.path.join(DRAFTS_DIR, PLUS)):
    DRAFTS.append(PLUS)
HAS_PLUS = PLUS in DRAFTS
EFFECT = {"removed": "up", "reduced": "mid", "kept": "down"}
TOPICS = ["dialogs", "i18n", "decl-vs-effect", "counts-vs-qualities", "then-jump",
          "again-default", "reserved-words", "ago-semantics", "one-row-branches",
          "side-card-order", "inline-choices"]
SAMPLES = [("01_last_ferry", "01 · Last ferry"), ("02_market_days", "02 · Market days"),
           ("03_lighthouse_night", "03 · Lighthouse night")]

COMMON = [
    ("A conversation ends, the story goes on",
     "`finish` ends the run and the story waits with all its state; the game starts any area "
     "by its path. Every draft needs this for a game with many small dialogs."),
    ("Plurals by language rules",
     "`{plural coins: coin / coins}` picks by the language's plural categories, so German, "
     "Polish or Russian can add forms. All three add the keyword `plural`."),
    ("A card's history no longer looks like a quality",
     "The bare name as a count is gone everywhere: lean reads `booth.times`, screenplay reads "
     "`booth` as yes/no and `booth.times` as the count, explicit writes `@times(booth)`."),
    ("A card can't time itself",
     "Reading `x.ago` where it can't change (inside card `x`) is a compile error that names "
     "the fix. It costs no syntax."),
    ("Speaker, cue and note reach the translator",
     "Lean carries them as tags; screenplay and explicit as part of the line. Either way the "
     "translation file says who speaks, how, and what the writer wants the translator to know."),
    ("A story is many files",
     "Levels become namespaces: a folder per level in lean and screenplay, an imported file "
     "in explicit."),
]

SHARED = [
    ("Side-card text repeats on every pick",
     "Pip's \"fishing off the pier\" line prints again after every pick if it sits in his side "
     "card. All three drafts moved it to the greeting or guarded it with `ago == 0`. Side cards "
     "need text that prints once per visit, whichever draft is picked."),
    ("\"Once per conversation\" has no form",
     "Options are used up for good or come back (`again`). An option offered once per "
     "conversation needs an area flag plus `again` in every draft. A per-visit option kind "
     "would remove that, at one more word."),
    ("The 100-column limit splits sentences",
     "Each draft had to split long text lines with glue to stay within 100 columns, so the "
     "translator gets fragments instead of whole sentences. Exempting text lines from the "
     "limit, or a continuation line, would keep sentences whole."),
    ("Where a side option lands in the menu",
     "Lean (side parts after) and explicit (area header list) both put \"Wave at Pip\" after "
     "\"Leave\", and both change 03's menu order against ink. Only screenplay's `with` line "
     "places it where the writer wants."),
    ("A gap in cards.md's step rule",
     "Lean found that cards.md §8.2 rule 4 (\"a card plays at most once per step\") can leave "
     "the showcase with nothing to play after a `then`. Lean pins it to count from the last "
     "pick; any draft that keeps `then` needs the same fix."),
    ("Timing counts more picks than a writer expects",
     "\"More than 2 picks in this conversation\" counts the nested answer and the Leave pick "
     "itself in all three drafts. A writer setting such a threshold has to know that."),
]

COUPLED = [
    "**Card kinds and jumps:** again-default E and F remove `arrival`, and then-jump C removes "
    "`followup`. Explicit combines F with C, so it has neither.",
    "**`with` lines and shape:** with side-card C, a card holding only a `with` line waits for "
    "a pick, so under again-default E it counts as a card with options and comes back.",
    "**Counts C and areas:** if a bare name means yes/no (counts C), an area's bare name "
    "can't also be its visit count (ago B). Screenplay writes `talk_mara.times`.",
    "**i18n and on-screen names:** \"visible text only in text lines\" needs the names a "
    "character shows on screen to be text lines: a `character` declaration (screenplay, "
    "explicit) or a translated tag (lean).",
    "**Brace chains and goals.md:** inline-choices 5 removes the `/` exception that goals "
    "§2.6 gained last round. It is the only option that takes back an accepted change.",
]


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


drafts = {d: json.load(open(os.path.join(DRAFTS_DIR, d, "summary.json"), encoding="utf-8"))
          for d in DRAFTS}
topics = {t: json.load(open(os.path.join(ROUND, t, "summary.json"), encoding="utf-8"))
          for t in TOPICS}
for d, s in drafts.items():
    assert [c["topic"] for c in s["choices"]] == TOPICS, d

base_total = sum(code_lines(os.path.join(EXPLORE, "e-cards", f + ".kr")) for f, _ in SAMPLES)

# ------------------------------------------------------------------ draft cards
cards = []
for d in DRAFTS:
    s = drafts[d]
    k = s["keywords"]
    added = " ".join(f"<code>{esc(w)}</code>" for w in k["added"]) or "none"
    removed = " ".join(f"<code>{esc(w)}</code>" for w in k["removed"]) or "none"
    total = sum(code_lines(os.path.join(DRAFTS_DIR, d, f + ".krt")) for f, _ in SAMPLES)
    show = code_lines(os.path.join(DRAFTS_DIR, d, s["showcase_main"]))
    cards.append(f"""
<article class="draft d-{d}">
  <h3>{esc(s['name'])}</h3>
  <p class="focus">{md_inline(s['focus'])}</p>
  <p>{md_inline(s['pitch'])}</p>
  <dl class="stats">
    <div><dt>Keywords</dt><dd>{k['count']} <span class="meta">cards.md: 31</span></dd></div>
    <div><dt>goals.md changes</dt><dd>{len(s['goals_changes'])}</dd></div>
    <div><dt>Showcase</dt><dd>{show} <span class="meta">code lines</span></dd></div>
    <div><dt>Samples</dt><dd>{total} <span class="meta">cards.md: {base_total}</span></dd></div>
  </dl>
  <p class="kw"><b>Adds</b> {added}<br><b>Removes</b> {removed}</p>
  <div class="sub">Gains</div><ul class="pros">{items(s['pros'])}</ul>
  <div class="sub">Costs</div><ul class="cons">{items(s['cons'])}</ul>
</article>""")

# ------------------------------------------------------------------ showcase
scene, translation = [], []
for d in DRAFTS:
    s = drafts[d]
    folder = os.path.join(DRAFTS_DIR, d, "showcase")
    main = os.path.join(DRAFTS_DIR, d, s["showcase_main"])
    trans = os.path.join(DRAFTS_DIR, d, s["showcase_translation"])
    others, extra = [], []
    for dirpath, _, names in sorted(os.walk(folder)):
        for name in sorted(names):
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, folder)
            if path in (main, trans) or "market" in rel.split(os.sep):
                continue
            target = others if name.endswith(".krt") and ".de." not in name else extra
            target.append(file_block(path, rel))
    scene.append(f"""
<div class="col d-{d}"><h3>{esc(s['name'])}</h3>
  {file_block(main, os.path.relpath(main, folder), open_=True)}
  {''.join(others)}
</div>""")
    translation.append(f"""
<div class="col d-{d}"><h3>{esc(s['name'])}</h3>
  <p class="small">{md_inline(s['choices'][1]['how'])}</p>
  {file_block(trans, os.path.relpath(trans, folder), open_=True, hide=False)}
  {''.join(extra)}
</div>""")

# ------------------------------------------------------------------ screenplay+
revisions_html, market_html = "", ""
if HAS_PLUS:
    s = drafts[PLUS]
    rev_rows = "".join(
        f'<tr><td>{md_inline(r["downside"])}</td><td>{md_inline(r["fix"])}</td>'
        f'<td>{md_inline(r["cost"])}</td><td><span class="eff {EFFECT.get(r["effect"], "mid")}">'
        f'{esc(r["effect"])}</span></td></tr>' for r in s.get("revisions", []))
    revisions_html = f"""
<section><h2>Screenplay+: what changed from screenplay</h2>
<p class="intro">The revision of the screenplay draft. Each row is one of screenplay's costs,
the fix, what the fix costs, and whether the cost is now removed, reduced or kept.</p>
<div class="scroll"><table class="rev"><thead><tr><th>Screenplay's cost</th><th>Fix</th>
<th>Cost of the fix</th><th>Effect</th></tr></thead><tbody>{rev_rows}</tbody></table></div>
</section>"""
    main = os.path.join(DRAFTS_DIR, PLUS, s["market_main"])
    trans = os.path.join(DRAFTS_DIR, PLUS, s["market_translation"])
    folder, trans_folder = os.path.dirname(main), os.path.dirname(trans)
    code, german = [], []
    for name in sorted(os.listdir(folder)):
        path = os.path.join(folder, name)
        if path != main and name.endswith(".krt"):
            code.append(file_block(path, name, hide=False))
    for name in sorted(os.listdir(trans_folder)):
        path = os.path.join(trans_folder, name)
        if path != trans:
            german.append(file_block(path, name, hide=False))
    total = sum(code_lines(os.path.join(folder, n)) for n in os.listdir(folder)
                if n.endswith(".krt"))
    market_html = f"""
<section><h2>A multi-character scene: the market</h2>
<p class="intro">Screenplay+ only. A level folder with a square and three merchants (Wren,
Oskar, Old Hilde), each in their own file. It has an argument across the aisle, state shared
between characters, a group decision, haggling, and Pip joining from the harbour level
(his market lines live in <code>harbour/pip.krt</code>).
{total} code lines in the script files.</p>
<div class="grid2 d-{PLUS}"><div class="col d-{PLUS}"><h3>Script</h3>
{file_block(main, os.path.relpath(main, folder), open_=True, hide=False)}{''.join(code)}</div>
<div class="col d-{PLUS}"><h3>German preview</h3>
<p class="small">Read-only; the translator's file is the PO catalog shown in the translation
section, which holds the market lines too.</p>
{file_block(trans, os.path.relpath(trans, folder), open_=True, hide=False)}{''.join(german)}
</div></div></section>"""

# ------------------------------------------------------------------ matrix
rows = []
for t in TOPICS:
    cells = []
    for d in DRAFTS:
        c = next(c for c in drafts[d]["choices"] if c["topic"] == t)
        cells.append(f"""<td class="d-{d}"><div class="opt">{md_inline(c['option'])}</div>
<p>{md_inline(c['how'])}</p>
<p class="up"><span>+</span>{md_inline(c['upside'])}</p>
<p class="down"><span>−</span>{md_inline(c['downside'])}</p></td>""")
    rows.append(f'<tr><th scope="row"><div class="tt">{md_inline(topics[t]["title"])}</div>'
                f'<code class="slug">round3/{esc(t)}</code></th>{"".join(cells)}</tr>')
heads = "".join(f'<th class="d-{d}">{esc(drafts[d]["name"])}</th>' for d in DRAFTS)

# ------------------------------------------------------------------ goals, deviations
goals_cols, notes_cols = [], []
for d in DRAFTS:
    s = drafts[d]
    g = "".join(f"<li><b>{md_inline(x['section'])}</b> {md_inline(x['change'])}</li>"
                for x in s["goals_changes"]) or "<li>none</li>"
    goals_cols.append(f'<div class="col d-{d}"><h3>{esc(s["name"])} '
                      f'<span class="meta">{len(s["goals_changes"])}</span></h3><ul>{g}</ul></div>')
    notes_cols.append(f"""<div class="col d-{d}"><h3>{esc(s['name'])}</h3>
<div class="sub">Deviations from the brief</div><ul>{items(s['deviations'])}</ul>
<div class="sub">Unsure</div><ul>{items(s['unsure'])}</ul></div>""")

# ------------------------------------------------------------------ samples
samples = []
for f, label in SAMPLES:
    blocks = [file_block(os.path.join(ROOT, "design", f + ".ink"), f"ink original · {f}.ink",
                         hide=False),
              file_block(os.path.join(EXPLORE, "e-cards", f + ".kr"),
                         f"cards.md today · e-cards/{f}.kr")]
    for d in DRAFTS:
        blocks.append(file_block(os.path.join(DRAFTS_DIR, d, f + ".krt"),
                                 f"{drafts[d]['name']} · {d}/{f}.krt"))
    samples.append(f'<div class="sample"><h3>{esc(label)}</h3>{"".join(blocks)}</div>')

# ------------------------------------------------------------------ style
LIGHT = """--bg:#f7f6f2; --panel:#ffffff; --ink:#1d1c1a; --muted:#6b6862; --line:#e3e0d8;
  --code-bg:#fbfaf7; --ln:#b3aea4; --up:#2f8a57; --down:#b4351c; --accent:#2a62b8;
  --pr:#1d1c1a; --lg:#8a3fb0; --cm:#9a958b; --tg:#a06a00; --ch:#b4351c; --hd:#2a62b8;
  --cl:#8f8a80; --cd:#3d5a73; --nt:#2f8a57;
  --lean:#3d7a9c; --screenplay:#a8572c; --explicit:#6b4fa8; --plus:#2f8a57; --mid:#a06a00;"""
DARK = """--bg:#141413; --panel:#1c1c1a; --ink:#ecebe6; --muted:#a19d94; --line:#2f2e2a;
  --code-bg:#181817; --ln:#5b5852; --up:#6cc795; --down:#f08a70; --accent:#7aa7f0;
  --pr:#ecebe6; --lg:#c992ea; --cm:#77736b; --tg:#e0b050; --ch:#f08a70; --hd:#7aa7f0;
  --cl:#8a867d; --cd:#9fb8cc; --nt:#6cc795;
  --lean:#7ab8d9; --screenplay:#e39a6e; --explicit:#a990e0; --plus:#6cc795; --mid:#e0b050;"""
T3_VARS = """--bg:transparent; --panel:var(--card); --ink:var(--foreground);
  --muted:var(--muted-foreground); --line:var(--border); --code-bg:var(--code-background);
  --ln:var(--muted-foreground); --up:var(--success); --down:var(--destructive);
  --accent:var(--info); --pr:var(--foreground); --lg:var(--chart-5);
  --cm:var(--muted-foreground); --tg:var(--warning); --ch:var(--destructive); --hd:var(--info);
  --cl:var(--muted-foreground); --cd:var(--chart-4); --nt:var(--success);
  --lean:var(--chart-1); --screenplay:var(--chart-2); --explicit:var(--chart-3);
  --plus:var(--chart-4); --mid:var(--warning);"""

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
              "max-width:1600px; margin:0 auto; padding:28px 16px 64px;") + """ }
h1 { font-size:24px; margin:0 0 6px; } h2 { font-size:19px; margin:0 0 6px; }
h3 { font-size:15px; margin:0 0 6px; }
code { font:12.5px/1.45 ui-monospace, SFMono-Regular, Menlo, monospace; }
p code, li code, td code, dd code, h2 code { background:var(--code-bg);
  border:1px solid var(--line); border-radius:4px; padding:0 3px; }
.lead { color:var(--muted); max-width:920px; }
.steps { max-width:920px; padding-left:20px; } .steps li { margin:4px 0; }
section { border-top:2px solid var(--line); margin-top:30px; padding-top:16px; }
section > p.intro { max-width:920px; color:var(--muted); margin:0 0 12px; }
.d-lean { --tone:var(--lean); } .d-screenplay { --tone:var(--screenplay); }
.d-explicit { --tone:var(--explicit); } .d-screenplay-plus { --tone:var(--plus); }
.grid3 { display:grid; grid-template-columns:repeat(NCOLS, minmax(0, 1fr)); gap:12px; }
.grid2 { display:grid; grid-template-columns:repeat(2, minmax(0, 1fr)); gap:12px; }
@media (max-width:1300px) { .grid3 { grid-template-columns:repeat(2, minmax(0, 1fr)); } }
@media (max-width:900px) { .grid3, .grid2 { grid-template-columns:1fr; } }
.eff { font-size:11px; font-weight:700; text-transform:uppercase; letter-spacing:.05em; }
.eff.up { color:var(--up); } .eff.mid { color:var(--mid); } .eff.down { color:var(--down); }
table.rev { min-width:0; } table.rev td { width:auto; }
.draft, .col, .box { background:var(--panel); border:1px solid var(--line);
  border-radius:RADIUS; padding:12px 14px; min-width:0; }
.draft, .col { border-top:4px solid var(--tone); }
.col h3, .draft h3 { color:var(--tone); }
.draft h3 { font-size:18px; }
.focus { font-weight:600; margin:0 0 6px; }
.stats { display:grid; grid-template-columns:repeat(4, minmax(0, 1fr)); gap:6px; margin:10px 0; }
.stats div { background:var(--code-bg); border:1px solid var(--line); border-radius:6px;
  padding:6px 8px; }
.stats dt { font-size:11px; color:var(--muted); text-transform:uppercase; letter-spacing:.04em; }
.stats dd { margin:0; font-size:18px; font-weight:700; }
.stats .meta { display:block; font-size:11px; font-weight:400; margin:0; }
.kw { font-size:13px; }
.sub { font-size:11px; color:var(--muted); text-transform:uppercase; letter-spacing:.05em;
  font-weight:600; margin-top:10px; }
ul { padding-left:18px; margin:4px 0; } li { margin:4px 0; }
.pros li::marker { color:var(--up); } .cons li::marker { color:var(--down); }
.small { font-size:13px; color:var(--muted); }
.toggle { display:inline-flex; gap:8px; align-items:center; margin:0 0 10px; font-size:13px;
  cursor:pointer; }
#hidecm:checked ~ .grid3 .hide .r.c { display:none; }
.legend { font-size:12.5px; color:var(--muted); margin:0 0 10px; }
.legend span { margin-right:12px; }
.scroll { overflow-x:auto; border:1px solid var(--line); border-radius:RADIUS;
  background:var(--panel); }
table { border-collapse:collapse; width:100%; min-width:900px; }
th, td { text-align:left; vertical-align:top; padding:9px 10px;
  border-bottom:1px solid var(--line); }
thead th { font-size:13px; color:var(--tone, var(--muted)); border-bottom:2px solid
  var(--tone, var(--line)); }
tbody th { width:14%; font-weight:600; }
td { width:TDW; font-size:13px; }
td p { margin:4px 0; }
td .opt { font-weight:700; color:var(--tone); }
.up span, .down span { display:inline-block; width:1.2em; font-weight:700; }
.up span { color:var(--up); } .down span { color:var(--down); }
.slug { display:block; margin-top:4px; font-size:11px; color:var(--muted); }
.tt { font-size:13.5px; }
.cards2 { display:grid; grid-template-columns:repeat(auto-fill, minmax(min(100%, 420px), 1fr));
  gap:12px; }
.cards2 .box h3 { font-size:14px; } .cards2 .box p { margin:4px 0 0; font-size:13.5px; }
pre { margin:6px 0; background:var(--code-bg); border:1px solid var(--line); border-radius:6px;
  padding:8px 10px; overflow:auto; max-height:CODEH; }
pre code { display:block; white-space:pre; font-size:11.5px; }
.r { display:block; min-height:1.45em; }
.ln { display:inline-block; width:3ch; margin-right:10px; text-align:right; color:var(--ln);
  user-select:none; }
.pr { color:var(--pr); } .lg { color:var(--lg); } .cm { color:var(--cm); font-style:italic; }
.tg { color:var(--tg); } .ch { color:var(--ch); } .hd { color:var(--hd); font-weight:600; }
.cl { color:var(--cl); } .cd { color:var(--cd); } .nt { color:var(--nt); font-style:italic; }
details { margin:8px 0; } summary { cursor:pointer; color:var(--accent); font-weight:600; }
details.file summary { font-weight:400; color:var(--ink); }
.meta { color:var(--muted); font-size:12px; margin-left:8px; }
.path { color:var(--muted); font-size:11.5px; margin:2px 0 0; word-break:break-all; }
.sample { margin:14px 0; }
@media (max-width:640px) { .stats { grid-template-columns:repeat(2, minmax(0, 1fr)); } }
""".replace("RADIUS", radius).replace("NCOLS", str(len(DRAFTS)))
CSS = CSS.replace("TDW", "21%" if HAS_PLUS else "28.6%").replace("CODEH", "640px" if T3 else "80vh")

common = "".join(f'<div class="box"><h3>{md_inline(t)}</h3><p>{md_inline(b)}</p></div>'
                 for t, b in COMMON)
shared = "".join(f'<div class="box"><h3>{md_inline(t)}</h3><p>{md_inline(b)}</p></div>'
                 for t, b in SHARED)

PLUS_LEAD = (" <b>Screenplay+</b> is the screenplay draft revised to reduce its costs "
             "(<code>round3-drafts/BRIEF-screenplay-plus.md</code>), with a new market "
             "example of a scene with several characters.") if HAS_PLUS else ""

page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{"Card drafts" if HAS_PLUS else "Three card drafts"}</title>
<style>{CSS}</style></head>
<body><main>
{"" if T3 else "<h1>" + ("Card drafts" if HAS_PLUS else "Three card drafts") + "</h1>"}
<p class="lead">Round 3 produced eleven separate recommendations. Here they are combined into
three whole drafts of the card language, each built around one focus, so the gains and costs
of every option show inside a consistent language. Each draft was written by a separate
subagent from the same <code>round3-drafts/BRIEF.md</code>. All three translate the same
showcase scene and the three samples. Nothing was run through a parser.{PLUS_LEAD}</p>
<ol class="steps">
  <li>Read <b>the same scene in each draft</b>: same lines, same behaviour, only the form
    differs.</li>
  <li>Check what <b>a translation office receives</b> from each.</li>
  <li>Use <b>one choice per topic</b>: every row is a decision, and a row's three cells are
    its alternatives. Rows can be mixed, apart from the couplings listed under the table.</li>
  <li>The common ground at the end needs no choice. The shared problems need an answer
    whichever draft wins.</li>
</ol>

<section><h2>The drafts</h2>
<div class="grid3">{''.join(cards)}</div></section>
{revisions_html}

<section><h2>The same scene in each draft</h2>
<p class="intro">Mara, the ferry captain, many short conversations; Pip joins from the second
one on. The brief has the full scene. "Code lines" don't count comments or blank lines.</p>
<input type="checkbox" id="hidecm" checked>
<label class="toggle" for="hidecm">Hide comment lines</label>
<div class="grid3">{''.join(scene)}</div></section>
{market_html}

<section><h2>What a translation office receives</h2>
<p class="intro">The German translation of the same scene, in each draft's format.</p>
<div class="grid3">{''.join(translation)}</div></section>

<section><h2>One choice per topic</h2>
<p class="intro">Each cell: the option the draft takes, what it looks like there, and its gain
(+) and cost (−) <i>in that draft</i>. The round-3 folder holds every option's full rules.</p>
<div class="scroll"><table><thead><tr><th>Topic</th>{heads}</tr></thead>
<tbody>{''.join(rows)}</tbody></table></div>
<div class="box" style="margin-top:12px"><h3>Rows that can't be picked independently</h3>
<ul>{items(COUPLED)}</ul></div></section>

<section><h2>Common ground</h2>
<p class="intro">All three drafts do these, each in its own form, so they can be decided
without picking a draft.</p>
<div class="cards2">{common}</div></section>

<section><h2>Problems every draft ran into</h2>
<p class="intro">Found while writing the drafts. None of the options solves them, so each needs
an answer whichever draft wins.</p>
<div class="cards2">{shared}</div></section>

<section><h2>goals.md changes each draft needs</h2>
<p class="intro">None of them is applied; each needs a yes first.</p>
<div class="grid3">{''.join(goals_cols)}</div></section>

<section><h2>Deviations and doubts</h2>
<p class="intro">Where a draft departed from its assigned option, and what its author was
unsure of. One change made afterwards: explicit first offered "Ask about the ferry" once
per story; it is now once per conversation, like the other two drafts.</p>
<details><summary>Show</summary><div class="grid3">{''.join(notes_cols)}</div></details></section>

<section><h2>The samples</h2>
<p class="intro">The ink original, today's card translation and the three drafts. Comment
lines are shown here. Code lines for the three samples together: cards.md today {base_total};
the drafts in their cards above.</p>
{''.join(samples)}</section>
</main></body></html>
"""

with open(OUT, "w", encoding="utf-8") as f:
    f.write(page)
print(OUT, len(page))
