//! A menu's options (spec §8.3.2, §8.5.5): which are collected, which greyed, their titles,
//! and an option's history when it is picked.
//!
//! An option is collected when its `needs` lines hold and it isn't used up: once picked in
//! its area's visit, or ever with `once`; never with `again`. A failing `wants` line greys
//! it. Its lines are worked out in written order, and only while they can still change the
//! answer. A `with` line's side cue joins with M4.2: until then its offers are skipped.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const run_module = @import("run.zig");
const rows = @import("rows.zig");
const story_module = @import("story.zig");

const operators = runtime.operators;
const Range = compiler.unit.unit_tables.Range;
const Story = story_module.Story;
const Error = run_module.Error;
const none = state_module.none;

const Collected = enum { hidden, greyed, available };

/// Collects the options among `offers` into the run's menu, each title worked out once: the
/// first fallback collected available, or `none`.
pub fn collect(story: *Story, offers: Range) Error!u32 {
    const tables = &story.linked.tables;
    const run = &story.run;
    run.offered_count = 0;
    run.menu.clear();
    var fallback: u32 = none;
    var collected_count: u32 = 0;
    for (tables.offers[offers.start..][0..offers.count]) |offer| {
        if (offer.kind_of() != .option) continue;
        const record = offer.index;
        const option = tables.options[record];
        const collected = try option_collected(story, record, collected_count, true);
        if (collected == .hidden) continue;
        // `@choice_count()` is the number collected before.
        defer collected_count += 1;
        if (!option.flags.title) {
            // A fallback is never shown: a greyed one can't be taken.
            if (fallback == none and collected == .available) fallback = record;
            continue;
        }
        if (run.offered_count == run.offered.len) return error.OptionLimit;
        var environment = rows.environment_of(story, null);
        environment.choice_count = collected_count;
        const title = try run.menu.title(&environment, option.title);
        run.offered[run.offered_count] = .{
            .option = record,
            .title = title,
            .available = collected == .available,
        };
        run.offered_count += 1;
    }
    assert(run.offered_count <= limits.options_offered_per_step_max);
    return fallback;
}

/// Whether any option among `offers` would be collected (§8.4.1.3): greyed counts.
pub fn would_collect(story: *Story, offers: Range) Error!bool {
    const tables = &story.linked.tables;
    var collected_count: u32 = 0;
    for (tables.offers[offers.start..][0..offers.count]) |offer| {
        if (offer.kind_of() != .option) continue;
        const collected = try option_collected(story, offer.index, collected_count, false);
        if (collected != .hidden) return true;
        collected_count += 1;
    }
    return false;
}

/// Whether option `record` is collected, and greyed: with `greys` false, its `wants`
/// lines aren't worked out, and it counts as available.
fn option_collected(
    story: *Story,
    record: u32,
    collected_count: u32,
    greys: bool,
) Error!Collected {
    story.run.place = .{ .option = record };
    if (used_up(story, record)) return .hidden;
    const tables = &story.linked.tables;
    const conditions = tables.options[record].conditions;
    var greyed = false;
    for (tables.conditions[conditions.start..][0..conditions.count]) |condition| {
        const wants = condition.kind_of() == .wants;
        if (wants and (greyed or !greys)) continue;
        const top = story.run.heap.top;
        defer story.run.heap.top = top;
        var environment = rows.environment_of(story, null);
        environment.choice_count = collected_count;
        const result = try rows.evaluate_in(story, &environment, condition.code);
        assert(result.len == 1);
        if (try operators.truth_of(result[0])) continue;
        if (!wants) return .hidden;
        greyed = true;
    }
    return if (greyed) .greyed else .available;
}

/// Whether option `record` is used up (§8.3.2): picked, ever with `once`, else in its
/// area's latest visit; never with `again`.
fn used_up(story: *const Story, record: u32) bool {
    const flags = story.linked.tables.options[record].flags;
    if (flags.again) return false;
    const history = story.state.options[record];
    if (history.count == 0) return false;
    if (flags.once) return true;
    return history.visit == visits_of(story, record);
}

/// The visit number an option counts: its area's latest (§8.3.4).
fn visits_of(story: *const Story, record: u32) u32 {
    const area = story.places.option_areas[record];
    // A side cue's option counts the area it joins, which plays (§8.3.3).
    const counted = if (area == none) story.state.area else area;
    assert(counted != none);
    return story.state.areas[counted].visits;
}

/// Option `record` picked (§8.5.6.3): its count, its last pick and its visit. The pick
/// number has gone up already.
pub fn count_pick(story: *Story, record: u32) void {
    const visits = visits_of(story, record);
    const history = &story.state.options[record];
    history.count += 1;
    history.last_pick = story.state.pick;
    if (history.visit == visits) {
        history.visit_count += 1;
    } else {
        history.visit = visits;
        history.visit_count = 1;
    }
    assert(history.visit_count <= history.count);
}
