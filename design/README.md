# Design samples

> The language reference is [spec.md](spec.md). The eight rounds of experiments that led to
> it, with these samples translated into each, are in [explorations/](explorations/README.md).
> [report-final.html](explorations/report-final.html) shows every sample as ink, as round 2's
> cards design and in the final design, side by side. The samples in the final design are in
> [samples/](../samples/README.md).

Four ink stories to compare and judge candidate designs of kreate's language: rewrite each
one in a candidate syntax and compare the results. They go from simple to complex and are
deliberately different in kind:

| Sample | Kind | Lines | What it stresses |
|---|---|---|---|
| [01_last_ferry.ink](01_last_ferry.ink) | Linear conversation | ~100 | Prose, choices, weave, glue, inline alternatives |
| [02_market_days.ink](02_market_days.ink) | Numeric game loop | ~225 | Variables, logic, functions, tunnels, divert targets, host calls |
| [03_lighthouse_night.ink](03_lighthouse_night.ink) | World simulation | ~280 | Lists as state, threads assembling choices, world ticks |
| [04_lantern_fair.ink](04_lantern_fair.ink) | Game-driven level | ~380 | Runs started by game events, several characters, barks, the weak spots of Screenplay+ Stage |

All four compile without errors or warnings with ink v1.2.1 (inklecate's compiler, via
`inkz-reference/tools/ink_harness`), and every ending has been played. Sample 2 calls the
external `play_sound`, so the host must bind it or allow ink fallbacks.

Sample 4 is not read from the top: the game starts every run. ink has no events, so each
event and target is a knot the host starts with `ChoosePathString`. Barks and the fireworks
run in flows of their own while a conversation waits.
[04_lantern_fair.actions](04_lantern_fair.actions) plays the level the way a game would,
including a save and load while a menu waits. Every run is played in it, but not every
branch: siding with Fenn or Ada, clapping, the stall selling out, the ribbon and the pinned
wish are left unplayed.

Sample 4 was written for the round-6 review
([explorations/round6-review/REVIEW.md](explorations/round6-review/REVIEW.md)). Its header
lists 18 weak spots of Screenplay+ Stage, `S1` to `S18`, each with the review item it
tests. The text marks each one with `// S<n>`. A candidate design should be judged by how
plainly it writes each of them.

## Feature coverage

`●` main focus, `○` also used.

| Feature | 01 | 02 | 03 | 04 |
|---|:-:|:-:|:-:|:-:|
| Plain text, line and block comments | ● | ○ | ○ | ○ |
| Tags: global, knot, line, choice | ● | ○ | ○ | ● |
| Dynamic tags (`# coins: {coins}`) | | ● | ● | ● |
| Knots, stitches, first stitch as default | ● | ○ | ○ | ○ |
| Diverts: local, dotted, same-line | ● | ○ | ○ | ○ |
| `-> END`, `-> DONE` | ● | ○ | ● | ● |
| Glue `<>` | ● | | ○ | ○ |
| Choices: once-only `*`, sticky `+` | ● | ● | ● | ● |
| Choice text `[]` suppressed or mixed | ● | ○ | ○ | ● |
| Conditional choices | ● | ● | ● | ● |
| Fallback choice `* ->` | ● | | | ● |
| Nested weave, gathers | ● | | | ● |
| Labelled choices and gathers, read counts | ● | ○ | ● | ● |
| Inline alternatives `{a\|b}` `{&}` `{!}` `{~}` | ● | | | ● |
| Multiline alternatives: stopping, cycle, shuffle, once | | ● | ○ | |
| Inline conditional text `{x: a\|b}` | ● | ● | ● | ● |
| `VAR` (int, float, bool, string, divert target), `CONST`, `temp` | | ● | ○ | ○ |
| Arithmetic, `mod`, int/float mixing, `++` `+=` | | ● | ○ | ○ |
| Strings: concatenation, `?` substring | | ● | | |
| Boolean logic `and` `or` `not` `&&` | | ● | ○ | ○ |
| if, if/else, else-if chain, switch with `else` | | ● | ● | ● |
| Functions: return value, prints text, inline call | | ● | ● | ○ |
| `ref` parameters, recursion | | ● | ● | |
| Knot parameters, divert-target parameters | | ● | ● | ○ |
| Tunnels: plain, with parameters, chained, `->-> target` | | ● | ○ | ○ |
| `EXTERNAL` with ink fallback | | ● | | ● |
| Built-ins: `RANDOM`, `SEED_RANDOM`, `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT` | | ● | ○ | ○ |
| `TURNS`, `TURNS_SINCE`, `CHOICE_COUNT` | ○ | ● | ● | |
| `LIST`: initial and explicit values, as state machine, set, knowledge chain | | | ● | ○ |
| List operators: `+=` `-=` `++` `+ 1` `?` `!?` `has` `hasnt` `^` `<` `>=` | | | ● | ○ |
| `LIST_COUNT/MIN/MAX/ALL/INVERT/RANGE/RANDOM/VALUE`, `Room(n)` | | | ● | |
| Items from several lists in one value | | | ○ | ○ |
| Threads `<-`: with parameters, return-point diverts, inside conditionals | | | ● | |
| Tunnels called from thread choices | | | ● | |
| Runs started by the host (`ChoosePathString`) as game events | | | | ● |
| Several flows: barks and events while a choice waits | | | | ● |
| Save and load while a choice waits | | | | ● |

**Left out on purpose (about 10-15% of ink):**

- `INCLUDE`: it needs several files.
- Runtime API features in 01-03: multiple flows, save/load, variable observers, evaluating
  functions from the game. Sample 4 uses `ChoosePathString`, flows and save/load, from
  its actions file.
- Unicode identifiers.
- Edge cases of whitespace and newline trimming.
- Compiler diagnostics.

The inkz fixtures cover all of these (`misc/include`, `multiflow/`, `bindings/`,
`newlines/`, `ground_truth/diagnostics/`).

## Ink quirks found while writing these

These are worth deciding on deliberately in kreate:

- **One namespace** for knots, list items, variables and parameters. `LIST Room = kitchen`
  plus a knot `=== kitchen ===` is an error, and so is a parameter named `room` when there is
  a knot `room`. Sample 3 had to rename its knots to `in_kitchen` and so on.
- **Divert-target variables** are passed as `then`, not `-> then` (`-> then` is an error),
  but are declared as `-> then` in the parameter list.
- **Stray blank lines** appear in two cases:
  - a tag-only line directly before a multiline `{ ... }` block;
  - a one-line `{ cond: -> knot }`.

  Each emits an empty `"\n"` line, so you have to know the whitespace rules.
- **A multiline alternative inside a sentence** (`{who} {shuffle: - a - b} up to me.`) breaks
  the sentence into separate lines.
- **`TURNS_SINCE(-> label)`** is 0 for the rest of the turn in which the label was visited.
  Inside a choice's own body it is always 0.
- **A choice with no text of its own prints an empty line.** `+ [Leave]` followed only by
  `-> DONE`, a choice whose body starts with a tunnel call, and a knot that starts with a
  false one-line conditional each emit `""` (sample 4: Ada's Leave, Coll's lantern
  question, Tam's show).
- **List items print as their identifier** (`oil_can`), so readable names need a mapping
  function.

## Shortlist: ten interesting examples in inkz-reference

Paths are relative to `inkz-reference/`.

1. `test/fixture/crime_scene.ink` (342 lines): inkle's long example. Lists as knowledge
   chains and item states, threads that inject choices, tunnels, deep weave with labels and
   `TURNS_SINCE`. The richest single story.
2. `test/fixture/simple_taster_tutorial.ink`: pure weave. Three levels of nested choices and
   gathers, `[]` suppression, glue.
3. Tower of Hanoi (`reference/ink/Documentation/WritingWithInk.md`, "Example: Tower of
   Hanoi"): lists as a data structure, `ref` parameters, a stitch with parameters run as
   threads to generate choices.
4. "Uses of threads" hub (same document): characters present in a room add their
   conversations as threads, with an explicit return to the main flow.
5. `test/fixture/api/tour.ink`: the host-facing surface in one file. Globals, a list,
   `EXTERNAL`, tags on lines, choices and knots, functions, a knot with parameters.
6. `test/fixture/original/runtime/sequences/all_sequence_types.ink`: every kind of
   alternative (once, stopping, cycle, shuffle, shuffle stopping, shuffle once).
7. `test/fixture/original/runtime/diverts/complex_tunnels.ink` with
   `tunnel_onwards_divert_override.ink`: chained tunnels with parameters, `->-> target`.
8. `test/fixture/original/runtime/knots/knot_stitch_gather_counts.ink`: visit counts of
   knots, stitches and gathers in loops driven by tunnels.
9. `test/fixture/original/runtime/logic/print_num.ink`: number to English words. Recursive
   functions, switches, integer arithmetic, functions that print text.
10. `test/fixture/original/runtime/multiflow/multi_flow_save_load_threads.ink`: several flows
    with threads with parameters. It shows that the runtime model (flows, save/load) shapes
    the language.

## Inventory: all samples and tests in inkz-reference

There are 342 `.ink` files. ink's own suite, `reference/ink/tests/Tests.cs`, has 179 C#
tests with the ink inline; inkz mirrors most of them as the 169 files under
`test/fixture/original/`. `reference/ink/Documentation/WritingWithInk.md` has the
documented examples (Tower of Hanoi, crime scene, threads hub, nested conversation).
Generated swarm cases under `zig-out/swarm/` (~36k) and the 5000-line generated benchmark
`test/fixture/bench/generated.ink` are machine-made, so they are not counted as samples.

- `reference/ink/InkTestBed/` (3): `test`, `test_included_file`, `test_included_file2`
- `reference/ink/tests/` (4): `test_included_file`, `test_included_file2`, `test_included_file3`, `test_included_file4`
- `test/differential/` (5): `acceptance`, `match`, `structure`, `timeout`, `transcript`
- `test/fixture/` (2): `crime_scene`, `simple_taster_tutorial`
- `test/fixture/api/` (2): `limits`, `tour`
- `test/fixture/bench/` (1): `generated`
- `test/fixture/original/player/` (7): `error_and_exceptions`, `flow`, `functions`, `ink_error`, `ink_list_roundtrip`, `variable_observation`, `variables`
- `test/fixture/original/runtime/bindings/` (5): `external_binding`, `game_ink_back_and_forth`, `lookup_safe_or_not`, `lookup_safe_or_not_with_post_glue`, `variable_observer`
- `test/fixture/original/runtime/booleans/` (10): `false_plus_false`, `list_hasnt`, `not_one`, `not_true`, `three_greater_than_one`, `true`, `true_equals_one`, `true_plus_one`, `true_plus_true`, `two_plus_true`
- `test/fixture/original/runtime/builtins/` (11): `floor_ceiling_and_casts`, `read_count_across_callstack`, `read_count_across_threads`, `read_count_dot_separated_path`, `read_count_variable_target`, `turns`, `turns_since`, `turns_since_nested`, `turns_since_with_variable_target`, `visit_count_bug_due_to_nested_containers`, `visit_counts_when_choosing`
- `test/fixture/original/runtime/callstack/` (2): `callstack_evaluation`, `clean_callstack_reset_on_path_choice`
- `test/fixture/original/runtime/choices/` (18): `choice_count`, `choice_diverts_to_done`, `choice_thread_forking`, `choice_with_brackets_only`, `conditional_choices`, `default_choices`, `default_simple_gather`, `fallback_choice_on_thread`, `gather_choice_same_line`, `has_read_on_choice`, `logic_in_choices`, `non_text_in_choice_inner_content`, `once_only_choices_can_link_back_to_self`, `once_only_choices_with_own_content`, `should_not_gather_due_to_choice`, `state_rollback_over_default_choice`, `sticky_choices_stay_sticky`, `various_default_choices`
- `test/fixture/original/runtime/conditions/` (5): `all_switch_branches_fail_is_clean`, `conditionals`, `else_branches`, `empty_multiline_conditional_branch`, `trivial_condition`
- `test/fixture/original/runtime/diverts/` (15): `basic_tunnel`, `compare_divert_targets`, `complex_tunnels`, `divert_in_conditional`, `divert_targets_with_parameters`, `divert_to_weave_points`, `done_stops_thread`, `path_to_self`, `same_line_divert_is_inline`, `tunnel_onwards_after_tunnel`, `tunnel_onwards_divert_after_with_arg`, `tunnel_onwards_divert_override`, `tunnel_onwards_to_variable_divert_target`, `tunnel_onwards_with_param_default_choice`, `tunnel_vs_thread_behaviour`
- `test/fixture/original/runtime/evaluation/` (10): `arithmetic`, `basic_string_literals`, `evaluating_function_variable_state_bug`, `evaluating_ink_functions_from_game`, `evaluating_ink_functions_from_game_2`, `evaluation_stack_leaks`, `factorial_by_reference`, `factorial_recursive`, `increment`, `literal_unary`
- `test/fixture/original/runtime/extra/` (2): `arithmetic_2`, `list_comparison`
- `test/fixture/original/runtime/glue/` (5): `implicit_inline_glue`, `implicit_inline_glue_b`, `implicit_inline_glue_c`, `left_right_glue_matching`, `simple_glue`
- `test/fixture/original/runtime/knots/` (4): `knot_do_not_gather`, `knot_stitch_gather_counts`, `knot_thread_interaction`, `knot_thread_interaction_2`
- `test/fixture/original/runtime/lists/` (9): `contains_empty_list_always_false`, `empty_list_origin`, `empty_list_origin_after_assignment`, `list_basic_operations`, `list_mixed_items`, `list_random`, `list_range`, `list_save_load`, `more_list_operations`
- `test/fixture/original/runtime/logic/` (4): `logic_lines_with_newlines`, `multiline_logic_with_glue`, `nested_pass_by_reference`, `print_num`
- `test/fixture/original/runtime/misc/` (11): `empty`, `end`, `end2`, `end_of_content`, `escape_character`, `hello_world`, `identifiers_can_start_with_number`, `include`, `nested_include`, `quote_character_significance`, `whitespace`
- `test/fixture/original/runtime/misc/includes/` (4): `included_file`, `included_file_2`, `included_file_3`, `included_file_4`
- `test/fixture/original/runtime/multiflow/` (2): `multi_flow_basics`, `multi_flow_save_load_threads`
- `test/fixture/original/runtime/newlines/` (6): `newline_at_start_of_multiline_conditional`, `newline_consistency_1`, `newline_consistency_2`, `newline_consistency_3`, `newlines_trimming_with_func_external_fallback`, `newlines_with_string_eval`
- `test/fixture/original/runtime/sequences/` (6): `all_sequence_types`, `blanks_in_inline_sequences`, `empty_sequence_content`, `gather_read_count_with_initial_sequence`, `leading_newline_multiline_sequence`, `shuffle_stack_muddying`
- `test/fixture/original/runtime/strings/` (4): `string_constants`, `string_contains`, `string_type_coercion`, `strings_in_choices`
- `test/fixture/original/runtime/tags/` (4): `tags`, `tags_dynamic_content`, `tags_in_choice`, `tags_in_seq`
- `test/fixture/original/runtime/threads/` (4): `multi_thread`, `thread_done`, `thread_in_logic`, `top_flow_terminator_should_not_kill_thread_choices`
- `test/fixture/original/runtime/variables/` (15): `const`, `multiple_constant_references`, `set_non_existant_variable`, `temp_global_conflict`, `temp_not_found`, `temp_usage_in_options`, `temporaries_at_global_scope`, `variable_declaration_in_conditional`, `variable_divert_target`, `variable_get_set_api`, `variable_pointer_ref_from_knot`, `variable_swap_recurse`, `variable_tunnel`, `warn_variable_not_found_1`, `warn_variable_not_found_2`
- `test/fixture/original/runtime/weaves/` (6): `conditional_choice_in_weave`, `conditional_choice_in_weave_2`, `unbalanced_weave_indentation`, `weave_gathers`, `weave_options`, `weave_within_sequence`
- `test/fixture/runtime/weaves/` (1): `trailing_gather_loop`
- `test/ground_truth/` (2): `save_choice_indices`, `smoke`
- `test/ground_truth/audit/` (22): `errors_divert_to_non_target`, `errors_end_of_content`, `errors_runtime_values`, `errors_unfinished_tunnel`, `evaluate_function_side_effects`, `function_output_trimming`, `host_events`, `integer_and_float_fidelity`, `labels_per_knot`, `lines_and_glue_lookahead`, `list_auto_numbering`, `many_temps`, `observers_batched`, `random_range_limits`, `random_seed_and_sequence`, `save_choices_and_seed`, `save_divert_target`, `save_long_string`, `unicode_paths`, `visits_count_start_only`, `visits_function_return`, `visits_on_divert_into_nested`
- `test/ground_truth/diagnostics/` (79): `ambiguous_three`, `argument_conflict`, `author_warning`, `author_warning_blank`, `builtin_counts`, `builtin_list_counts`, `condition_reparsed`, `constant_redefined`, `constant_redefined_twice`, `divert_prefixes`, `divert_target_argument`, `divert_target_arguments`, `divert_target_misuse`, `divert_target_ref_flow`, `divert_target_uses`, `duplicate_argument`, `duplicate_knot`, `duplicate_label`, `duplicate_list_item`, `duplicate_list_literal_item`, `external_argument_count`, `flow_no_parameters`, `function_call_target`, `function_has_choice`, `function_has_divert`, `function_has_stitch`, `function_misuse`, `generation_ambiguous_item`, `generation_builtin_count`, `generation_builtin_integer`, `generation_divert_parameter`, `generation_duplicate_external`, `generation_list_from_values`, `generation_list_item`, `generation_ref_argument`, `generation_ref_read_count`, `generation_then_warning`, `include_missing`, `include_no_newline`, `include_no_newline_b`, `increment_not_found`, `increment_sub_expression`, `knot_recovery_peeks`, `label_conflict`, `list_item_dotted`, `loose_end_first_stitch`, `loose_end_notes`, `loose_end_tunnel`, `loose_end_tunnel_note`, `loose_end_warning`, `loose_end_with_reference_error`, `name_conflict`, `name_conflicts`, `negated_expressions`, `negated_literal`, `nested_choice_with_reference_error`, `not_a_function_path`, `one_error_per_target`, `read_count_called`, `read_count_dotted`, `read_count_instead`, `read_count_not_found`, `read_count_variable`, `redeclared`, `ref_arguments`, `reserved_keyword`, `reserved_knot`, `reserved_variable`, `return_outside_function`, `scope_after_errors`, `scope_string_in_thread`, `scope_warning_then_error`, `stitch_function`, `turns_since_missing`, `turns_since_no_arrow`, `unclosed_brace`, `unknown_divert`, `variables`, `wrong_argument_count`
- `test/ground_truth/swarm/` (12): `divert_variable_counts`, `divert_variable_holds_number`, `divert_variable_holds_value`, `list_item_names`, `list_origin_repeats`, `operation_not_for_int`, `operation_not_for_type`, `pop_unexpected`, `ref_contexts`, `thread_counter_after_end`, `thread_previous_pointer`, `turns_since_of_value`
- `test/lowering/` (22): `builtins`, `choices`, `conditionals`, `counts`, `diverts`, `empty_choices`, `end_calls`, `externals`, `functions`, `functions_text`, `lists`, `loose_ends`, `parameters`, `references`, `scientific_floats`, `sequences`, `strings`, `tags`, `text`, `tunnels`, `variables`, `weave`
- `test/snapshots/parser/` (11): `conditionals`, `content`, `diverts`, `expressions`, `inline_logic`, `knots`, `logic`, `resilience`, `sequences`, `top_level`, `weave`
- `test/swarm_regressions/` (7): `host-3672`, `host-4051`, `host-69`, `mutate-143492`, `mutate-67029`, `save-106`, `save-19879`
