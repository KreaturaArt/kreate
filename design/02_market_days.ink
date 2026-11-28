// 02_market_days.ink: level 2, state, logic and flow control.
//
// A small trading loop over several days: the story is driven by numbers and
// by the host, not by a fixed branch structure.
// Covers: VAR (int, float, bool, string, divert target), CONST, temp,
// arithmetic (+ - * / mod, int/float mixing), comparison and boolean logic,
// string concatenation and substring test (?), ++ and +=, functions (returning,
// text-printing, inline calls, ref parameters, recursion), built-ins (RANDOM,
// SEED_RANDOM, MIN, MAX, INT, FLOOR, FLOAT, TURNS, TURNS_SINCE, CHOICE_COUNT),
// EXTERNAL with an ink fallback, if, if/else, else-if chains, switch with
// constants and else, multiline conditionals, knot parameters, divert targets
// as values and parameters, tunnels (with parameters, chained, ->-> override),
// multiline alternatives (stopping, cycle, shuffle, once), dynamic tags.

CONST DAYS = 3
CONST START_COINS = 20
CONST PEPPER = 1
CONST SAFFRON = 2

VAR day = 1
VAR coins = START_COINS
VAR stock = 3
VAR reputation = 0
VAR weather_mood = 0.5
VAR stall_name = "Wren's Spice Stall"
VAR sold_out_once = false
VAR best_buyer = "nobody"
VAR customers_today = 0
VAR finale = -> poor_ending

EXTERNAL play_sound(name)

~ SEED_RANDOM(42)
-> morning

// ---------------------------------------------------------------------------
// Functions
// ---------------------------------------------------------------------------

// Fallback: used when the host has not bound play_sound.
=== function play_sound(name) ===
~ return

// Returns a value; reads globals.
=== function price_of(spice) ===
~ temp base = 0
{ spice:
    - PEPPER: ~ base = 2
    - SAFFRON: ~ base = 6
    - else: ~ base = 1
}
~ return base + day + INT(weather_mood * 2)

// Changes its caller's variable.
=== function lower(ref amount, by) ===
~ amount = MAX(amount - by, 1)

// Prints text instead of returning a value.
=== function coin_text(n) ===
{ n:
    - 0: no coins
    - 1: one coin
    - else: {n} coins
}

// Recursion: 1 + 2 + ... + n.
=== function triangle(n) ===
{ n <= 0:
    ~ return 0
}
~ return n + triangle(n - 1)

=== function spice_name(spice) ===
~ return "{spice == SAFFRON:saffron|pepper}"

// ---------------------------------------------------------------------------
// The day loop
// ---------------------------------------------------------------------------

=== morning ===
~ play_sound("bell")
~ customers_today = 0
The church bell rang{day > 1: again}. # scene: morning
{ day:
    - 1: The first morning of the fair. I hung the sign: {stall_name}.
    - DAYS: The last morning. The sign had faded in the sun.
    - else: Day {day}. The sign swung in the breeze.
}
{stopping:
    - The square was still empty.
    - A few early stalls were already open.
    - The square was full before I had even unpacked.
}
{ day mod 2 == 0 && not sold_out_once:
    ~ weather_mood = weather_mood + 0.25
    It was warm, and people were in a spending mood.
}
-> next_customer

=== next_customer ===
~ temp roll = RANDOM(1, 3)
{ roll:
    - 1: -> customer("Ned the sailor", 9, -> after_customer)
    - 2: -> customer("Pip", 4, -> after_customer)
    - else: -> customer("Lady Ash", 15, -> after_customer)
}

=== after_customer ===
~ customers_today++
{ customers_today < 2:
    -> next_customer
}
-> evening

=== customer(who, budget, -> when_done) ===
~ temp spice = PEPPER
~ temp offer = price_of(spice)
{shuffle:
    - {who} wandered up to the stall. # customer: {who}
    - {who} drifted over from the next stall. # customer: {who}
    - {who} marched straight up to me. # customer: {who}
}
- (talk)
{ TURNS_SINCE(-> customer.talk) > 2:
    {who} was starting to lose patience.
}
*   [Show the saffron]
    ~ spice = SAFFRON
    ~ offer = price_of(spice)
    -> weigh(2) -> check_stock ->
    'Saffron,' I said. 'Two measures for {coin_text(offer)}.'
    -> talk
*   (haggled) {offer > 2} [Offer a discount]
    ~ lower(offer, 2)
    'For you? {coin_text(offer)}.'
    -> talk
+   {offer <= budget} [Sell the {spice_name(spice)} for {offer}]
    -> check_stock ->
    ~ coins += offer
    ~ stock--
    ~ reputation++
    { offer >= 8:
        ~ best_buyer = who
    }
    {who} paid and left. # coins: {coins}
    -> when_done
*   {CHOICE_COUNT() < 2} [Wave {who} on]
    {who} shrugged and walked off.
    -> when_done
+   [Wait]
    {cycle:
        - I said nothing.
        - I rearranged the jars.
    }
    -> talk

// A tunnel with a parameter.
=== weigh(measures) ===
~ temp ounces = measures * 1.5
I weighed out {measures} {measures == 1:measure|measures} on the brass scale: {ounces} ounces.
->->

// A tunnel that can refuse to return and divert elsewhere instead.
=== check_stock ===
{ stock <= 0:
    ~ sold_out_once = true
    ->-> sold_out
}
->->

=== sold_out ===
I reached for a jar and found the crate empty.
{once:
    - 'Come back tomorrow,' I said.
}
-> evening

=== evening ===
~ temp profit = coins - START_COINS
~ temp average = FLOAT(profit) / day
~ temp summary = "Day " + day + ": " + coins + " coins"
{summary}. # scene: evening
{
    - profit > 10: A good day's work.
    - profit > 0: Not bad.
    - profit == 0: I had broken even.
    - else: I had lost {coin_text(-profit)}.
}
{ average > 0:
    On average I had made {FLOOR(average)} a day.
- else:
    I tried not to think about the average.
}
{ stall_name ? "Spice" && stock < 3:
    ~ stock = MIN(stock + 1, 5)
    I bought more spices from the wholesaler.
}
~ day++
{ day > DAYS:
    {
        - reputation >= 3 or coins >= START_COINS * 2: ~ finale = -> good_ending
        - reputation >= 1: ~ finale = -> fair_ending
    }
    -> finale
}
-> morning

// ---------------------------------------------------------------------------
// Endings
// ---------------------------------------------------------------------------

=== good_ending ===
The fair closed with my name on everyone's lips. Best customer: {best_buyer}.
Bonus for loyalty: {triangle(reputation)} coins. (Turns taken: {TURNS()}.)
{customer.haggled > 1:I had haggled {customer.haggled} times.|I had barely haggled at all.}
-> END

=== fair_ending ===
I went home with {coin_text(coins)} and a sore back.
-> END

=== poor_ending ===
Nobody remembered {stall_name}.
-> END
