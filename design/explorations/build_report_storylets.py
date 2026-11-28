"""Build design/explorations/report-storylets.html: round 2, storylet variants D, E, F vs C.

Usage (from the repo root):
    python3 -I design/explorations/build_report_storylets.py "$PWD"
    python3 -I design/explorations/build_report_storylets.py "$PWD" --t3 out.html
"""
import html
import json
import os
import re
import sys

ROOT = sys.argv[1]
T3 = len(sys.argv) > 2 and sys.argv[2] == "--t3"
DESIGN = os.path.join(ROOT, "design")
EXPLORE = os.path.join(DESIGN, "explorations")
OUT = sys.argv[3] if T3 else os.path.join(EXPLORE, "report-storylets.html")

STORIES = [
    ("01_last_ferry", "01 · The Last Ferry", "Linear conversation: weave, glue, choices"),
    ("02_market_days", "02 · Market Days", "Numeric loop: state, functions, tunnels"),
    ("03_lighthouse_night", "03 · Lighthouse Night", "World simulation: lists, threads"),
]
# key, label, folder (None = ink original)
DESIGNS = [
    ("ink", "ink (original)", None),
    ("c", "C · Storylets (current)", "c-storylets"),
    ("d", "D · Plain words", "d-plain"),
    ("e", "E · Cards", "e-cards"),
    ("f", "F · Manuscript", "f-manuscript"),
]
NEW = [d for d in DESIGNS if d[0] in ("d", "e", "f")]
SHORTCOMINGS = [
    ("linear_boilerplate", "Linear boilerplate",
     "Linear stories need a Stage enum, `deck x when stage == .x` per scene and `stage = .x` per divert."),
    ("thinking_in_turns", "Thinking in turns",
     "Writers reason about beat phases, replaying beats, `once` beats and helper flags (02's `arrived`)."),
    ("echoed_choice_text", "Echoed choice text",
     "Spoken choices are written twice: prompt and first body line."),
    ("scene_parameters", "Scene parameters",
     "Knot parameters become deck vars plus a `meet` rule."),
    ("early_exit", "Early exit",
     "No early return; ink's `->-> x` becomes a value rule plus a branch in the caller."),
    ("global_order", "Global order",
     "Play and listing order come from priority and file order across the whole story."),
    ("inline_variation", "Inline variation",
     "Inline sequences and conditions are wordy and need quoted strings: `{shuffle: \"a\" else: \"b\"}`."),
    ("types_and_universes", "Types and universes",
     "Untyped values; `all(here)` takes the universe from a value."),
    ("reserved_words", "Reserved words",
     "Common words (`deck`, `end`, `once`, `seen`, `since`) are reserved."),
    ("code_feel", "Code feel",
     "Keyword-led code lines, `header:` … `end`, `else` separators, `ref` written twice, `+=`."),
    ("since_zero", "`since` is 0",
     "`since x` is 0 during the turn x played, so 02's \"losing patience\" line never shows."),
    ("beat_once_per_phase", "Beat once per phase",
     "A beat can play at most once between two picks."),
]


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def esc(text):
    return html.escape(text, quote=False)


def md_inline(text):
    parts = re.split(r"(`[^`]+`)", text)
    return "".join("<code>" + esc(p[1:-1]) + "</code>" if p.startswith("`") and p.endswith("`")
                   and len(p) > 1 else esc(p) for p in parts)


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


def split_comment(line):
    quoted = False
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        if not quoted and line.startswith("//", i):
            return line[:i], line[i:]
    return line, ""


def classify(design, line):
    s = line.lstrip()
    if s.startswith("//"):
        return "cm"
    if not s:
        return ""
    if design == "ink":
        if s.startswith("#"):
            return "tg"
        if s.startswith(("*", "+", "-")) and not s.startswith("->"):
            return "ch"
        if s.startswith("="):
            return "hd"
        if s.startswith(("~", "->", "<-", "{", "}", "VAR", "CONST", "LIST", "EXTERNAL")):
            return "cd"
        return "pr"
    if design == "c":
        if s.startswith(("|", "?")):
            return "pr"
        if s.startswith("#"):
            return "tg"
        if re.match(r"^(choice|ask)\b", s):
            return "ch"
        if re.match(r"^(deck|beat|rule|host)\b", s):
            return "hd"
        if s == "end" or s.startswith(("end ", "else")):
            return "cl"
        return "cd"
    if design == "d":
        if s.startswith("|"):
            return "pr"
        if s.startswith("?"):
            return "ch"
        if s.startswith("#"):
            return "tg"
        if re.match(r"^(scene|rule)\b", s):
            return "hd"
        if s == "end" or s.startswith(("end ", "otherwise")):
            return "cl"
        return "cd"
    if design == "e":
        if s.startswith("|"):
            return "pr"
        if s.startswith("#"):
            return "tg"
        if re.match(r"^(do|say)\b", s):
            return "ch"
        if re.match(r"^(area|card|formula|routine)\b", s):
            return "hd"
        if s == "end" or s.startswith(("end ", "else")):
            return "cl"
        return "cd"
    # f
    if s.startswith("|"):
        return "pr"
    if s.startswith("?"):
        return "ch"
    if s.startswith("^"):
        return "tg"
    if s.startswith("#"):
        return "hd"
    if s.startswith(("---", "===", "...")):
        return "cl"
    return "cd"


def render_code(design, text):
    rows = []
    for number, line in enumerate(text.rstrip("\n").split("\n"), 1):
        kind = classify(design, line)
        if kind == "pr":
            body = prose_html(line)
        elif kind in ("cd", "ch", "hd", "cl", "tg"):
            code, comment = split_comment(line)
            body = esc(code) + ('<span class="cm">' + esc(comment) + "</span>" if comment else "")
        else:
            body = esc(line)
        cls = f' class="{kind}"' if kind else ""
        rows.append(f'<span class="ln">{number}</span><span{cls}>{body}</span>')
    return "\n".join(rows)


def badge(key):
    return f'<span class="badge">{"ink" if key == "ink" else key.upper()}</span>'


summaries = {k: json.load(open(os.path.join(EXPLORE, f, "summary.json")))
             for k, _, f in DESIGNS if f}

sources, counts = {}, {}
for stem, _, _ in STORIES:
    for key, _, folder in DESIGNS:
        path = (os.path.join(DESIGN, stem + ".ink") if folder is None
                else os.path.join(EXPLORE, folder, stem + ".kr"))
        text = read(path)
        sources[(stem, key)] = text
        counts[(stem, key)] = text.rstrip("\n").count("\n") + 1

# ------------------------------------------------------------------ cards
cards = []
for key, title, folder in NEW:
    s = summaries[key]
    sig = "".join(f"<tr><td><code>{esc(x['sigil'])}</code></td><td>{md_inline(x['meaning'])}</td></tr>"
                  for x in s["line_sigils"])
    strengths = "".join(f"<li>{md_inline(x)}</li>" for x in s["strengths"])
    weaknesses = "".join(f"<li>{md_inline(x)}</li>" for x in s["weaknesses"])
    cards.append(f"""
<article class="card d-{key}">
  <header>{badge(key)}<h3>{esc(title.split(' · ')[1])}</h3></header>
  <p class="tagline">{md_inline(s['tagline'])}</p>
  <p class="pitch">“{md_inline(s['pitch'])}”</p>
  <dl><dt>Nesting</dt><dd>{md_inline(s['nesting'])}</dd>
      <dt>Proposed goals.md changes</dt><dd>{md_inline(s.get('goals_changes', 'none'))}</dd></dl>
  <details><summary>Line kinds ({len(s['line_sigils'])})</summary><table class="sig">{sig}</table></details>
  <details><summary>Strengths ({len(s['strengths'])})</summary><ul>{strengths}</ul></details>
  <details><summary>Weaknesses ({len(s['weaknesses'])})</summary><ul>{weaknesses}</ul></details>
  <p class="spec">Full spec: <code>design/explorations/{folder}/SPEC.md</code></p>
</article>""")

# ------------------------------------------------------------------ cheatsheets
sheets = []
for key, title, _ in NEW:
    rows = "".join(f"<tr><td><code>{esc(r['write'])}</code></td><td>{md_inline(r['means'])}</td></tr>"
                   for r in summaries[key]["cheatsheet"])
    sheets.append(f'<div class="sheet d-{key}"><h3>{badge(key)} {esc(title.split(" · ")[1])}</h3>'
                  f'<table class="cheat"><thead><tr><th>You write</th><th>It means</th></tr></thead>'
                  f'<tbody>{rows}</tbody></table></div>')

# ------------------------------------------------------------------ shortcomings matrix
srows = []
for key, label, problem in SHORTCOMINGS:
    cells = "".join(f'<td class="d-{k}">{md_inline(summaries[k]["addresses"].get(key, "—"))}</td>'
                    for k, _, _ in NEW)
    srows.append(f'<tr><th scope=row><b>{md_inline(label)}</b><span class="problem">{md_inline(problem)}</span></th>{cells}</tr>')

# ------------------------------------------------------------------ open questions
qrows = []
for field, label in (("namespaces", "Namespaces"), ("sigils", "Sigils"), ("features", "Features")):
    cells = "".join(f'<td class="d-{k}">{md_inline(summaries[k][field])}</td>' for k, _, f in DESIGNS if f)
    qrows.append(f"<tr><th scope=row>{label}</th>{cells}</tr>")

# ------------------------------------------------------------------ counts
crow = []
for stem, title, _ in STORIES:
    cells = "".join(f"<td>{counts[(stem, k)]}</td>" for k, _, _ in DESIGNS)
    crow.append(f"<tr><th scope=row>{esc(title)}</th>{cells}</tr>")
totals = "".join(f"<td><b>{sum(counts[(s, k)] for s, _, _ in STORIES)}</b></td>" for k, _, _ in DESIGNS)
crow.append(f"<tr><th scope=row>Total</th>{totals}</tr>")

# ------------------------------------------------------------------ story panels
tabs, panels = [], []
for index, (stem, title, sub) in enumerate(STORIES):
    tabs.append(f'<button role="tab" aria-selected="{"true" if index == 0 else "false"}" '
                f'data-story="{stem}">{esc(title)}<small>{esc(sub)}</small></button>')
    cols = []
    for key, label, folder in DESIGNS:
        path = (f"design/{stem}.ink" if folder is None
                else f"design/explorations/{folder}/{stem}.kr")
        cols.append(f"""
<section class="col d-{key}" data-design="{key}">
  <header>{badge(key)}<span class="label">{esc(label)}</span>
    <span class="meta">{counts[(stem, key)]} lines</span></header>
  <div class="path"><code>{esc(path)}</code></div>
  <pre><code>{render_code(key, sources[(stem, key)])}</code></pre>
</section>""")
    hidden = "" if index == 0 else " hidden"
    panels.append(f'<div class="panel" data-story="{stem}"{hidden}><div class="cols">{"".join(cols)}</div></div>')
toggles = "".join(f'<label class="tog d-{k}"><input type="checkbox" checked data-toggle="{k}"> {esc(l)}</label>'
                  for k, l, _ in DESIGNS)

LIGHT = """--bg:#f7f6f2; --panel:#ffffff; --ink:#1d1c1a; --muted:#6b6862; --line:#e3e0d8;
  --code-bg:#fbfaf7; --ln:#b3aea4;
  --c-ink:#6b6862; --c-c:#7a5cc2; --c-d:#b4541c; --c-e:#2a62b8; --c-f:#2f8a57;
  --pr:#1d1c1a; --lg:#8a3fb0; --cm:#9a958b; --tg:#a06a00; --ch:#b4351c; --hd:#2a62b8; --cl:#b3aea4; --cd:#3d5a73;
  --pr-bg:rgba(255,214,120,.16);"""
DARK = """--bg:#141413; --panel:#1c1c1a; --ink:#ecebe6; --muted:#a19d94; --line:#2f2e2a;
  --code-bg:#181817; --ln:#5b5852;
  --c-ink:#a19d94; --c-c:#a98ef0; --c-d:#f0884e; --c-e:#7aa7f0; --c-f:#6cc795;
  --pr:#ecebe6; --lg:#c992ea; --cm:#77736b; --tg:#e0b050; --ch:#f08a70; --hd:#7aa7f0; --cl:#5b5852; --cd:#9fb8cc;
  --pr-bg:rgba(255,214,120,.07);"""
T3_VARS = """--bg:transparent; --panel:var(--card); --ink:var(--foreground); --muted:var(--muted-foreground);
  --line:var(--border); --code-bg:var(--code-background); --ln:var(--muted-foreground);
  --c-ink:var(--muted-foreground); --c-c:var(--chart-5); --c-d:var(--chart-1); --c-e:var(--chart-2); --c-f:var(--chart-3);
  --pr:var(--foreground); --lg:var(--chart-5); --cm:var(--muted-foreground); --tg:var(--warning);
  --ch:var(--destructive); --hd:var(--info); --cl:var(--muted-foreground); --cd:var(--chart-4);
  --pr-bg:var(--secondary);"""

if T3:
    theme = ":root {" + T3_VARS + "}"
else:
    theme = (":root {" + LIGHT + "}\n@media (prefers-color-scheme: dark) { :root:not([data-theme=\"light\"]) {"
             + DARK + "} }\n:root[data-theme=\"dark\"] {" + DARK + "}")

radius = "var(--radius)" if T3 else "10px"
css = theme + """
* { box-sizing:border-box; }
body { margin:0; """ + ("" if T3 else "background:var(--bg); ") + """color:var(--ink);
  font:15px/1.5 ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; }
main { """ + ("padding:0 0 16px;" if T3 else "max-width:1800px; margin:0 auto; padding:28px 16px 64px;") + """ }
h1 { font-size:28px; margin:0 0 4px; } h2 { font-size:19px; margin:40px 0 12px; }
p.lede { color:var(--muted); max-width:900px; margin:0 0 8px; }
code { font-family:ui-monospace, "SF Mono", Menlo, Consolas, monospace; font-size:.92em; }
.badge { display:inline-block; min-width:28px; padding:1px 7px; border-radius:6px; font-weight:700;
  font-size:12px; text-align:center; color:#fff; background:var(--accent); }
.d-ink { --accent:var(--c-ink); } .d-c { --accent:var(--c-c); } .d-d { --accent:var(--c-d); }
.d-e { --accent:var(--c-e); } .d-f { --accent:var(--c-f); }
.cards, .sheets { display:grid; grid-template-columns:repeat(auto-fit, minmax(300px, 1fr)); gap:14px; }
.card, .sheet { background:var(--panel); border:1px solid var(--line); border-top:4px solid var(--accent);
  border-radius:RADIUS; padding:14px 16px; }
.card header { display:flex; gap:10px; align-items:center; } .card h3, .sheet h3 { margin:0; font-size:17px; }
.tagline { font-weight:600; margin:10px 0 6px; } .pitch { font-style:italic; color:var(--muted); margin:0 0 10px; }
dl { margin:0 0 8px; } dt { font-size:12px; text-transform:uppercase; letter-spacing:.05em; color:var(--muted); }
dd { margin:2px 0 8px; }
details { border-top:1px solid var(--line); padding:6px 0; }
summary { cursor:pointer; font-weight:600; font-size:14px; }
details ul { margin:6px 0 0; padding-left:18px; } details li { margin:3px 0; }
table.sig, table.cheat { border-collapse:collapse; margin-top:6px; font-size:13.5px; width:100%; }
table.sig td, table.cheat td, table.cheat th { border-top:1px solid var(--line); padding:4px 8px 4px 0;
  vertical-align:top; text-align:left; }
table.cheat th { font-size:12px; color:var(--muted); font-weight:600; border-top:0; }
table.cheat td:first-child { width:46%; }
table.cheat code { white-space:pre-wrap; word-break:break-word; }
.spec { color:var(--muted); font-size:13px; margin:8px 0 0; }
.tablewrap { overflow-x:auto; }
table.q { border-collapse:separate; border-spacing:0; width:100%; min-width:900px; background:var(--panel);
  border:1px solid var(--line); border-radius:RADIUS; overflow:hidden; font-size:14px; }
table.q th, table.q td { padding:9px 11px; vertical-align:top; border-top:1px solid var(--line); text-align:left; }
table.q thead th { border-top:0; font-size:13px; }
table.q tbody th { width:230px; font-weight:400; }
table.q tbody th b { display:block; font-size:14px; }
table.q .problem { display:block; color:var(--muted); font-size:12.5px; margin-top:2px; }
table.q td { border-left:3px solid var(--accent); }
table.counts { border-collapse:collapse; background:var(--panel); border:1px solid var(--line); }
table.counts th, table.counts td { padding:6px 14px; border-top:1px solid var(--line); text-align:right;
  font-variant-numeric:tabular-nums; }
table.counts th[scope=row] { text-align:left; font-weight:500; } table.counts thead th { border-top:0; }
.tabs { display:flex; gap:8px; flex-wrap:wrap; margin:6px 0 12px; }
.tabs button { font:inherit; color:var(--ink); background:var(--panel); border:1px solid var(--line);
  border-radius:9px; padding:8px 14px; cursor:pointer; text-align:left; }
.tabs button small { display:block; color:var(--muted); font-size:12px; }
.tabs button[aria-selected="true"] { border-color:var(--ink); box-shadow:inset 0 -3px 0 var(--ink); }
.toolbar { display:flex; gap:14px; flex-wrap:wrap; align-items:center; margin-bottom:10px; font-size:14px; }
.tog { display:inline-flex; gap:6px; align-items:center; cursor:pointer; } .tog input { accent-color:var(--accent); }
.legend { display:flex; gap:12px; flex-wrap:wrap; font-size:12.5px; color:var(--muted); margin-bottom:8px; }
.cols { display:grid; grid-auto-flow:column; grid-auto-columns:minmax(COLW, 1fr); gap:10px; overflow-x:auto; padding-bottom:6px; }
.col { background:var(--panel); border:1px solid var(--line); border-top:4px solid var(--accent);
  border-radius:RADIUS; min-width:0; display:flex; flex-direction:column; }
.col header { display:flex; gap:8px; align-items:center; padding:8px 10px 2px; }
.col .label { font-weight:650; } .col .meta { margin-left:auto; color:var(--muted); font-size:12.5px; }
.col .path { padding:0 10px 6px; color:var(--muted); font-size:12px; border-bottom:1px solid var(--line); }
.col pre { margin:0; padding:8px 0; overflow:auto; max-height:CODEH; background:var(--code-bg); font-size:CODEF; line-height:1.5; }
.col pre code { display:block; white-space:pre; font-size:inherit; }
.ln { display:inline-block; width:3.2em; padding-right:.8em; text-align:right; color:var(--ln); user-select:none; }
.pr { color:var(--pr); background:var(--pr-bg); } .lg { color:var(--lg); } .cm { color:var(--cm); font-style:italic; }
.tg { color:var(--tg); } .ch { color:var(--ch); font-weight:600; } .hd { color:var(--hd); font-weight:700; }
.cl { color:var(--cl); } .cd { color:var(--cd); }
.col[hidden] { display:none; }
footer { margin-top:36px; color:var(--muted); font-size:13px; }
"""
css = (css.replace("RADIUS", radius)
       .replace("COLW", "340px" if T3 else "420px")
       .replace("CODEH", "640px" if T3 else "78vh")
       .replace("CODEF", "11.5px" if T3 else "12.5px"))

newnames = ", ".join(t.split(" · ")[1] for _, t, _ in NEW)
page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Storylet variants</title>
<style>{css}</style></head>
<body><main>
{"" if T3 else "<h1>Storylet variants for writers</h1>"}
<p class="lede">Round 2 of the syntax explorations. Three designers reworked the chosen storylet design
(<b>C</b>, <code>design/explorations/c-storylets/DESIGN.md</code>) so that a non-technical writer can grasp it easily while it
stays structured: <b>D · Plain words</b>, <b>E · Cards</b> and <b>F · Manuscript</b>. Each had to address the
twelve known weaknesses of C and translate the three design samples, keeping their behaviour. None has a
compiler; all checked their work by hand.</p>

<h2>The three variants</h2>
<div class="cards">{''.join(cards)}</div>

<h2>What a writer has to learn</h2>
<p class="lede">Each designer's cheatsheet: meant to be enough to read sample 01.</p>
<div class="sheets">{''.join(sheets)}</div>

<h2>C's weaknesses, and how each variant answers them</h2>
<div class="tablewrap"><table class="q">
<thead><tr><th>Weakness of C</th>{''.join(f'<th class="d-{k}">{badge(k)} {esc(t.split(" · ")[1])}</th>' for k, t, _ in NEW)}</tr></thead>
<tbody>{''.join(srows)}</tbody></table></div>

<h2>Namespaces, sigils, features</h2>
<div class="tablewrap"><table class="q">
<thead><tr><th></th>{''.join(f'<th class="d-{k}">{badge(k)} {esc(t.split(" · ")[1])}</th>' for k, t, f in DESIGNS if f)}</tr></thead>
<tbody>{''.join(qrows)}</tbody></table></div>

<h2>Size</h2>
<p class="lede">Lines per file, comments included.</p>
<table class="counts"><thead><tr><th></th>{''.join(f'<th class="d-{k}">{badge(k)}</th>' for k, _, _ in DESIGNS)}</tr></thead>
<tbody>{''.join(crow)}</tbody></table>

<h2>The stories, side by side</h2>
<div class="tabs" role="tablist">{''.join(tabs)}</div>
<div class="toolbar">{toggles}</div>
<div class="legend"><span class="pr">prose</span><span class="lg">{{inline logic}}</span>
  <span class="ch">choices</span><span class="hd">headers</span><span class="cd">code</span>
  <span class="tg">tags</span><span class="cl">closers</span><span class="cm">comments</span>
  <span>· highlighting is approximate, by line kind</span></div>
{''.join(panels)}
<footer>Generated by <code>design/explorations/build_report_storylets.py</code> from
<code>design/explorations/{{c-storylets,d-plain,e-cards,f-manuscript}}/</code> and <code>design/*.ink</code>.</footer>
</main>
<script>
(function () {{
  var tabs = document.querySelectorAll('.tabs button'), panels = document.querySelectorAll('.panel');
  tabs.forEach(function (tab) {{ tab.addEventListener('click', function () {{
    tabs.forEach(function (t) {{ t.setAttribute('aria-selected', t === tab ? 'true' : 'false'); }});
    panels.forEach(function (p) {{ p.hidden = p.dataset.story !== tab.dataset.story; }});
  }}); }});
  document.querySelectorAll('[data-toggle]').forEach(function (box) {{ box.addEventListener('change', function () {{
    document.querySelectorAll('.col[data-design="' + box.dataset.toggle + '"]').forEach(function (c) {{ c.hidden = !box.checked; }});
  }}); }});
}})();
</script>
</body></html>
"""
with open(OUT, "w", encoding="utf-8") as f:
    f.write(page)
print(OUT, len(page))
