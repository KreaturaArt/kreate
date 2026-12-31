# Concepts: how a game talks to a story

kreate never drives a game. The game sends **events** (the player talked to someone, walked
near someone, used an item, something happened), and kreate answers with **lines**,
**options** and **barks**. This page follows one evening at the lantern fair, from
[samples/story/fair/fair.krt](../samples/story/fair/fair.krt), through the Godot plugin.

A game with a Zig core sends the same events and hears the same answers
([kreate in a Zig game](../README.md#kreate-in-a-zig-game)). [godot.md](godot.md) says who does what
in a Godot project, and its demo plays the evening below. The reference is
[design/spec.md](../design/spec.md): the runtime model (§8), the engine-neutral host
interface (§11) and the Godot plugin (§12).

## Who sends what

| Direction | What |
|---|---|
| Game → kreate | events: `talk`, `near`, `enter`, `use`, `happen`, each with optional settings; `start`; `pick(i)`; `resume`; `set_level`; `set_value`; `set_data`; `reset` |
| kreate → game | signals of the `Kreate` autoload: `run_started`, `line`, `options`, `bark`, `host_call`, `run_finished`, `unanswered` |

Sending an event returns at once, with one of these results:

| Result | Meaning |
|---|---|
| `started` | an area answered, and a run (a conversation) started there |
| `barked` | a bark area answered, and its line was delivered at once |
| `queued` | a run is active, so the event waits until it ends |
| `dropped` | a run is active and the event was sent with `drop_if_busy`, so it is dropped |
| `unanswered` | no answer line matches, or none of its areas has anything to show |
| `busy` | the queue already holds 16 events |
| `unknown` | the actor or item is not in the story, or a setting names a variable the answering areas don't declare |

A level scene holds nothing of kreate's but Godot groups. The node in the group `Ada` is the
character `ada`, because `ada` says `actor "Ada"`.

## The story's side

```krt
character ada
    | Ada
    actor "Ada"
    on talk: quarrel or ada_gate
end character

character tam
    | Tam
    actor "Tam"
    on talk: tam_show
    on near: tam_calls
end character

on happen(.fireworks): fireworks_show
on enter(gate): quarrel or gate_walk
```

An `on` line lists the areas that may answer an event, in priority order. The first area that would
play a cue answers; an area with nothing left to show is skipped.

```krt
area tam_calls bark
    cue sulky
        needs tam_show.laughed
        @shuffle: tam: (sulky) | Oh. The critic.
        else: tam: (sulky) | Back for more laughs?
        else: tam: (sulky) | The dragon is {@em: not} funny.
    end cue

    cue calls
        @shuffle: tam: (booming) | Puppets! Two coins a show!
        else: tam: (booming) | The dragon bites at nine!
        else: tam: (booming) | Come and see the moon fall in love!
    end cue
end area

area fireworks_show bark
    cue rockets
        | The first rocket went up over the harbour with a thump you felt in your teeth.
        if fenn_stall.promised_wave: | You waved at the lighthouse. Far off, a lamp blinked twice.
        if fenn_stall: fenn: (warm) | There they go. Every year I think I'll be tired of it.
        if board_read.pinned_wish: | Your lantern on the board flared once{@pause(1.0)} and went out.
    end cue
end area
```

## One evening, step by step

### 0. The scene loads

The plugin calls `set_level("fair")`, from the scene's name `fair.tscn`, and finds the node of
each actor's group: `Ada`, `Tam`, `Fenn` and the rest.

### 1. The player walks past Tam: a bark

The player's body enters the Area2D in the `kreate_near` group under Tam's node, and the plugin
sends `near(tam)`.

- Tam's line `on near: tam_calls` answers. `tam_calls` is a bark area.
- A bark area plays exactly one cue. `sulky` needs `tam_show.laughed`, which hasn't happened, so
  `calls` plays, and its `@shuffle` picks "Puppets! Two coins a show!".
- The result is `barked`. The `bark` signal shows a bubble at Tam's `BubbleAnchor` and plays
  the `booming` animation on Tam's `AnimationPlayer`, if there is one.
- The player keeps walking: no run starts, and the story stays idle.
- If the player steps out of the zone and back in within `kreate/bark_cooldown_ms`, the plugin
  drops the event. How often an actor may bark is the game's business, not story state.

### 2. The player talks to Ada: a run

Game code calls `Kreate.talk(ada_node)`, and the plugin sends `talk(ada)`.

- The answer line is `on talk: quarrel or ada_gate`. A trial run, which changes nothing, finds
  nothing to show in `quarrel` (say no quarrel is ready yet), so it is skipped. `ada_gate` would
  play a cue, so it answers, and the result is `started`.
- Cue `hello` plays. Each spoken line arrives as a `line` signal: speaker node, character, tone
  `stern`, text and line ID. The voice clip, if any, is `res://voice/<locale>/<take>.ogg`: the line
  ID, and which of its texts it printed.
- `hello` has no options, so the run moves on to `questions`. The `options` signal offers "Ask
  about the permit" and "Leave". "Ask if the gate is closing" `needs fireworks_show`, which
  hasn't played, so it is not offered.
- The run now waits for the game to call `pick(i)`.

### 3. The fireworks go off while Ada's menu is open: a bark mid-conversation

The game's clock calls `Kreate.happen(&"fireworks")`.

- The fair's line `on happen(.fireworks): fireworks_show` answers. `fireworks_show` is a bark
  area, so it plays **now**, while Ada's run waits, and the result is `barked`.
- Its lines arrive through the `bark` signal. The narration has no speaker, so the game
  chooses how to show it. Fenn's line plays only if the player has been to Fenn's stall, and
  shows over Fenn's node.
- The run's place is untouched: Ada still waits.
- What changed is the bark area's history: `fireworks_show` has played. So Ada's menu comes again
  as `options`, now with "Ask if the gate is closing", and the gate's `emptying` cue can play.

### 4. The player clicks Tam while Ada still waits: the queue

With `kreate/talk_on_click` set, the click sends `talk(tam)`. It is not a bark, so it returns
`queued`: a conversation is never cut short by another one.

### 5. The player picks "Leave": the queue drains

The option runs `finish`, and `run_finished` fires. Then the queued events are answered in the
order they came: `talk(tam)` starts a run in `tam_show`, and Tam's menu appears.

### 6. Later, the player walks through the gate: unanswered

`enter(gate)` checks `quarrel`, then `gate_walk`. If the walk through the gate has already played
its `once` cue and the fireworks haven't gone off, neither area has anything to show, the result is
`unanswered`, and the `unanswered` signal fires. The story needs no flag for that: an area with
nothing to show steps aside.

## Routines the game runs

`take(.lantern)`, in the notice board's area, is an `extern routine` declared in
[story.krt](../samples/story/story.krt). The game receives it as the signal
`host_call("take", [.lantern], false)` and removes the lantern from its inventory. During the
call it may `set_value`; the row after the call reads the new value. A routine declared with
`@wait` arrives with `waits` set: the run waits until the game calls `Kreate.resume()`, after
a fight or a screen of its own. In the other direction, the story asks the game through
extern functions (`hp`, `has_relic(.x)`), and the game can still set a variable before it
sends an event.

## Why barks work this way

- **One conversation at a time.** A run owns the current area and any `ask` that waits for a
  pick. kreate has no parallel threads, unlike ink.
- **A bark only speaks.** Its cues may hold text, spoken lines, tags, notes, `if`/`also` rows and
  variations. An effect, a use, a move, an option, `with` or `ask` in a bark cue is a link error
  (spec §8.8). As a bark can't change the story, it can play during a waiting run without getting in
  its way.
- **Its trace is its own history.** That a bark area played is the one thing a bark leaves behind,
  and other cues read it: `needs fireworks_show`. A moment that must happen at once, even
  mid-conversation, is a bark answered by `happen`, and needs no flag variable.
- **Any other event waits.** It is queued until the run ends, so the game can send events
  whenever it likes.
- **An `on` line names only bark areas or only other areas** (spec §4.11), so whether an event
  barks or starts a run is known from its line.
