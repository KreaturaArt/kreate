// 04_lantern_fair.ink: level 4, a game-driven level with several characters.
//
// Samples 01-03 are stories the player reads from the top. This one is a level of a game:
// the engine starts every run when something happens (the player talks to someone, walks
// near someone, walks through the gate, uses an item on the notice board, the fireworks
// start), and several characters share one square. ink has no events, so each event and
// target is a knot the host starts with ChoosePathString; barks run in their own flow while
// a conversation waits. 04_lantern_fair.actions plays the level as a game would.
//
// It is written to stress the weak spots that the round-6 review found in Screenplay+
// Stage (design/explorations/round6-review/REVIEW.md). Each spot is marked in the text
// with "// S<n>":
//
//   S1  three option lifetimes in one menu: once in the story, once per visit, every time,
//       plus an exit that must never vanish (review D1)
//   S2  a menu loop that doesn't repeat the greeting, and a second-visit greeting (D1)
//   S3  a question nested three deep where it is asked, with gathers (A3)
//   S4  one question asked from two places, by two characters (A3's cost)
//   S5  conversations that just end, next to one cut short (A2, D5)
//   S6  the game picks a conversation: priority lists, a standoff that steps aside once
//       played, one conversation answering three different events (A4, D3)
//   S7  an argument between two characters while the player watches, a third interrupts,
//       one shared continuation after the pick
//   S8  barks: shuffled, chosen by state, never changing state, played while a
//       conversation waits (A1, A9)
//   S9  a per-visit count read outside the visit: the board shows a price that depends on
//       haggling at the stall (A6)
//   S10 cross-level characters and state: Pip from the harbour, Wren from the market,
//       story-wide coins; Pip answers differently here than at the harbour
//   S11 props: a gate and a notice board that never speak but answer events (D4)
//   S12 items: the fair adds its own item kind; "bought a lantern" is not "has a lantern"
//       (A10, writer Q4)
//   S13 an option the player can see but not afford yet (A8)
//   S14 cues on spoken lines, and text effects inside a line: a pause, emphasis (D2, D8)
//   S15 a game event of this level only, which can arrive mid-conversation (D6)
//   S16 a fallback when nothing is left to ask, and an event with nothing to say (A2, D5)
//   S17 translation: plurals, a sentence built from parts (glue)
//   S18 a place that is also a conversation: the stall (D7)
//
// Speaker lines use the common ink convention "Name: text", with the cue as a line tag.
// Inline effects use markup the host would parse ([pause=0.5], [em]...[/em]); ink prints
// them as text.

# title: The Lantern Fair
# author: kreate design samples

// Story-wide state, shared with the harbour (01) and the market (02).                  S10
VAR coins = 8
VAR pip_tip_taken = false       // set at the harbour
VAR sided_with_wren = false     // set at the market

// The fair's own state.
LIST Goods = herring, ribbon            // the story-wide item kind
LIST FairGoods = lantern                // S12: the fair adds an item of its own
VAR carrying = (ribbon)                 // the host mirrors the inventory
VAR lanterns_bought = 0
VAR permit_feud = 0
VAR laughed_at_tam = false
VAR promised_wave = false
VAR fireworks_seen = false
VAR wish_pinned = false
VAR asked_tonight_this_visit = false    // S1: ink has no "once per visit"
VAR haggles_this_visit = 0              // S9

EXTERNAL give_item(item)
EXTERNAL take_item(item)

-> DONE     // the game starts every run; nothing plays at load

// ---------------------------------------------------------------------------
// Host calls and formulas
// ---------------------------------------------------------------------------

=== function give_item(item) ===
~ carrying += item

=== function take_item(item) ===
~ carrying -= item

// S9: the price depends on this visit's haggling, but the board reads it from anywhere.
=== function lantern_price() ===
~ return MAX(3 - haggles_this_visit, 1)

=== function quarrel_ready() ===
~ return permit_feud >= 2 && not quarrel

// ---------------------------------------------------------------------------
// Events: one knot per event and target (the host's ChoosePathString)
// ---------------------------------------------------------------------------

// S6: talking to Fenn or to Ada, or walking through the gate, can start the quarrel.
=== talk_fenn ===
{
    - quarrel_ready(): -> quarrel
    - not fenn_intro: -> fenn_intro
    - else: -> fenn_stall
}

=== talk_ada ===
{ quarrel_ready():
    -> quarrel
}
-> ada_gate

// S11: the gate never speaks; the game reports the player walking through.
=== enter_gate ===
{
    - quarrel_ready(): -> quarrel
    - enter_gate == 1:
        The gate was two poles and a rope of paper lanterns. Beyond it, the square glowed.
    - fireworks_seen:
        The fair was emptying toward the harbour.
}
-> DONE     // S16: later walks through the gate have nothing to say

=== near_tam ===
-> tam_bark

=== talk_tam ===
-> tam_show

=== talk_coll ===
-> coll_tent

=== talk_pip ===
-> pip_at_fair

=== talk_wren ===
-> wren_at_fair

// S11, S12: the game reports an item used on a prop.
=== use_lantern_on_board ===
-> board

// S15: a game event of this level only. It can arrive while a conversation waits.
=== fireworks ===
-> fireworks_show

// ---------------------------------------------------------------------------
// Fenn's lantern stall (S18: a place and a conversation at once)
// ---------------------------------------------------------------------------

=== fenn_intro ===
Fenn: Lanterns! Paper lanterns, one wish each! # cue: bright
Fenn: You're new. Everyone's new at the fair, I suppose. # cue: warm
-> fenn_stall.visit

=== fenn_stall ===
= visit
~ asked_tonight_this_visit = false
~ haggles_this_visit = 0
// S2: the greeting plays once per visit; the second visit greets differently.
{ fenn_stall.visit > 1:
    Fenn: Back again? The good ones are going. # cue: sly
- else:
    Fenn: Take your time. Every lantern is different, if you look closely. # cue: warm
}
- (menu)
// S1, S13: every time, shown even when the player can't pay.
+   [Buy a lantern for {lantern_price()} {lantern_price() == 1:coin|coins} #available: {coins >= lantern_price()}]
    { coins < lantern_price():
        Fenn: You're short, love. Haggle, or come back richer. # cue: kind
        -> menu
    }
    ~ coins -= lantern_price()
    ~ lanterns_bought++
    ~ give_item(lantern)
    // S17: a sentence built from parts.
    You paid {lantern_price()} {lantern_price() == 1:coin|coins}<>
    { coins == 0:
        <>, your last.
    - else:
        <> and kept {coins}.
    }
    { lanterns_bought == 3:
        Fenn: Three! That's the last of the white ones. Stall's closed. # cue: bright
        -> DONE     // S5: the conversation ends by itself
    }
    -> menu
// S1, S9: every time while it works, counted per visit.
+   {haggles_this_visit < 2} [Haggle]
    ~ haggles_this_visit++
    Fenn: {haggles_this_visit == 1:Fine. {lantern_price()} coins.|[em]Fine.[/em] {lantern_price()}, and not a copper less.} # cue: sly
    ~ permit_feud++     // S6: haggling makes Fenn grumble about the permit later
    -> menu
// S1: once per visit.
+   {not asked_tonight_this_visit} [Ask what's on tonight]
    ~ asked_tonight_this_visit = true
    Fenn: Tam's puppets at nine, fireworks at the last bell, and Ada counting lanterns all night. # cue: dry
    -> menu
// S1, S3: once in the story; the question goes three deep where it is asked.
*   [Ask about her brother]
    Fenn: Tobin? He keeps the lighthouse. Or the lighthouse keeps him. # cue: hurt
    * *     [Ask if he'll come tonight]
            Fenn: He never comes. He watches the lanterns go up from the gallery.
            // S14: a cue on the line and a pause inside it.
            * * *   [Say you'll wave to him]
                    ~ promised_wave = true
                    Fenn: ...[pause=0.5] He'd like that. Don't tell him I said so. # cue: warm
            * * *   [Say nothing]
                    Fenn: Mm.
            - - -   Fenn: Anyway.
    * *     [Change the subject]
    - -     -> lights_question("Fenn") ->     // S4: Coll asks the same question
    -> menu
// S1: the exit must never vanish.
+   [Leave]
    Fenn: Mind the candles. # cue: warm
    -> DONE     // S5: cut short

// ---------------------------------------------------------------------------
// Asked from two places (S4)
// ---------------------------------------------------------------------------

=== lights_question(who) ===
*   [Ask why the lanterns are all white]
    {who}: So the sky can colour them. # cue: knowing
*   [Ask where the lanterns go]
    {who}: Out to sea. Sailors count them for luck. # cue: knowing
+   ->
    // S16: nothing left to ask; the run goes on without a question.
    You had nothing more to ask about the lanterns.
- ->->

// ---------------------------------------------------------------------------
// The permit quarrel (S6, S7)
// ---------------------------------------------------------------------------

=== quarrel ===
# scene: quarrel
Ada stepped in front of Fenn's stall, a rolled permit in her fist.
Ada: Your permit says six lanterns. I count forty. # cue: stern
Fenn: The permit says "six rows". Read it again. # cue: sly
Ada: Rows. Of course it does. # cue: cold
*   [Side with Fenn]
    Fenn: See? Even the newcomer can read. # cue: bright
    Ada: Stay out of it. # cue: cold
*   [Side with Ada]
    Ada: Thank you. Someone here respects paper. # cue: stern
    Fenn: Traitor. And I gave you the good wick, too. # cue: hurt
*   [Watch]
    You kept quiet. They kept going.
    Fenn: Rows. # cue: sly
    Ada: Lanterns. # cue: stern
- Mother Coll's voice came from the tent behind them, low and amused.
Coll: The sky doesn't read permits, children. # cue: amused
~ permit_feud = 0
-> DONE     // S5: the conversation ends by itself

// ---------------------------------------------------------------------------
// Ada at the gate
// ---------------------------------------------------------------------------

=== ada_gate ===
{ ada_gate == 1:
    Ada: Gate closes at the last firework. Not a minute after. # cue: stern
- else:
    Ada: Still here? # cue: dry
}
// S12: she knows what was bought, not what is carried.
{ lanterns_bought > 0 && not (carrying ? lantern):
    Ada: You bought a lantern. Where is it? # cue: suspicious
}
- (menu)
*   [Ask about the permit]
    Ada: Fenn's permit is a work of fiction. # cue: cold
    ~ permit_feud++
    -> menu
+   {fireworks_seen} [Ask if the gate is closing]
    Ada: Soon. Say your goodbyes. # cue: dry
    -> menu
+   [Leave]
    -> DONE

// ---------------------------------------------------------------------------
// Tam the puppeteer: barks (S8) and a show
// ---------------------------------------------------------------------------

// S8: the game plays a bark in its own flow, even while a conversation waits. A bark only
// speaks: it must never change state. It should not repeat back to back.
=== tam_bark ===
{ laughed_at_tam:
    Tam: {~Oh. The critic.|Back for more laughs?|The dragon is [em]not[/em] funny.} # cue: sulky
- else:
    Tam: {~Puppets! Two coins a show!|The dragon bites at nine!|Come and see the moon fall in love!} # cue: booming
}
-> DONE

=== tam_show ===
{ tam_show > 1:
    Tam: The show's the same as last time. That's what makes it a classic. # cue: proud
}
+   {coins >= 2} [Pay two coins for the show]
    ~ coins -= 2
    The paper moon rose on a stick. The dragon, made of a sock, swallowed it.
    * *     [Laugh]
            ~ laughed_at_tam = true
            Tam: It's a [em]tragedy[/em]. # cue: sulky
    * *     [Clap]
            Tam: Thank you. Thank you. Someone understands. # cue: proud
    - -     -> DONE
+   [Not now]
    -> DONE

// ---------------------------------------------------------------------------
// Mother Coll's tent: visit counts (S2) and the shared question (S4)
// ---------------------------------------------------------------------------

=== coll_tent ===
{ coll_tent:
    - 1: Coll: Sit. Don't touch the cards. # cue: amused
    - 2: Coll: Twice in one night. The cards remember you. # cue: knowing
    - else: Coll: Again? The cards are tired, child. # cue: tired
}
*   [Ask for your fortune]
    Coll: {~You will cross water.|Someone you helped will help you.|A light will answer yours.} # cue: knowing
    { promised_wave:
        Coll: And keep your promises. The sky is watching. # cue: amused
    }
+   [Ask about the lanterns]
    -> lights_question("Coll") ->
+   [Leave]
- -> DONE     // S5: every path ends by itself

// ---------------------------------------------------------------------------
// Visitors from other levels (S10)
// ---------------------------------------------------------------------------

// Pip belongs to the harbour (01). The same character answers differently here.
=== pip_at_fair ===
{ pip_tip_taken:
    Pip: You took my tip about the ferry! Did it work? # cue: eager
- else:
    Pip: Lanterns! Have you got one? I haven't got one. # cue: eager
}
*   {carrying ? lantern} [Give Pip your lantern]
    ~ take_item(lantern)
    Pip: For [em]me[/em]? I'll make the biggest wish. Bigger than the boat. # cue: thrilled
*   {carrying ? ribbon} [Give Pip your ribbon]
    ~ take_item(ribbon)
    Pip: It's not a lantern. But it's red. # cue: shy
+   [Say goodbye]
- -> DONE

// Wren belongs to the market (02). She only remembers whose side you took there.
=== wren_at_fair ===
{ sided_with_wren:
    Wren: My friend from the market. Buy me a lantern and we're even. # cue: warm
- else:
    Wren: I'm not selling tonight. I'm [em]looking[/em]. # cue: sharp
}
-> DONE

// ---------------------------------------------------------------------------
// The notice board (S9, S11, S12)
// ---------------------------------------------------------------------------

=== board ===
// S9: which visit's haggling sets this price?
The notice board read: LANTERNS, {lantern_price()} {lantern_price() == 1:COIN|COINS}. NO OPEN FLAMES.
*   {carrying ? lantern} [Pin a wish to the board]
    ~ take_item(lantern)
    ~ wish_pinned = true
    You tied the lantern to a nail. It turned slowly in the wind.
+   [Leave it]
- -> DONE

// ---------------------------------------------------------------------------
// The fireworks (S15)
// ---------------------------------------------------------------------------

=== fireworks_show ===
~ fireworks_seen = true
The first rocket went up over the harbour with a thump you felt in your teeth.
{ promised_wave:
    You waved at the lighthouse. Far off, a lamp blinked twice.
}
{ fenn_stall:
    Fenn: There they go. Every year I think I'll be tired of it. # cue: warm
}
{ wish_pinned:
    Your lantern on the board flared once[pause=1.0] and went out.
}
-> DONE
