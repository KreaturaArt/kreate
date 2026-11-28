// 01_last_ferry.ink: level 1, content, choices and weave.
//
// A short, mostly linear conversation: the kind of script most ink is.
// Covers: text, line and block comments, global/knot/line/choice tags, knots,
// stitches (first stitch as default), local and dotted diverts, glue, choices
// (once-only, sticky, suppressed and mixed [] text, conditional, fallback,
// same-line divert), nested weave with gathers, labelled choices and gathers,
// read counts as conditions, inline alternatives (sequence, cycle, once,
// shuffle), inline conditional text, -> DONE and -> END.

# title: The Last Ferry
# author: kreate design samples

/*
    The harbour at dusk. The player wants to leave the mainland;
    the clerk, the pier and the boat each get a scene.
*/

-> harbour

=== harbour ===
# scene: harbour
The wind came off the water in long, cold breaths. # mood: cold
The last ferry of the day rocked at the end of the pier, {~lamps swinging|horn sighing|ropes creaking}.

- (booth)
A clerk sat behind the glass of the ticket booth{booth > 1:, still}.
*   [Knock on the glass]
    I knocked. The clerk looked up from {booth > 1:the same|a} crossword. # sfx: knock
    -> clerk
*   (wander) [Walk along the pier first]
    -> pier
*   {pier.gulls} [Ask the clerk about the gulls]
    'They know when the boat leaves,' she said. 'Better than the timetable does.'
    -> booth

=== pier ===
= walk
The planks were slick. Somewhere below, the sea talked to itself.
- (look)
*   (gulls) [Watch the gulls]
    Three gulls stood in a row, facing the boat.
    -> look
+   {look < 4} [Listen to the sea]
    {The water slapped the pilings.|Slap. Slap.|The rhythm never changed.}
    -> look
*   ->
    There was nothing more to see out here.
    -> harbour.booth

=== clerk ===
'One crossing?' she said, not quite a question.
*   'One ticket[.'],' I said, 'to the island.'
    'Return?'
    * *     'No.'[] I didn't explain.
            She raised an eyebrow, <>
    * *     'I don't know yet.'
            'Nobody does,' she said, and <>
    - -     slid a paper ticket under the glass.
*   'Is it always this empty?'
    'Only in winter. And autumn. And most of spring.'
    -> clerk
*   {harbour.wander} 'The gulls seem restless.'
    'They always are,' she said, 'before the last boat.'
    -> clerk
-   (paid) The ticket was still warm from the printer. # item: ticket
    -> boarding

=== boarding ===
# scene: boarding
{harbour.wander:I had seen enough of the pier.|I hadn't even looked around.} The gangway {&creaked|groaned} under my feet.
{pier.gulls: Behind me, the gulls lifted off all at once.}
-> deck

= deck
- (rail)
*   [Stand at the rail]
    {!The mainland shrank to a line of lights.|The lights were gone now.}
    -> rail
+   [Go below] -> below
*   {rail > 1} [Watch the island come closer]
    A lighthouse turned slowly in the dark ahead.
    -> arrive

= below
The cabin smelled of diesel and wet wool. A few passengers dozed.
*   [Sit down] I sat, and must have slept. -> arrive
*   [Go back up] -> deck.rail

= arrive
The engines dropped to a murmur. <>
{
    - clerk.paid && deck.rail > 2: I had watched the whole crossing.
    - else: I had missed most of the crossing.
}
The ferry bumped against the island pier.
*   [Step ashore] -> END
*   [Stay on board]
    The crew didn't ask. Nobody ever did.
    -> DONE
