# Agents

Always commit in small increments, and keep going until the task is done. When in doubt,
ask questions, one at a time.

## Goals

[goals.md](goals.md) states kreate's design choices: line-independent modal lexing,
sigil-prefixed lines, explicit block nesting, and a backtrack-free LL(k) grammar with
k ≤ 3. When in doubt, follow Zig's design choices. Read it before any work on the
language, its syntax or its front end.

- Never modify goals.md without the maintainer's explicit confirmation. Propose the
  exact change first (what changes and why), wait for a yes, and only then edit it.
  This holds for every edit, small ones included, and approval of one change doesn't
  cover the next.
- If a task conflicts with goals.md, stop and ask; don't work around it.

## Issues

kreate tracks its own work with git issue (git-native-issuez): issues
live in the repository's `refs/issues/*`, not on a forge.

- Always use the git issue MCP server (`git issue mcp`, the `git-issue`
  tools) to read and write issues: `list_issues`, `search_issues` and
  `show_issue` before creating one, then `create_issue`, `edit_issue`,
  `comment_issue` and `set_issue_state`. Not the CLI, not a forge's issues.
- A feature is a parent issue with a sub-issue per step (`parent`), the
  order given by `blocked_by`. Plans go into the issues, not into files.
- Move an issue's `workflow` (backlog, ready, in-progress, review) as the
  work goes, and close it once its work is committed and verified. Commits
  name the issue they close by its short ID.
- Pass `expect_version` when editing an issue you read earlier, so a
  change made meanwhile isn't overwritten.
- The MCP server doesn't sync: `git issue sync origin` shares the issues,
  and only when asked, like a push.

The server is configured in `.mcp.json`. It needs `git-issue` on the PATH;
without the project config:

```sh
claude mcp add git-issue -- git-issue mcp
```

## Style

All code follows [TIGER_STYLE.md](TIGER_STYLE.md). Read it before writing
code. In short:

- Safety, then performance, then developer experience.
- Simple, explicit control flow; no recursion; put a limit on everything
  (loops, queues, sizes).
- Assert preconditions, postconditions and invariants: on average at least
  two assertions per function.
- Functions stay at or under 70 lines; lines at or under 100 columns.
- Handle every error; no warnings.
- Names say what things are, with units and qualifiers last
  (`latency_ms_max`); no abbreviations.
- Zig only: static allocation at startup, explicitly sized types (`u32`,
  not `usize`), `zig fmt`.
