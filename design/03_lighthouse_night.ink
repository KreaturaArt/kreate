// 03_lighthouse_night.ink: level 3, a world model with lists and threads.
//
// A small simulation: rooms, two characters who move on their own, a tide
// that cycles, items, and knowledge that builds up. Choices are not written
// per scene: threads collect them from the room, the people in it and the
// exits, and the world advances one step per turn.
// Covers: LIST (initial values, explicit values, list as state machine, as
// set, as knowledge chain, items of several lists in one variable), list
// operations (+= -= ++ + int, mixed-list union, ? !? has hasnt ^, == < >=, empty list ()),
// LIST_COUNT LIST_MIN LIST_MAX LIST_ALL LIST_INVERT LIST_RANGE LIST_RANDOM
// LIST_VALUE, Name(n) casts, functions over lists (ref, recursion), threads
// (<- with parameters and divert-target return points, in conditionals,
// -> DONE), tunnels called from thread choices, switch on list values,
// TURNS, TURNS_SINCE on labels, choice labels in other knots, dynamic tags.

LIST Room = kitchen, stairs, lamp_room, gallery
LIST Person = Mara, Tobin
LIST Item = matches, oil_can, logbook, spyglass
LIST Lamp = (dark), lit, bright
LIST Tide = low = 1, rising = 2, high = 3, falling = 4
LIST Clue = heard_bell, saw_ship, ship_signalling, ship_drifting

VAR here = kitchen
VAR mara_at = lamp_room
VAR tobin_at = kitchen
VAR tide = low
VAR carrying = (matches)
VAR kitchen_holds = (oil_can, logbook)
VAR gallery_holds = (spyglass)
VAR known = ()
VAR told = ()

~ SEED_RANDOM(7)
-> intro

// ---------------------------------------------------------------------------
// The world model
// ---------------------------------------------------------------------------

=== function pop(ref list) ===
~ temp first = LIST_MIN(list)
~ list -= first
~ return first

// Moves one item between two places (any list variables).
=== function take(ref from, ref into, thing) ===
~ from -= thing
~ into += thing

// Learning a clue also learns every clue before it in the chain.
=== function learn(clue) ===
~ temp chain = LIST_ALL(clue)
~ known += LIST_RANGE(chain, LIST_MIN(chain), clue)

=== function knows(clue) ===
~ return known ? clue

=== function knows_only_up_to(clue, not_yet) ===
~ return known ? clue && known hasnt not_yet

=== function people_in(place) ===
~ temp found = ()
{ mara_at == place:
    ~ found += Mara
}
{ tobin_at == place:
    ~ found += Tobin
}
~ return found

// Prints "Mara", "Mara and Tobin", ... by recursion over a list.
=== function list_people(people) ===
~ temp first = pop(people)
{first}<>
{ LIST_COUNT(people):
    - 0: ~ return
    - 1: <> and <>
    - else: <>, <>
}
~ list_people(people)

=== function room_name(place) ===
{ place:
    - kitchen: kitchen
    - stairs: stairwell
    - lamp_room: lamp room
    - gallery: gallery
}

=== function advance_world() ===
~ tide = Tide(LIST_VALUE(tide) mod LIST_COUNT(LIST_ALL(Tide)) + 1)
{ Lamp == dark:
    ~ mara_at = lamp_room
- else:
    ~ mara_at = LIST_RANDOM((lamp_room, gallery))
}
~ tobin_at = LIST_RANDOM(LIST_ALL(Room) - lamp_room)
{ tide == high && knows(saw_ship) && not knows(ship_signalling):
    ~ learn(ship_signalling)
}

// ---------------------------------------------------------------------------
// The turn loop: advance the world, then enter the current room.
// ---------------------------------------------------------------------------

=== intro ===
The storm had been building since noon. Mara had gone up to the lamp hours ago. # scene: intro
-> enter_room

=== turn ===
~ advance_world()
{
    - knows(ship_drifting) && told ? Mara && Lamp == bright: -> rescue
    - TURNS() >= 24: -> dawn
}
-> enter_room

=== enter_room ===
{ here:
    - kitchen: -> in_kitchen
    - stairs: -> in_stairs
    - lamp_room: -> in_lamp_room
    - gallery: -> in_gallery
}

// Each room offers its own choices, plus those of the threads it gathers in.
=== in_kitchen ===
The kitchen{tide >= high:, loud with rain against the shutters}. # location: {here}
<- people_present(kitchen, -> turn)
<- exits(kitchen, -> turn)
*   {kitchen_holds ? oil_can} [Take the oil can]
    ~ take(kitchen_holds, carrying, oil_can)
    It sloshed, half full.
    -> turn
+   {kitchen_holds has logbook} [Read the logbook]
    {stopping:
        - Mara's hand: lamp lit at dusk, every night for eleven years.
        - Tonight's entry was blank.
        - I closed the logbook.
    }
    -> turn
-> DONE

=== in_stairs ===
{stopping:
    - The stairs wound up into the dark. # location: {here}
    - The stairs again. Eighty-one steps. # location: {here}
}
<- people_present(stairs, -> turn)
<- exits(stairs, -> turn)
*   (listened) [Listen]
    Under the wind, faintly: a bell. Out at sea.
    ~ learn(heard_bell)
    -> turn
-> DONE

=== in_lamp_room ===
The lamp room. # location: {here} # lamp: {Lamp}
{ Lamp:
    - dark: The great lens sat dark and cold.
    - lit: The great lens turned, throwing a thin beam.
    - bright: The great lens blazed out over the water.
}
<- people_present(lamp_room, -> turn)
<- exits(lamp_room, -> turn)
*   {Lamp == dark && carrying ? matches} [Light the lamp]
    -> light_lamp ->
    -> turn
+   {Lamp == lit && carrying has oil_can} [Fill the reservoir]
    -> light_lamp ->
    -> turn
-> DONE

=== in_gallery ===
The gallery. The wind tried to peel me off the rail. # location: {here}
<- people_present(gallery, -> turn)
<- exits(gallery, -> turn)
*   {gallery_holds ? spyglass} [Pick up the spyglass]
    ~ take(gallery_holds, carrying, spyglass)
    -> turn
+   (look) {carrying ? spyglass} [Look out to sea{TURNS_SINCE(-> look) == 0: again}]
    {
        - Lamp < lit: Only darkness and spray.
        - knows(ship_signalling):
            The ship was drifting toward the rocks.
            ~ learn(ship_drifting)
        - knows(heard_bell):
            There: a ship, riding low. Its bell had carried this far.
            ~ learn(saw_ship)
        - else: Black waves, catching the beam.
    }
    -> turn
-> DONE

// A tunnel: the lamp advances one state, wherever it is called from.
=== light_lamp ===
~ Lamp++
{ Lamp:
    - lit: The wick caught. The lens began to turn.
    - bright:
        ~ carrying -= oil_can
        I poured in the oil. The beam doubled.
}
->->

// ---------------------------------------------------------------------------
// Threads: choices gathered from whoever and whatever is here.
// ---------------------------------------------------------------------------

=== exits(from, -> then) ===
~ temp up = Room(LIST_VALUE(from) + 1)
~ temp down = Room(LIST_VALUE(from) - 1)
+   {up} [Go up to the {room_name(up)}]
    ~ here = up
    -> then
+   {down} [Go down to the {room_name(down)}]
    ~ here = down
    -> then

=== people_present(place, -> then) ===
~ temp present = people_in(place)
{ present:
    {list_people(present)} {LIST_COUNT(present) == 1:was|were} here.
}
{ present ? Mara:
    <- talk_to_mara(then)
}
{ present ? Tobin:
    <- talk_to_tobin(then)
}
-> DONE

=== talk_to_mara(-> then) ===
*   {knows_only_up_to(saw_ship, ship_drifting)} [Tell Mara about the ship]
    'A ship? In this?' She looked at the lamp. {Lamp < bright:'Then it needs to be brighter.'|'Then they can see us.'}
    ~ told += Mara
    -> then
*   {knows(ship_drifting) && told !? Mara} [Tell Mara the ship is drifting]
    'Then we keep the light burning,' she said. 'All night.'
    ~ told += Mara
    -> then
+   [Ask Mara what to do]
    { Lamp:
        - dark: 'Light it. Matches are in your pocket.'
        - lit: 'Oil. Kitchen.'
        - bright: 'Watch the sea.'
    }
    -> then

=== talk_to_tobin(-> then) ===
*   [Ask Tobin about the bell]
    'Wreck bell,' he said. 'Means someone's out there.' {in_stairs.listened:I'd heard it too.}
    ~ told += Tobin
    -> then
*   {carrying ^ (oil_can, spyglass)} [Show Tobin what I was carrying]
    He looked at the {carrying - matches}. 'Busy night.'
    -> then

// ---------------------------------------------------------------------------
// Endings
// ---------------------------------------------------------------------------

=== rescue ===
# ending: rescue
The beam swept the rocks, and the ship turned away from them, slowly, just in time.
{LIST_COUNT(told) == LIST_COUNT(LIST_ALL(Person)):Everyone had known. Everyone had helped.}
-> END

=== dawn ===
# ending: dawn
~ temp everything = known + told
Dawn came grey over the water. The tide was {tide}. In my head: {everything}.
{ known:
    The last thing I had learned: {LIST_MAX(known)}.
}
{ LIST_INVERT(known):
    I never found out about: {LIST_INVERT(known)}.
}
-> END
