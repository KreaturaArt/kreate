# The save's bytes

`kreate/src/kreate/saves.zig` writes a story's state (spec §8.1) as bytes, keyed by paths and
never by files or records (§8.11). This is what `save_state()` writes and `load_state()`
reads, and what `state_hash()` hashes without writing it (§11.3.6).

```text
story.save_state(writer) !void                        // the save, canonical
story.save_bytes() !u64                               // the size save_state writes
story.state_hash() !u64                               // Wyhash, seed 0, over those bytes
story.load_state(bytes, dropped) !Loaded              // checked, then loaded
```

The bytes are **canonical**: the same state gives the same bytes whatever order the
declarations are written in, whichever files of their folders hold them, and whether the story
was linked at run time or embedded. Every entry stands under its key (below), the entries
follow the order the link worked out once (`state_order`, `docs/linked_format.md`), and every
list that has no order of its own is sorted by its names' bytes. A save sorts nothing: a set's
items follow their names' order, worked out at init, and a queued event's settings, at most
16, are taken smallest name first.

A save is refused while a pick or a `resume` waits for its step (`StepPending`): `pick(i)` and
`resume()` take effect in the next `step()`, so a host saves before them or after the step.

## Keys

Keys are the paths of `kreate/src/compiler/story_state_keys.zig`:

| Of | Key |
|---|---|
| a variable, an area, a cue, a named option | its path: `market.square.quarrel` |
| an unnamed option with a title | its cue's path, `.~` and its title's line ID (spec §10.2): `market.square.greet.~K7Q2M` |
| one whose title has no line ID | its cue's path, `.~`, 16 hex digits of the title's stand-in, and `, N` for the Nth of the cue's options with that title, from 2 |
| a fallback | its cue's path, then `, fallback N` |
| a variation site | its holder's path, then `, vary N`; a story tag's `, vary N` |

A title gets its line ID when `kreate lines` runs, and its option's key changes with it. A save
from before still loads without a loss while the title and its cue's path are as they were: a key
that no entry has, and that is an option's stand-in, is that option's, unless the save has an
entry under the option's own key too. The next save has the new key.

An item is saved by its name without the dot (`moth`), a setting by its variable's name.

## Format, version 2

All integers are little-endian, written whole, with no padding. A **text** is a u32 byte count
and that many bytes. `none` is `0xFFFFFFFF`.

**Header** (16 bytes):

| Offset | Field | Value |
|---:|---|---|
| 0 | magic | the 8 bytes `KREATESV` |
| 8 | format version | 2; a save of any other version is refused with an error of its own (`SaveVersion`) |
| 12 | entries count | the story's state entries: every variable, area, cue, option and site |

**The story** (§8.1.2, §8.1.9):

| Field | Type |
|---|---|
| the pick number, `@turns()` | u32 |
| whether a run is active | u8, 0 or 1 |
| the current area's key, empty before the first run | text |

**Entries**, one per entry count, in the link's state order. Each is a u8 kind (0 variable,
1 area, 2 cue, 3 option, 4 site), its key as a text, then by kind:

| Kind | Fields |
|---|---|
| variable | u8: whether it holds a value (an area's only from its first visit on); then, if it does, its value |
| area | u32 visit number; u32 the pick its latest visit began at, `none` before one; u64 its random stream; its round (below) |
| cue | u32 count; u32 last pick, `none` if it never played; the visit it last played in (below); u32 its count in that visit; u32 the number of the visit its rows last ran in, 0 if never |
| option | u32 count; u32 last pick, `none` if never picked; the visit of its last pick (below); u32 its count in that visit |
| site | u32 its counter; u64 its shuffle order, a choice's place in each 4 bits |

A **visit** is its area's key as a text and u32 its number in that area, 0 for none. The key is
there for a character's side cue and its options, which count the visits of the area the cue
joined (§8.3.3); it is empty for every other cue and option, which count their own area's, and for
no visit.

A side cue's entry is a cue's. An area's **round** (§8.4.4) is a u32 count and the names of
the cues left in its round, in their order, then the name of the cue it took last as a text,
empty for none. An area that isn't shuffled, and one whose round is over, has no cues left.

**A value** is a u8 type, then:

| Type | Value |
|---|---|
| 0 whole number | i32 |
| 1 decimal | the f32's 32 bits |
| 2 truth | u8, 0 or 1 |
| 3 text | text |
| 4 set | u32 count, then its items' names as texts, sorted by their bytes |
| 5 data | its path (below) |
| 6 plural text | its path, as data's |

A data value's **path** is its data file's path as a text, its folders' names and the file's
name joined by `.` (`cards`, `fair.prizes`), then a u32 count of steps down from the
document's root, each a u8 kind and its name or place: 0 a struct's field, its name as a
text; 1 a map's entry, its key as a text, decoded; 2 an array's element, its u32 place from
0. A data value never stands in a union, whose value is an item. So a data replacement that
keeps the value's path keeps the value.

**The run** (§8.1.7); when no run is active, nothing waits and every count is 0:

| Field | Type |
|---|---|
| what waits | u8: 0 nothing, 1 a menu, 2 a use |
| the menu's cue: the one whose own menu waits, or which the side cue joined whose rows are the outermost body; empty otherwise | text |
| the side cues that joined it, none if it is empty | u32 count, at most 16, then each side cue's key, in the order of the cue's `with` lines |
| bodies | u32 count, at most 9 (8 nested asks, and a use inside them all): the cues' and options' rows that wait, from the outermost |
| the use's arguments, none unless a use waits | u32 count, then each argument as a value |
| the cues that played in the step that waits | u32 count, then each cue's key, in state order |

A **body** is a u8 kind (2 cue, 3 option), its key, and a u32 ordinal from 1: of the `ask`
among the body's `ask` rows that waits, or for the innermost body while a use waits, of the
use among the body's uses of waiting routines (§8.11.2, §8.11.4). The menu itself is rebuilt
on load, not saved.

**The queue** (§8.1.8): a u32 count of the events that wait for the run to end, in arrival
order, each its kind (u8: 0 `talk`, 1 `near`, 2 `enter`, 3 `use`, 4 `happen`), its actor's path as
a text, empty for `happen`, and its item's name as a text, empty for `talk`, `near` and `enter`;
then a u32 count of its settings, each its variable's name as a text and its value, sorted by the
names' bytes. The line that answers it is found when the run ends, so the save doesn't name it.

The save ends exactly after the queue.

## Loading

`kreate/src/kreate/loads.zig` reads a save twice: once to check every byte, so a damaged save is
refused (`SaveInvalid`), or one of another format version (`SaveVersion`), and the story keeps
its state, then to load it into a fresh state, as `init` made it. A save is damaged when it is
cut short or runs on, has another magic, a kind, a type or a truth value out of range, keys out
of order, a last pick past its pick number, a count past 2^31 - 1 or one in a visit past the
whole count, a run whose area has no visit, more than the limits allow of bodies, queued events
or settings, or a run part that a run with that state can't have.

The loaded story need not be the one that saved: a patch may have added, removed, renamed or
moved anything (§8.11.3–5). `load_state` returns what it dropped, each with the key or name
it had in the save, its bytes the save's:

| Dropped | When | And then |
|---|---|---|
| `entry` | the story has no entry of that kind under the key | the entry is skipped |
| `value` | a variable's value is of a type it no longer takes, or its data path is gone | it takes its starting value |
| `item` | a set's item is gone | the set loses it; a set of only it was an item, and its variable takes its starting value |
| `site` | a shuffle's order no longer fits its site's choices | the site starts again |
| `run` | the run's area is gone | the run ends, and its queued events are dropped |
| `menu` | a cue's own menu that waited is gone, or offers nothing | nothing waits |
| `ask`, `use` | a body that waits, or its n-th `ask` or waiting use, is gone; or the use's arguments no longer fit; or the outermost body is a side cue's and the menu's cue is gone or names it no more | every frame is dropped: nothing waits, and the next step plays the area's next playable cue |
| `event` | a queued event's actor or item is gone, or its actor is of a kind the event doesn't take now; or a setting's name, or an item of a setting's value is gone | the event is dropped |

A visit whose area is gone is forgotten without a report of its own, as the area is reported: the
cue or option keeps its count and last pick, and its rows are due again. So is one of a cue that a
patch moved between an area and a character.

The side cues that joined take the order of the menu's cue's `with` lines as they are now. One
those lines no longer name is left out without a report, and the load works out no side cue's
`needs`.

State the save lacks keeps its starting value or a fresh history, and a visited area's
variable that holds none takes its starting value, worked out in its area. A round keeps the
cues left in it that its area still has. A menu that waits is collected again, its titles
worked out as a trial run works them out, so the rebuild counts no variation and rolls no
stream: saving, loading and saving again gives the same bytes. A bark or the host's
`set_value` while a menu waits collects it again the same way (spec §8.8.7), so the menu a
load rebuilds is always the one the host was offered, and a pick after a load picks what it
would have picked.
