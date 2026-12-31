//! A menu's options (spec §8.3.2, §8.5.5): which are collected, which greyed, their titles,
//! and an option's history when it is picked.
//!
//! An option is collected when its `needs` lines hold and it isn't used up: once picked in
//! its area's visit, or ever with `once`; never with `again`. A failing `wants` line greys
//! it. Its lines are worked out in written order, and only while they can still change the
//! answer. The options of a side cue that joined stand where its `with` line does (§8.5.5).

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
const Offer = compiler.unit.unit_tables.Offer;
const Story = story_module.Story;
const Error = run_module.Error;
const none = state_module.none;

const Collected = enum { hidden, greyed, available };

/// The side cue a `with` line's offer joins.
pub fn side_cue_of(story: *const Story, offer: Offer) u32 {
    assert(offer.kind_of() == .join);
    const target = story.linked.targets[offer.index];
    // The link let `with` name side cues alone.
    assert(target.kind == .cue);
    assert(story.linked.tables.cues[target.index].flags.side);
    return target.index;
}

/// What a menu's collection has so far (§8.5.5).
const Collection = struct {
    /// `@choice_count()`: how many options were collected, greyed ones and fallbacks too.
    count: u32 = 0,
    /// The first fallback collected available, or `none`.
    fallback: u32 = none,
};

/// Collects the options among `offers` into the run's menu, each title worked out once: the
/// first fallback collected available, or `none`. A side cue that joined has its options
/// where its `with` line stands.
pub fn collect(story: *Story, offers: Range) Error!u32 {
    const tables = &story.linked.tables;
    const run = &story.run;
    run.offered_count = 0;
    run.menu.clear();
    var collection: Collection = .{};
    for (tables.offers[offers.start..][0..offers.count]) |offer| {
        switch (offer.kind_of()) {
            .option => try collect_option(story, offer.index, &collection),
            .join => {
                const cue = side_cue_of(story, offer);
                if (!run.has_joined(cue)) continue;
                const joined = tables.cues[cue].offers;
                // A side cue has no `with` lines (§4.7.5).
                for (tables.offers[joined.start..][0..joined.count]) |own| {
                    assert(own.kind_of() == .option);
                    try collect_option(story, own.index, &collection);
                }
            },
        }
    }
    assert(run.offered_count <= limits.options_offered_per_step_max);
    assert(run.offered_count <= collection.count);
    return collection.fallback;
}

fn collect_option(story: *Story, record: u32, collection: *Collection) Error!void {
    const run = &story.run;
    const option = story.linked.tables.options[record];
    const collected = try option_collected(story, record, collection.count, true);
    if (collected == .hidden) return;
    // `@choice_count()` is the number collected before.
    defer collection.count += 1;
    if (!option.flags.title) {
        // A fallback is never shown: a greyed one can't be taken.
        if (collection.fallback == none and collected == .available) collection.fallback = record;
        return;
    }
    if (run.offered_count == run.offered.len) return error.OptionLimit;
    var environment = rows.environment_of(story, null);
    environment.choice_count = collection.count;
    const title = try run.menu.title(&environment, option.title);
    run.offered[run.offered_count] = .{
        .option = record,
        .title = title,
        .available = collected == .available,
        .key = story.option_key(record),
    };
    run.offered_count += 1;
}

/// Whether any option among `offers` would be collected (§8.4.1.3), a greyed one too, or one
/// of a side cue that would join: its rows alone are nothing to show.
pub fn would_collect(story: *Story, offers: Range) Error!bool {
    const tables = &story.linked.tables;
    for (tables.offers[offers.start..][0..offers.count]) |offer| {
        switch (offer.kind_of()) {
            .option => if (try would_collect_option(story, offer.index)) return true,
            .join => {
                const cue = tables.cues[side_cue_of(story, offer)];
                if (cue.offers.count == 0) continue;
                story.run.place = .{ .cue = side_cue_of(story, offer) };
                if (!try run_module.needs_hold(story, cue.conditions)) continue;
                for (tables.offers[cue.offers.start..][0..cue.offers.count]) |own| {
                    if (try would_collect_option(story, own.index)) return true;
                }
            },
        }
    }
    return false;
}

/// Whether option `record` would be the first one collected.
fn would_collect_option(story: *Story, record: u32) Error!bool {
    return try option_collected(story, record, 0, false) != .hidden;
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
    return history.visit.equals(story.state.visit_of(story.places.option_areas[record]));
}

/// Option `record` picked (§8.5.6.3): its count, its last pick and its visit. The pick
/// number has gone up already.
pub fn count_pick(story: *Story, record: u32) void {
    const state = &story.state;
    const visit = state.visit_of(story.places.option_areas[record]);
    state.options[record].take(visit, state.pick);
    story.tell(.{ .taken = record });
}
