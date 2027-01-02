# kreatelings

Learn to write stories in kreate one small step at a time, by mending stories that are
almost right. kreatelings is heavily inspired by [ziglings](https://codeberg.org/ziglings/exercises/)
and [rustlings](https://github.com/rust-lang/rustlings). You don't need to have programmed before.

```sh
kreate learn --init        # writes the lessons into ./kreatelings/
cd kreatelings
kreate learn               # shows what the first lesson needs, and checks again on every save
```

Open the lesson it names in your editor, read its comments, mend it and save. When the lesson
is solved, `kreate learn` says so, names its solution for you to compare with, and moves on to
the next. `kreate learn --list` shows every lesson and which are done.

## Saltmarrow

Every lesson happens in one place: **Saltmarrow**, a fishing village where the sea hums at night.
Saltmarrow keeps a book of its evenings. The one who wrote it walked down into the water one
spring, humming, and you are the new **tide-scribe**. Lesson by lesson you write the village's
evenings, from a lamp on the quay to the night the lighthouse goes dark, and by the end you have
written a small story of your own.

Something vast lives below the bay. It is not hungry. It is lonely. The village is a little afraid
of it, and a little fond.

| Who | What they are |
|---|---|
| **Old Marrow** | the lighthouse keeper: nine eyes, knits scarves for the drowned, tired and kind |
| **Isolde** | a girl with shell growing along her arms, who sings to the sea and is sometimes answered |
| **Widow Brine** | keeps the tavern, *The Gentle Hook*, and the tab of everyone who ever drank there |
| **Ansel Knot** | the netmender: counts every knot, every gull, every step to the water |
| **Father Cray** | keeps the chapel of drowned bells, under a carapace he grew one wet winter |
| **Pell** | sells eel pies in the lanes and shouts about them, whether or not anyone is there |
| **the One Below** | the hum under the bay; it has no lines until the very end |

Things the village holds: the Drowned Bell and the Tide Clock (props), herring, pearls, bone needles
and lamp oil (items).

**The tone** is cozy horror: dread lives in the details, and kindness in the people. Nothing gory
happens, and nobody dies on the page. Things end gently, and the humour is dry and small. Think of
fog on a warm window, not of teeth.

## The lessons

Each part is a place in Saltmarrow and ends with a **quiz**: one small scene that uses all of
the part and nothing new. 46 lessons and 6 quizzes, 52 steps in all.

| Part | Place | Steps |
|---|---|---|
| 1 Lines | the Quay | 01 `first_light`: a `\|` line · 02 `the_quay`: a cue in an area · 03 `the_tide_turns`: cues play from the top down · 04 `the_keeper_speaks`: a character speaks · 05 `nine_eyes_one_voice`: tones · 06 `salt_in_the_margin`: `//` notes to yourself · 07 `a_long_breath`: glue `\` and spacing · 08 **quiz** `the_quay` |
| 2 Choices | the Nets | 09 `knots_to_tie`: `do ?` options · 10 `words_to_say`: `say ?` options · 11 `the_way_home`: the way out · 12 `the_hum_again`: `once` and `again` cues · 13 `the_last_net`: `once` and `again` options · 14 `down_the_quay`: `go` · 15 `lights_out`: `finish` · 16 `a_question_of_nets`: `ask` … `end ask` · 17 **quiz** `the_nets` |
| 3 Memory | the Tavern | 18 `a_tab_at_the_hook`: `var` and effects · 19 `counting_coins`: `{coins}` · 20 `if_the_tide_is_high`: `if` / `else if` / `else` rows and `also:` · 21 `only_the_brave`: `needs` · 22 `not_yet`: `wants` with `else:` · 23 `a_word_that_bends`: inline `{if …: a / b}` · 24 `the_village_remembers`: a picked option, `@times` · 25 `one_eel_two_eels`: `@plural` · 26 **quiz** `the_tavern` |
| 4 Variety | the Chapel | 27 `bells_in_turn`: `@stopping` and `@cycle` · 28 `bells_at_random`: `@shuffle` with a seed · 29 `a_bell_rings_once`: `@once` · 30 `the_sermon_varies`: variation rows · 31 `a_whispered_pause`: `@em` and `@pause` · 32 **quiz** `the_chapel` |
| 5 The game talks | the Lanes | 33 `knock_knock`: `actor` and `on talk` · 34 `who_answers_first`: `or` · 35 `voices_in_the_fog`: barks and `on near` · 36 `the_drowned_bell`: props and `on enter` · 37 `a_gift_of_herring`: items and `on use` · 38 `when_the_sea_sighs`: `on happen` · 39 `the_village_map`: levels as folders · 40 **quiz** `the_lanes` |
| 6 Building blocks | the Boathouse | 41 `things_in_the_nets`: enums and sets · 42 `reckoning_the_tide`: functions · 43 `the_mending_routine`: routines · 44 `the_tide_table`: a data file, `{tides.high}` · 45 `names_of_the_catch`: `name_of` · 46 `the_keepers_notice`: text templates · 47 `signals_to_the_shore`: extern routines, what the game does · 48 **quiz** `the_boathouse` |
| 7 Your own tools | the Lighthouse | 49 `the_keepers_log`: writing a story test · 50 `every_corner_lit`: `kreate test --cover` · 51 `for_other_tongues`: `///` notes for translators, and line IDs · 52 **final** `the_last_lamp`: the evening the lamp goes dark, your own story with its tests |

## What a lesson looks like

```krt
// 01 · First light
//
// Saltmarrow keeps a book of its evenings, and the one who wrote it went
// down into the sea. You are the new tide-scribe.
//
// A story is made of lines. A line that starts with `|` is narration: the
// reader sees it as you wrote it.
//
//     | The lamp on the quay is lit.
//
// The line below has lost its `|`. Give it back and save.
// (Don't mind `area` and `cue` yet: lesson 02 is about them.)

area quay
    cue dusk
        The lamp on the quay is lit.
    end cue
end area
```

Its test, `lessons/tests/01_first_light.krtest`, is what decides that the lesson is solved:

```text
start quay
expect | The lamp on the quay is lit.
expect ended
```

## The folder

```text
kreatelings-tutorial/
    README.md               this page
    lessons.ziggy           the order: each lesson's path, hint and check
    lessons.ziggy-schema    its schema
    lessons/                the stories to mend, one file each, or a folder from lesson 39 on
        tests/              the tests of the one-file lessons, NN_name.krtest
    solutions/              each lesson mended, as the lessons are laid out
```

`kreate learn` finds the first lesson in `lessons.ziggy` that isn't solved. A lesson is solved
when it links without an error and its tests pass; lessons 49 to 52, where you write the tests,
also need every cue and option covered. Nothing else records where you are, so mending an earlier
lesson back into a broken one sends you back to it.

A lesson's tests are where an editor finds them: those in `lessons/tests/` whose names begin with
a one-file lesson's, such as `01_first_light.krtest`, and a folder lesson's own `tests/`. A
lesson's entry in `lessons.ziggy` gives its path, its title, its hint, and `.cover = true` where
its tests must reach every cue and option.

## Writing a lesson

- **One new idea per lesson**, and only ideas from earlier lessons besides. A quiz adds nothing new.
- The comments teach, in the words of the writer's guide (spec §19), and end with what to do.
  The hint in `lessons.ziggy` is one sentence more, for the second try.
- A lesson as shipped **fails**, with an error or an expectation a writer can read, and its
  solution passes. CI checks both for every lesson, and that every solution is laid out as
  `kreate fmt` lays it out.
- A lesson's entry names the keywords it is the first to use, `.introduces = ["area", "cue",
  "end"]`, and no solution uses a keyword before the lesson that introduces it. CI checks that too,
  and that the lessons are numbered from 01 without a gap and every file is one lesson's
  (`kreate/src/cli/kreatelings_test.zig`, part of `zig build ci`).
- Keep a lesson short: what fits on one screen, at most 60 lines.
- Stay in Saltmarrow and in its tone.

kreatelings is part of kreate and under its [licence](../LICENSE).
