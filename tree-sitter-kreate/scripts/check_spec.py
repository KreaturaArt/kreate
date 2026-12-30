"""Checks that the grammar and design/spec.md agree.

1. The keywords of grammar.js equal spec §2.5 (the table) and §14.1 (the KEYWORD rule).
2. Every ```krt block of the spec parses without ERROR, MISSING or unclosed nodes.
   ```krt fragment blocks (a cue without its area, rows, `...`) are not parsed.
3. Those blocks are formatted, as `kreate fmt --check --stdin` says (spec §2.7). A block that
   shows another layout on purpose is ```krt not-formatted, and neither check reads it. This
   needs ../kreate built (`zig build` there). Without it the check is skipped, and said so;
   on CI, where nobody reads that, it fails.

Run from tree-sitter-kreate/: `python3 scripts/check_spec.py`. Exits 1 on any mismatch.
"""

import os
import pathlib
import re
import subprocess
import sys
import tempfile

GRAMMAR = pathlib.Path("grammar.js")
SPEC = pathlib.Path("../design/spec.md")
KREATE = pathlib.Path("../kreate/zig-out/bin/kreate")
KEYWORD_COUNT = 31
BLOCKS_MAX = 256


def grammar_keywords() -> set[str]:
    source = GRAMMAR.read_text()
    match = re.search(r"const KEYWORDS = \[(.*?)\];", source, re.S)
    assert match, "grammar.js: no KEYWORDS array"
    body = re.sub(r"//[^\n]*", "", match.group(1))
    return set(re.findall(r'"([a-z]+)"', body))


def section(spec: str, heading: str) -> str:
    start = spec.index(heading)
    end = spec.find("\n### ", start + len(heading))
    return spec[start:] if end < 0 else spec[start:end]


def spec_table_keywords(spec: str) -> set[str]:
    words = set()
    for line in section(spec, "### 2.5 Keywords").splitlines():
        if line.startswith("| ") and "`" in line:
            words.update(re.findall(r"`([a-z]+)`", line.split("|")[2]))
    return words


def spec_rule_keywords(spec: str) -> set[str]:
    match = re.search(r"KEYWORD  = (.*?) \.\n", section(spec, "### 14.1 Tokens"), re.S)
    assert match, "spec §14.1: no KEYWORD rule"
    return set(re.findall(r'"([a-z]+)"', match.group(1)))


def check_keywords(spec: str) -> list[str]:
    sources = {
        "grammar.js": grammar_keywords(),
        "spec §2.5": spec_table_keywords(spec),
        "spec §14.1": spec_rule_keywords(spec),
    }
    errors = []
    for name, words in sources.items():
        if len(words) != KEYWORD_COUNT:
            errors.append(f"{name}: {len(words)} keywords, expected {KEYWORD_COUNT}")
    reference = sources["grammar.js"]
    for name, words in sources.items():
        if words != reference:
            missing = sorted(reference - words)
            extra = sorted(words - reference)
            errors.append(f"{name} differs from grammar.js: missing {missing}, extra {extra}")
    return errors


def krt_blocks(spec: str) -> list[tuple[int, str]]:
    """Returns (line number, body) of every ```krt block, fragments excluded."""
    blocks = []
    lines = spec.split("\n")
    index = 0
    while index < len(lines):
        if lines[index].strip() == "```krt":
            end = index + 1
            while lines[end].strip() != "```":
                end += 1
            # A block in a list is indented as its fence is.
            margin = lines[index].removesuffix("```krt")
            body = "\n".join(line.removeprefix(margin) for line in lines[index + 1 : end])
            blocks.append((index + 1, body + "\n"))
            index = end
        index += 1
    assert len(blocks) <= BLOCKS_MAX
    return blocks


def check_blocks(spec: str) -> list[str]:
    errors = []
    blocks = krt_blocks(spec)
    if not blocks:
        errors.append("spec: no ```krt blocks")
    with tempfile.TemporaryDirectory() as directory:
        for line, body in blocks:
            path = pathlib.Path(directory) / f"block_{line}.krt"
            path.write_text(body)
            result = subprocess.run(
                ["tree-sitter", "parse", str(path)], capture_output=True, text=True
            )
            tree = result.stdout
            if not tree.startswith("(source_file"):
                errors.append(f"spec.md:{line}: no tree ({result.stderr.strip()[:200]})")
            elif re.search(r"ERROR|MISSING|unclosed_", tree):
                errors.append(f"spec.md:{line}: the ```krt block doesn't parse")
    return errors


def check_formats(spec: str) -> list[str]:
    errors = []
    for line, body in krt_blocks(spec):
        result = subprocess.run(
            [str(KREATE), "fmt", "--check", "--stdin"], input=body, capture_output=True, text=True
        )
        if result.returncode != 0:
            reason = result.stderr.strip()[:200] or "`kreate fmt` would change it"
            errors.append(f"spec.md:{line}: the ```krt block isn't formatted ({reason})")
    return errors


def main() -> int:
    spec = SPEC.read_text()
    errors = check_keywords(spec) + check_blocks(spec)
    has_kreate = KREATE.exists()
    if has_kreate:
        errors += check_formats(spec)
    elif os.environ.get("CI"):
        errors.append(f"{KREATE} isn't built, to check that the krt blocks are formatted")
    else:
        print(f"skipped: whether the krt blocks are formatted, as {KREATE} isn't built")
    for error in errors:
        print(f"error: {error}")
    if not errors:
        parsed = "parse and are formatted" if has_kreate else "parse"
        print(f"ok: {KEYWORD_COUNT} keywords agree; {len(krt_blocks(spec))} krt blocks {parsed}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
