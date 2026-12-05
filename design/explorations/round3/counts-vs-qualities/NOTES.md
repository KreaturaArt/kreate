# Counts read like qualities (cards.md §15.2)

Round 3 exploration, 2026-11-28. Scope: how a card's or option's history (how often it played,
how long ago) is written and read. Nothing here is decided; the proposed edits to cards.md and
goals.md are at the end and need the maintainer's yes.

Files:

- [d_history_members.krt](d_history_members.krt): option D (recommended), every history read of
  the three samples;
- [c_yes_no_names.krt](c_yes_no_names.krt), [e_zig_builtins.krt](e_zig_builtins.krt),
  [f_explicit_qualities.krt](f_explicit_qualities.krt): options C, E and F on the same excerpts;
- [summary.json](summary.json): the summary for the report.

## 1. Problem

In cards.md (§3.2, §6.5) a card's or option's name, read as a value, is its **count**: how
often it has played, the play in progress included. `x.ago` is the number of picks since it
last played. So `booth > 1` and `coins > 1` have the same form, and only the declaration tells
a reader that `booth` is a card the story counts by itself, not a number someone sets.

Parsing doesn't care (both are value reads), and the editor can colour them. But scripts are
also read where there is no editor: in diffs, in review, on paper, pasted into a chat. And the
form problem hides three smaller ones.

### 1.1 Every history read in the samples

| # | Sample | Expression | What the writer means | Self or other |
|---|---|---|---|---|
| 1 | 01:34 | `booth > 1` | "still": the second visit or later | self (in `booth`) |
| 2 | 01:37 | `booth > 1` | the same crossword as last time | self (option of `booth`) |
| 3 | 01:45 | `pier.gulls > 0` | the reader has watched the gulls | other |
| 4 | 01:65 | `look < 4` | fewer than four looks around, this one included | self (option of `look`) |
| 5 | 01:93 | `harbour.wander > 0` | the reader went for a walk | other |
| 6 | 01:125 | `harbour.wander > 0` | same | other |
| 7 | 01:126 | `pier.gulls > 0` | same as 3 | other |
| 8 | 01:140 | `rail > 1` | the second time at the rail or later | self (option of `rail`) |
| 9 | 01:157 | `clerk.paid > 0 and rail > 2` | bought a ticket; stood at the rail a while | other, other |
| 10 | 02:171 | `greet.ago > 2` | this customer has waited more than two picks | other (same area) |
| 11 | 02:213 | `crate == 1` | the first time the crate is empty | self |
| 12 | 02:251 | `customer.haggled > 1`, `{customer.haggled}` | haggled more than once; how often | other |
| 13 | 03:221 | `look.ago == 0` | the reader looked out to sea just now | self (option's own title) |
| 14 | 03:265 | `listened > 0` | the reader heard the bell | other (side card) |

Three questions, and they split cleanly by who is asking:

- **"Has it happened?"** (3, 5, 6, 7, 9, 14): always about *another* card or option, always
  `> 0`. Half the reads. ink wrote these as bare truth tests (`{pier.gulls: …}`); kreate has no
  truthiness, so the writer translates "did the reader watch the gulls" into "more than zero".
- **"Which time is this?"** (1, 2, 4, 8, 11): always about the card *itself*, with the play in
  progress counted: first time `== 1`, again `> 1`. A writer who thinks "has been here before"
  writes `booth > 0`, which is always true inside `booth`. This is the off-by-one trap of
  "including the play in progress".
- **"How long ago?"** (10, 13): `x.ago`. `0` means "the pick just made", and `-1` means
  "never", so `x.ago < 3` is also true for something that never happened.

### 1.2 What a writer can't see

- **Who sets it.** `coins` changes because a row says `coins + offer`; `booth` changes with no
  row at all. A writer looking for "where does `rail` go up?" searches in vain.
- **What it can be.** A plain card or option plays at most once, so its count is 0 or 1. Only
  `again`, `arrival` and `followup` cards and `again` options can count higher. Item 12 shows
  this is easy to miss: `haggled` is a plain option, so `customer.haggled > 1` is never true,
  and the ending's "I had haggled {n} times" never prints (ink's original has the same dead
  branch). Nothing in `customer.haggled > 1` hints at it.
- **What it can't do.** `pier.gulls = 0` is an error ("a count is read-only"), which is right,
  but the form invited it.

### 1.3 Criteria

1. A history read looks different from a quality read, in plain text.
2. The common questions read close to how a writer says them.
3. No off-by-one trap in "first time" and "before".
4. Small: few new words, no new sigil unless it earns its place.
5. goals.md: line-independent lexing, sigil-prefixed lines, explicit nesting, LL(k ≤ 3) with
   no backtracking, §4.4 (every reference kind visible), the §4.7 boundary rule.
6. Consistent with scopes, the host's state-by-path API, editors and diagnostics.

## 2. Options

The same six reads in each option (01:34, 01:45, 02:171/03:221, 02:251, 02:213, 03:265):

| Read | A status quo | B prefix words | C yes/no name | D members | E `@` built-ins | F no history |
|---|---|---|---|---|---|---|
| booth again | `booth > 1` | `seen booth > 1` | `booth.times > 1` | `booth.times > 1` | `@times(booth) > 1` | `booth_visits > 1` |
| gulls watched | `pier.gulls > 0` | `seen pier.gulls > 0` | `pier.gulls` | `pier.gulls.times > 0` | `@times(pier.gulls) > 0` | `watched_gulls` |
| just looked | `look.ago == 0` | `since look == 0` | `look.ago == 0` | `look.ago == 0` | `@ago(look) == 0` | `looked_at == turns()` |
| haggled count | `customer.haggled` | `seen customer.haggled` | `customer.haggled.times` | `customer.haggled.times` | `@times(customer.haggled)` | `haggles` |
| first crate | `crate == 1` | `seen crate == 1` | `crate.times == 1` | `crate.times == 1` | `@times(crate) == 1` | `{stopping: … / }` |
| bell heard | `listened > 0` | `seen listened > 0` | `listened` | `listened.times > 0` | `@times(listened) > 0` | `heard_bell` |

### A. Status quo: the name is the count

**Idea.** Keep cards.md as it is; make the difference visible in tools and teach it.

```
card booth again
    | A clerk sat behind the glass{if booth > 1: , still}.
    do ? Ask the clerk about the gulls
        needs pier.gulls > 0
```

**Semantics.** Unchanged (cards.md §6.5).

**Goals fit.** Meets all of goals.md as cards.md §13 says. Lexing, sigils and nesting are
untouched; paths are LL(1) (`.` IDENT goes on). §4.4 is met to the letter (its list is
divert/call/variable, item/variable, number/name; a count and a quality are both value reads)
but not in spirit: two kinds of thing share one form. §4.7 untouched.

**Writer view.** Shortest to type. Reads well where the name is an event (`clerk.paid > 0`) and
oddly where it's a place (`rail > 2`: "rail greater than two"?). The writer must remember which
names are cards.

**Pros.** No change; ink's model 1:1; shortest text; one idea ("everything is a quality").

**Cons.** Fails criterion 1 outside an editor. "Has it happened" is `> 0`; "which time" has
the off-by-one trap. Hides who sets the value and that plain counts are 0 or 1 (item 12).

**Verdict:** viable, not recommended.

### B. Prefix history words (back to C's `seen` / `since`)

**Idea.** Two keywords in front of a path, as the storylet design had them
(c-storylets/DESIGN.md §6.5): `seen x` is the count, `since x` the picks since.

```
    | A clerk sat behind the glass{if seen booth > 1: , still}.
        needs seen pier.gulls > 0
    do look again ? Look out to {if since look == 0: sea again / sea}
```

A variant is round 2's direction D, whole English phrases (`pier.gulls was chosen`,
`booth was visited more than once`, `turns since look was chosen`): 60 reserved words, and its
own report found the sentences long to type.

**Semantics.** As A, under keywords. `seen x` replaces the bare name; `since x` replaces
`x.ago`.

**Goals fit.** Two more keywords, reserved everywhere (§2.5), 33 in all. `primary = ( "seen" |
"since" ) path | …`: k = 1. §4.4 met fully: a history read starts with its own keyword. §4.7:
`seen` and `since` start a primary, never a row, and can't continue an expression, so the
boundary rule holds. Lexing, sigils, nesting untouched.

**Writer view.** `seen booth > 1` reads "seen booth more than once", fine for cards. For
options it's the wrong verb: the reader didn't *see* "Offer a discount", they picked it
(`seen customer.haggled`). `since look == 0` reads backwards ("since look, zero").

**Pros.** Fully visible form; reads acceptably for cards; was already designed and parsed.

**Cons.** Two keywords (`since` is a likely story word); wrong verb for options; still `> 0`
for "has it happened" and the same off-by-one; round 2 dropped it on purpose to make cards
plain qualities, and `.ago` (a member) would turn back into a prefix.

**Verdict:** viable, not recommended.

### C. The name is yes/no, `.times` is the count

**Idea.** ink's idiom: a bare card or option name is **yes** once it has played. How often is
the member `x.times`; `x.ago` stays.

```
        needs pier.gulls
    | {if harbour.wander: I had seen enough of the pier. / I hadn't even looked around.}
    | A clerk sat behind the glass{if booth.times > 1: , still}.
```

See [c_yes_no_names.krt](c_yes_no_names.krt).

**Semantics.** `x` (a card or option) is `yes` when `x.times > 0`. `x.times` is the count, the
play in progress included. `x.ago` as today.

**Goals fit.** As A for lexing, sigils, nesting and LL(k). `x.times` is a path, k = 1. §4.4:
counts become visible, but a history fact (`pier.gulls`) and a yes/no quality
(`sold_out_once`) still look alike. Not truthiness (cards.md §6.4): the value *is* yes/no. §4.7
untouched.

**Writer view.** The most common case reads best of all options: `needs pier.gulls`, `if
listened:`. Counts read well too. But inside its own card a bare name is always yes, so
`{if booth: , still}` prints ", still" the first time.

**Pros.** Half the reads get shorter and plainer; ink's habit; counts visible as `.times`.

**Cons.** Criterion 1 only half met: `pier.gulls` and `sold_out_once` look the same. Two
meanings of a card name (yes/no in an expression, a card after `then`). A new trap: the bare
self-name is always yes. Printing `{customer.haggled}` prints `yes`.

**Verdict:** viable, not recommended.

### D. History members: `x.times` and `x.ago`, the name alone is never a value (recommended)

**Idea.** A card's or option's history is read only through members of its path, the way
`x.ago` already is. `x.times` joins it; the bare name stops being a value.

```
card booth again
    | A clerk sat behind the glass{if booth.times > 1: , still}.
    do ? Ask the clerk about the gulls
        needs pier.gulls.times > 0
end card

    if crate.times == 1: | 'Come back tomorrow,' I said.
    | {if greet.ago > 2: {who} was starting to lose patience.}
    | {if customer.haggled.times > 1: I had haggled {customer.haggled.times} times. / …}
```

See [d_history_members.krt](d_history_members.krt) for every read of the samples.

**Semantics.**

- `x.times`, for a card or option `x`: how many times it has played (an option: been picked),
  **this time included**. The count of cards.md §6.5, renamed. Whole number, read-only.
- `x.ago`: unchanged.
- A card's or option's name alone in an expression is an error, with the fix in the message:
  "`booth` is a card: write `booth.times` for how often it has played". The name still follows
  `then` and starts the paths `booth.times` and `booth.ago`.
- `.times` or `.ago` on anything else is an error ("`coins` is a quality; only cards and
  options have `.times`").
- `times` and `ago` are built-in member names, not keywords, like `ago` today (cards.md §2.5):
  no declaration may be called `times` or `ago`.

**Why "this time included" stays.** It is how people count out loud: the second time at the
booth is `booth.times == 2`, so "second time or later" is `booth.times > 1`, and the first is
`== 1`. Excluding the play in progress would make cross-references (`pier.gulls`) and
self-references count differently, and it would need a rule for when a play stops being "in
progress" (01:37 reads the booth card's count from inside one of its options). The name `times`
makes the ordinal reading natural, and the guide's phrasebook (below) states it.

**Goals fit.**

- Lexing (§1), sigils (§2), nesting (§3): untouched. No new token, sigil or keyword.
- LL(k) (§4.1–4.3): `path = IDENT { "." IDENT }` is unchanged; "path goes on" is decided by
  `.` IDENT, k = 1 per step; the largest k stays 2. The resolver, not the parser, sees that the
  last step is `times` or `ago`, as it does for `ago` today.
- §4.4: every history read now ends in `.times` or `.ago`, so a reader (and a regex
  highlighter) can tell it from a quality without declarations. Parsing still never depends
  on them. If the maintainer wants the parser itself to make a distinct node, `times` and `ago`
  can become keywords (33 in all) with `path = IDENT { "." IDENT } [ "." ( "times" | "ago" ) ]`,
  still k = 1 after each `.`; not proposed, since it changes nothing a writer sees.
- §4.7: `.` already continues an expression and no row starts with `.`, so `rail.times > 2`
  splits rows exactly as `rail > 2` did.

**Writer view.** One rule: "a card or a named option remembers how often it happened:
`booth.times`, and how long ago: `look.ago`." It extends what writers already learn for `ago`.
`booth.times > 1` reads "booth: more than one time"; `{customer.haggled.times} times` prints the
way it reads. "Has it happened" is still `> 0`, but the word `times` makes it read "more than
zero times", which is how people say it.

**Pros.**

- Criterion 1 met everywhere, in plain text: a history read always ends in `.times`/`.ago`.
- One family: `.times` and `.ago` sit side by side; editors complete both after `booth.`.
- No new keyword, sigil, token or grammar rule; LL(2) and §4.7 unchanged.
- The card name has one meaning everywhere: it names the card.
- `times` makes "including this one" read as an ordinal, and nudges the writer to ask whether
  a plain option can be picked more than once (item 12).
- Diagnostics can say exactly what to write.
- The host path API stays uniform and self-describing: `pier.gulls.times`, `look.ago`.

**Cons.**

- Longer: `pier.gulls.times > 0` is six characters more than `pier.gulls > 0`, and 01:157 grows
  to `clerk.paid.times > 0 and rail.times > 2`.
- "Has it happened" is still a comparison with zero.
- `times` becomes unavailable as a name (a writer's `times` quality must be renamed).
- `-1` for "never" in `x.ago` stays a small trap (see Interactions).

**Verdict:** recommended.

### E. Zig built-ins: `@times(x)`, `@ago(x)` (bold)

**Idea.** Follow Zig literally: everything the language provides is marked `@`. Zig's
tokenizer reads `@` plus a letter as a builtin token and `@"` as a quoted identifier, the same
`@"…"` kreate already has. All built-ins move: `@turns()`, `@choice_count()`, `@random(1, 3)`,
`@seed_random(7)`, `@min(a, b)`, and history becomes `@times(x)` and `@ago(x)`.

```
    | A clerk sat behind the glass{if @times(booth) > 1: , still}.
        needs @times(pier.gulls) > 0
    do look again ? Look out to {if @ago(look) == 0: sea again / sea}
card tick again
    needs @turns() > 0
```

See [e_zig_builtins.krt](e_zig_builtins.krt).

**Semantics.** `@times(x)` and `@ago(x)` take a card or option path; the others as cards.md §7.

**Goals fit.** Lexing: one new token, BUILTIN = `@` letter { letter | digit }, decided by the
two bytes already read (§1.5); `@"` stays an identifier. Line-independent; no sigil in text
(`@` stays literal in prose). Nesting untouched. LL: `primary = BUILTIN args | …`, k = 1.
§4.4 met as strongly as it can be: compiler-provided reads look different from user formulas,
and `@times(booth)`'s argument is a card reference because the built-in, fixed by the
language, says so, not because of a declaration (as Zig's `@field`). §4.7: a BUILTIN can start
a use row (`@seed_random(7)`) and never continues an expression, so the boundary rule holds.
A follow-Zig mechanism, not a departure.

**Writer view.** `@` reads as code or an e-mail address. It would appear in many `needs` lines
and text lines that writers own, against cards.md's "cards hold no programs".

**Pros.** Most Zig-faithful; frees every built-in name (a writer may name a quality `count`,
`range` or `value`); one rule for all provided things; strongest §4.4 fit.

**Cons.** The most technical-looking option, in the part of the script writers read most.
Touches every built-in use, not only history. A call form for what writers think of as a fact.

**Verdict:** viable for a technical audience; rejected for this one.

### F. No automatic history: the writer keeps every count (bold)

**Idea.** Drop counts, `ago` and option names. What the story remembers is a quality the writer
declares and sets, as in Fallen London's pure quality model. "The first time" in text is a
`stopping` variation.

```
watched_gulls = no
booth_visits = 0

card booth again
    booth_visits + 1
    | A clerk sat behind the glass{if booth_visits > 1: , still}.
    do ? Ask the clerk about the gulls
        needs watched_gulls
```

See [f_explicit_qualities.krt](f_explicit_qualities.krt).

**Semantics.** Used-up state is still tracked but can't be read. `then` keeps card names.
ink's `TURNS_SINCE` becomes `looked_at = turns()` and `looked_at == turns()`.

**Goals fit.** Lexing, sigils and nesting untouched. LL: the option-name decision (cards.md
§12.7, k = 2) disappears; `if` groups and table lines keep k = 2. §4.4: trivially met (no
history kind at all). §4.7 untouched. §5.1 (small): the smallest language, one kind of state.

**Writer view.** Everything is visible and named in the writer's own words (`watched_gulls`).
But the writer must remember to set it, in the right place, every time, and declare it at the
top of the file. 01 alone grows by six declarations and six effect rows; the `ago` cases turn
into arithmetic on `turns()`, which is the opposite of easy.

**Pros.** No hidden state at all; names say what happened; smaller grammar; the card table
lists every effect.

**Cons.** Drops a capability the samples use (ink's read counts, `TURNS_SINCE`) for
boilerplate; forgotten or misplaced updates are silent bugs; `ago` becomes code. Counters often
duplicate state the story already has (03's `listened` is `known has .heard_bell`).

**Verdict:** rejected.

### G. Question words: `x.first`, `x.done` (sugar on top of D)

**Idea.** Yes/no members for the common questions: `booth.first` (this is its first play),
`pier.gulls.done` (it has played), maybe `x.before`.

```
    | A clerk sat behind the glass{if not booth.first: , still}.
        needs pier.gulls.done
```

**Goals fit.** As D. **Writer view.** Reads like a question. But each word hides a comparison
whose meaning shifts with the referent: `booth.first` outside the booth card means "played
exactly once", and `done` on an `again` option is true after the first pick only.

**Pros.** Shortest yes/no reads; no `> 0`.

**Cons.** Three or more member words to learn and keep apart, each a disguised `times`
comparison; "first" is ambiguous from outside; goals §5.1 says add only what a use case needs,
and `.times` already covers every case.

**Verdict:** rejected for now; revisit if writers testing D keep writing `> 0` wrongly.

## 3. Interactions

- **Scopes.** Options live in their area's scope (cards.md §3.1), so the path is
  `area.option.times`: `pier.gulls.times`, `customer.haggled.times`; inside the area,
  `listened.times`. A card's own scope holds nothing but its members, so `x.times` and `x.ago`
  never collide with a declaration once the two names are reserved. Kinds and items are
  unaffected (`.kitchen` vs the card `kitchen`).
- **Play in progress.** `x.times` goes up when the card plays (cards.md §8.4) and an option's
  when it's picked (§8.3 step 6). Inside a card's options the card's play is still in progress
  (01:37). A side card plays every step its `needs` hold, so its `times` grows per step; an
  `arrival` card's `times` counts all visits (02's `greet.times` is customers ever met); a
  `followup` card's counts every `then` to it.
- **`ago` and "never".** `x.ago` is -1 for something that never played, so `greet.ago < 3`
  holds before the first customer. D keeps ink's -1 and spells out the guard in the phrasebook
  (`x.times > 0 and x.ago < 3`). An error on reading `ago` of a card that never played was
  considered and left out: it turns a writer's harmless test into a run-time stop.
- **Plain counts are 0 or 1.** Not a syntax matter, but `.times` makes it easier to notice. The
  02 sample's "I had haggled {n} times" branch is dead (as in ink); the sample should either
  make `haggled` an `again` option or drop the branch. Not changed here.
- **Variations cover some "first time" text.** `{stopping: a / b}` counts its own site, so
  `{if crate.times == 1: …}` and `{stopping: … / }` agree when the line runs on every play
  (02:213) and differ when it doesn't (01:37, inside one option). Both stay; the guide shows
  the variation first for text, `.times` for conditions.
- **Host API (cards.md §10).** State by path reads `pier.gulls.times` and `look.ago`; writes to
  them are refused with the same message the compiler gives. Every path the host sees is one a
  script can write. Separately, §10 gives an option's path as `customer.talk.haggled`, which
  contradicts §3.1 (options are in the area's scope: `customer.haggled`); the fix is listed
  below.
- **Editors and tools.** With D, a TextMate-style grammar can colour history reads by the final
  `.times`/`.ago` with no resolver; completion after `booth.` offers `times` and `ago` (and only
  those); hover shows "card booth, plays again; played 2 times" in a debugger; the card table
  can list, per card, who reads its history. The diagnostic for a bare name proposes the fix.
- **Areas.** Areas are not counted today, though §8.1 keeps a visit number per area.
  `harbour.times` ("visited before") would fit D's form, but no sample needs it (01 reads the
  booth card instead), so it isn't proposed (goals §5.1).
- **Saves.** §8.1's state is unchanged: per card and option a count and a last pick.
- **Samples.** Option D changes twelve expressions in the three e-cards samples (listed at
  the end of §5) and three comments that say "counts".

## 4. Recommendation

**Option D: read a card's or option's history only through `x.times` and `x.ago`; its name
alone is never a value.**

- It removes the shortcoming completely and in plain text: `booth.times` can't be mistaken for
  a quality, and `coins` can't be mistaken for a count.
- It costs no keyword, sigil, token or grammar rule, keeps LL(2), the boundary rule and the
  lexer as they are, and fits goals §4.4 better than today.
- It grows from what writers already learn (`look.ago`) instead of adding a second form.
- `times` makes "this time included" read the way people count ("the second time" is
  `times == 2`), which defuses the off-by-one; a phrasebook in the writer's guide covers
  "first time", "visited before", "never" and "just now".
- The price is a few characters per read and the reserved member name `times`.

Rejected alternatives in one line each: A leaves the problem; B adds two keywords with the
wrong verb for options; C fixes counts but not yes/no facts and adds a self-name trap; E is
right for Zig programmers, wrong for writers; F trades a capability for boilerplate; G adds
words D doesn't need.

Uncertain: whether writers prefer `.times` to a word such as `.plays` (cards) / `.picks`
(options); one word for both seemed simpler. Whether "has it happened" deserves a yes/no form
(C or G) is best answered by watching writers use D.

## 5. Proposed changes to cards.md (exact)

Each item is old text → new text. Line numbers are those of cards.md at commit 05c6063.

1. §1, lines 43–44.
   Old:
   ```
   - A **quality** is a named value the story remembers: `coins = 20`. Every card and every named
     option is also a quality: its name, read as a value, is how often it has played.
   ```
   New:
   ```
   - A **quality** is a named value the story remembers: `coins = 20`. Every card and every named
     option also remembers its history: `booth.times` is how often it has played, `look.ago`
     how many picks ago.
   ```
2. §2.5, line 159. Old: `Built-in names (§7) and the member `ago` are not keywords.` New:
   `Built-in names (§7) and the members `times` and `ago` are not keywords.`
3. §3.2, table rows at lines 192–193.
   Old:
   ```
   | `name`, `a.b` | a value: a quality, a fixed value, a formula without inputs, or the count of a card or option | `coins`, `customer.who`, `pier.gulls` |
   | `x.ago` | picks since card or option `x` last played | `look.ago`, `customer.greet.ago` |
   ```
   New:
   ```
   | `name`, `a.b` | a value: a quality, a fixed value or a formula without inputs | `coins`, `customer.who` |
   | `x.times`, `x.ago` | the history of card or option `x`: how often it has played, and the picks since it last played | `booth.times`, `pier.gulls.times`, `customer.greet.ago` |
   ```
   And after the table, a new paragraph:
   ```
   A card's or option's name alone is never a value: `booth > 1` is an error. The name follows
   `then` and starts the paths `booth.times` and `booth.ago`.
   ```
4. §3.3, line 205. Old: `` `x.ago` steps into a card or option. `` New:
   `` `x.times` and `x.ago` step into a card or option. ``
5. §3.3, lines 206–207.
   Old:
   ```
   - A reference whose form doesn't match the declaration's kind is an error: `go coins`,
     `then pier`, `price_of` without `(…)`, `profit()` for a formula without inputs.
   ```
   New:
   ```
   - A reference whose form doesn't match the declaration's kind is an error: `go coins`,
     `then pier`, `booth` without `.times` or `.ago`, `coins.times`, `price_of` without `(…)`,
     `profit()` for a formula without inputs.
   ```
6. §4.6, line 316: `{if booth > 1: , still}` → `{if booth.times > 1: , still}`.
   Line 344: `- A card's name, read as a value, is its count (§6.5).` →
   `- A card's history is read as `booth.times` and `booth.ago` (§6.5).`
7. §4.7, line 353: `needs harbour.wander > 0` → `needs harbour.wander.times > 0`. Line 357:
   `needs look < 4` → `needs look.times < 4`. Lines 372–373.
   Old:
   ```
   - A name (`do wander ?`) makes the option a quality of its area: `harbour.wander` is how often
     it was picked.
   ```
   New:
   ```
   - A name (`do wander ?`) lets the story ask about the option: `harbour.wander.times` is how
     often it was picked, `harbour.wander.ago` how many picks ago.
   ```
8. §5.2, line 410. Old: `Assigning to a fixed value, a parameter, a formula or a count is an
   error.` New: `Assigning to a fixed value, a parameter, a formula, `x.times` or `x.ago` is an
   error.`
9. §5.5, line 444: `if booth > 1: | The clerk didn't look up.` →
   `if booth.times > 1: | The clerk didn't look up.`
10. §6.4, lines 563–564: `write `pier.gulls > 0`` → `write `pier.gulls.times > 0``.
11. §6.5, lines 566–575, the whole section. New:
    ```
    ### 6.5 History: `times` and `ago`

    - `x.times`, for a card or option `x`, is how many times it has played (an option: been
      picked), **this time included**, as ink's read counts. Inside the booth card,
      `booth.times` is 1 the first time, so `booth.times > 1` means "the second time or later".
    - `x.ago` is the number of picks since `x` last played: 0 while it plays and until the next
      pick, -1 if it never played.
    - A card's or option's name alone is not a value: `booth > 1` is an error, and the message
      proposes `booth.times > 1`. `.times` and `.ago` on anything else are errors too.
    - `times` and `ago` are built-in member names, not keywords. No declaration may be called
      `times` or `ago`.
    - Both are whole numbers and read-only. There is no truthiness: "it has happened" is
      `x.times > 0`.
    - To measure how long something has been going on, read the `ago` of what started it: 02's
      patience line reads `greet.ago`, the arrival card of the current customer.

    | The writer means | Write |
    |---|---|
    | the reader has done it | `pier.gulls.times > 0` |
    | the reader hasn't done it yet | `pier.gulls.times == 0` |
    | the first time, inside the card | `crate.times == 1` |
    | the second time or later, inside the card | `booth.times > 1` |
    | fewer than four times, this one included | `look.times < 4` |
    | just now: at the pick just made | `look.ago == 0` |
    | more than two picks ago | `greet.ago > 2` |
    | within the last three picks | `greet.times > 0 and greet.ago < 3` |

    Note: a plain card or option plays at most once, so its `times` is 0 or 1. Only `again`,
    `arrival` and `followup` cards and `again` options count higher.
    ```
12. §10, line 729: `the option's path, e.g. `customer.talk.haggled`` →
    `the option's path, e.g. `customer.haggled`` (a separate fix: §3.1 puts options in the
    area's scope). Lines 731–732: `read counts and `ago` (`pier.gulls`, `look.ago`)` →
    `read history (`pier.gulls.times`, `look.ago`)`.
13. §11.2, Names: `- redeclaring a built-in.` → `- redeclaring a built-in, or naming a
    declaration `times` or `ago`.` Placement, line 792: `- an effect on a fixed value, a
    parameter, a formula or a count;` → `- an effect on a fixed value, a parameter, a formula,
    `x.times` or `x.ago`;`
14. §13, row §4: `LL(2), no backtracking, no modes. Reference kinds are visible in the syntax
    (§3.2)` → `LL(2), no backtracking, no modes. Reference kinds are visible in the syntax
    (§3.2); a history read always ends in `.times` or `.ago``.
15. §14, after item 4, once confirmed:
    ```
    5. **History members (§6.5).** A card's or option's history is read as `x.times` and
       `x.ago`; its name alone is not a value, so a count can't be mistaken for a quality. The
       alternatives were the bare name (the former §15.2), C's `seen`/`since`, a yes/no name,
       Zig-style `@times(x)` and writer-kept counters.
    ```
16. §15.2, lines 1003–1007, replaced (kept as a heading so later numbers don't move):
    ```
    ### 15.2 Counts read like qualities (decided)

    Decided: a card's history is read as `x.times` and `x.ago` (§6.5, §14 item 5).
    ```
17. §16, line 1063: `| Labels, read counts | Named options and cards, read as values:
    `pier.gulls > 0` |` → `| Labels, read counts | Named options and cards, read through
    `.times`: `pier.gulls.times > 0` |`.
18. §17, lines 1171–1173.
    Old:
    ```
    Every card and every named option also counts itself: `booth` is how often the booth card was
    shown, `pier.gulls` how often the reader picked "Watch the gulls" in the pier.
    `look.ago` is how many picks ago `look` last happened.
    ```
    New:
    ```
    Every card and every named option also remembers how often it happened. `booth.times` is
    how many times the booth card has been shown, **this time included**: it is 1 the first
    time. `pier.gulls.times` is how often the reader picked "Watch the gulls" in the pier.
    `look.ago` is how many picks ago `look` last happened; 0 means the pick just made.

    | You want to say | Write |
    |---|---|
    | the reader watched the gulls | `pier.gulls.times > 0` |
    | the reader never went for a walk | `harbour.wander.times == 0` |
    | the first time here | `crate.times == 1` |
    | been here before | `booth.times > 1` |
    | the reader just looked | `look.ago == 0` |
    ```
    Line 1180: `needs pier.gulls > 0` → `needs pier.gulls.times > 0`. Line 1196:
    `{if booth > 1: , still}` → `{if booth.times > 1: , still}`.

Follow-up outside cards.md (the e-cards samples, if D is chosen): 01 lines 34, 37, 45, 65, 93,
125, 126, 140, 157; 02 lines 213, 251; 03 line 265 take `.times`; the comments at 01:32 ("so
`booth` counts the visits"), 01:59 ("kept for its count") and 01:111 ("`clerk.paid` counts the
tickets") name `.times`; and 02:251's dead `> 1` branch gets a `// NOTE:` or a fix.

## 6. Proposed goals.md changes (exact)

One sentence in **Decided questions → Namespaces** describes the current rule and would become
wrong. No numbered goal (§1–§5) changes.

Lines 141–143. Old:

```
  the area's. Each kind of reference has its own form: `a.b` is a value, `f(...)` a call,
  `go a` an area, `then c` a card, `.x` an item and `.Kind` every item of a kind. A card or
  option name read as a value is its play count, and `x.ago` the picks since it last played.
```

New:

```
  the area's. Each kind of reference has its own form: `a.b` is a value, `f(...)` a call,
  `go a` an area, `then c` a card, `.x` an item and `.Kind` every item of a kind. A card's or
  option's history has its own form too: `x.times` is how often it has played, this time
  included, and `x.ago` the picks since it last played; its name alone is never a value.
```

Why: the sentence records the decision this exploration revisits; with D the namespace text
would otherwise contradict cards.md. Needs the maintainer's explicit yes before any edit.
