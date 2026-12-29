//! The story with its texts translated, linked (spec §10.1.6): a translation is written in the
//! place of the line it translates, and the same compiler reads it, so its code is held to
//! what holds for any line's code where it stands. A translation that keeps the story from
//! linking is refused, and the story linked again without it, until the rest links; then
//! what each line reads is compared (translated_reads.zig).
//!
//! Only lines are written in: data's texts are literal, and nothing names them.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const line_heads = @import("line_heads.zig");
const memory_carver = @import("memory_carver.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_link = @import("story_link.zig");
const story_linked = @import("story_linked.zig");
const tokenizer = @import("tokenizer.zig");
const translated_reads = @import("translated_reads.zig");
const translation_units = @import("translation_units.zig");

const Diagnostic = story_diagnostics.Diagnostic;
const Entry = story_files.Entry;
const File = story_files.File;
const Linked = story_linked.Linked;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// A line's translation, which kept the rules of its words (translated_text.zig).
pub const Text = struct {
    /// Its place among the story's units.
    unit: u32,
    text: []const u8,
    /// The rule it breaks: what `check` found.
    fault: ?[]const u8 = null,
    /// The values of the line it left out.
    dropped: []const []const u8 = &.{},
};

/// Finds the fault of each of `texts`, at most one a unit, in the story of `units`, which was
/// linked from `files`. What it finds is of `arena`; it links in memory of `gpa`.
pub fn check(
    gpa: Allocator,
    arena: Allocator,
    files: []const File,
    units: *const Units,
    texts: []Text,
) Allocator.Error!void {
    assert(files.len == units.linked.files.len);
    const checker: Checker = .{ .arena = arena, .files = files, .units = units, .texts = texts };
    const order = try checker.order_of(arena);
    var round_state: std.heap.ArenaAllocator = .init(gpa);
    defer round_state.deinit();
    // Each round refuses a text at least.
    for (0..texts.len + 1) |_| {
        _ = round_state.reset(.retain_capacity);
        const round = round_state.allocator();
        const active = try checker.active_of(round, order);
        if (active.len == 0) return;
        const trial = try checker.trial_of(round, active);
        if (trial.linked) |linked| return checker.compare_reads(round, linked, active);
        if (try checker.refuse_at_places(&trial)) continue;
        try checker.refuse_one(&round_state, order);
    }
    unreachable;
}

/// The story with those of `texts` in their places that have no fault: a line's message has
/// the index it has in the story, and its pieces are the translation's. Each text kept the
/// rules by itself (`check`); one that doesn't with the others gets its fault here. All of the
/// result is of `arena`.
pub fn link(
    gpa: Allocator,
    arena: Allocator,
    files: []const File,
    units: *const Units,
    texts: []Text,
) Allocator.Error!*const Linked {
    const checker: Checker = .{ .arena = arena, .files = files, .units = units, .texts = texts };
    const order = try checker.order_of(arena);
    const first = try checker.trial_of(arena, try checker.active_of(arena, order));
    if (first.linked) |linked| return linked;
    try check(gpa, arena, files, units, texts);
    const second = try checker.trial_of(arena, try checker.active_of(arena, order));
    // The check left out what kept the story from linking.
    const linked = second.linked.?;
    assert(linked.tables.messages.len == units.linked.tables.messages.len);
    return linked;
}

const Trial = struct {
    /// The texts written in, by where they stand. A line token takes the rest of its line,
    /// so there is one a line, and the lines are where they were.
    active: []const u32,
    /// The files, in the story's order.
    imported: *const story_import.Imported,
    /// The story, if it links.
    linked: ?*const Linked,

    fn first_message(trial: *const Trial) []const u8 {
        assert(trial.linked == null);
        const found = trial.imported.sink.list();
        assert(found.len > 0);
        return found[0].message;
    }
};

const Checker = struct {
    arena: Allocator,
    files: []const File,
    units: *const Units,
    texts: []Text,

    fn unit_of(checker: *const Checker, text: u32) *const Unit {
        return &checker.units.list[checker.texts[text].unit];
    }

    fn offset_of(checker: *const Checker, text: u32) u32 {
        const linked = checker.units.linked;
        const message = linked.tables.messages[checker.unit_of(text).message];
        return linked.position(message.position).offset;
    }

    /// The texts by where they stand.
    fn order_of(checker: *const Checker, arena: Allocator) Allocator.Error![]const u32 {
        const order = try arena.alloc(u32, checker.texts.len);
        for (order, 0..) |*place, index| place.* = @intCast(index);
        std.mem.sort(u32, order, checker, stands_before);
        return order;
    }

    fn stands_before(checker: *const Checker, left: u32, right: u32) bool {
        const left_file = checker.unit_of(left).at.file;
        const right_file = checker.unit_of(right).at.file;
        if (left_file != right_file) return left_file < right_file;
        return checker.offset_of(left) < checker.offset_of(right);
    }

    /// Those of `order` without a fault.
    fn active_of(
        checker: *const Checker,
        round: Allocator,
        order: []const u32,
    ) Allocator.Error![]const u32 {
        var active: std.ArrayList(u32) = .empty;
        for (order) |text| {
            if (checker.texts[text].fault == null) try active.append(round, text);
        }
        return active.items;
    }

    /// The story with the texts `active` in their places, which stand in order.
    fn trial_of(
        checker: *const Checker,
        round: Allocator,
        active: []const u32,
    ) Allocator.Error!Trial {
        const entries = try round.alloc(Entry, checker.files.len);
        var start: u32 = 0;
        for (entries, checker.files, 0..) |*entry, file, file_index| {
            var end = start;
            while (end < active.len and
                checker.unit_of(active[end]).at.file == file_index) end += 1;
            entry.* = .{ .path = file.path, .bytes = file.bytes };
            if (end == start) continue;
            entry.bytes = try checker.edit(round, file.bytes, active[start..end]);
            start = end;
        }
        assert(start == active.len);
        return link_entries(round, entries, active);
    }

    /// `source` with the texts `active` in the place of their lines' own.
    fn edit(
        checker: *const Checker,
        round: Allocator,
        source: []const u8,
        active: []const u32,
    ) Allocator.Error![]const u8 {
        assert(active.len > 0);
        var edited: std.ArrayList(u8) = .empty;
        var copied: u32 = 0;
        for (active) |text| {
            const old = checker.unit_of(text).forms[0];
            var tokens: tokenizer.Tokenizer = .init_at(source, checker.offset_of(text));
            const token = tokens.next();
            assert(token.tag.is_line_token());
            // The text ends its token, but for the spaces after it.
            const token_end = std.mem.trimEnd(u8, source[0..token.end], " ").len;
            const text_start: u32 = @intCast(token_end - old.len);
            assert(std.mem.eql(u8, source[text_start..token_end], old));
            assert(copied <= token.start);
            try edited.appendSlice(round, source[copied..text_start]);
            try edited.appendSlice(round, checker.texts[text].text);
            copied = @intCast(token_end);
        }
        try edited.appendSlice(round, source[copied..]);
        return edited.items;
    }

    /// Refuses each text that a diagnostic of `trial` stands at; whether there was one.
    fn refuse_at_places(checker: *const Checker, trial: *const Trial) Allocator.Error!bool {
        var has_refused = false;
        for (trial.imported.sink.list()) |*diagnostic| {
            const text = checker.text_at(trial, diagnostic) orelse continue;
            const refused = &checker.texts[text];
            // Its first is the one the others may follow from.
            if (refused.fault == null) {
                refused.fault = try checker.arena.dupe(u8, diagnostic.message);
            }
            has_refused = true;
        }
        return has_refused;
    }

    /// The text on the line that `diagnostic` stands at, or null.
    fn text_at(checker: *const Checker, trial: *const Trial, diagnostic: *const Diagnostic) ?u32 {
        const place = diagnostic.place orelse return null;
        for (trial.active) |text| {
            const at = checker.unit_of(text).at;
            if (at.line != place.line) continue;
            if (std.mem.eql(u8, checker.files[at.file].path, diagnostic.path)) return text;
        }
        return null;
    }

    /// Refuses a text for diagnostics that stand at none: the last of the fewest that keep
    /// the story from linking.
    fn refuse_one(
        checker: *const Checker,
        round_state: *std.heap.ArenaAllocator,
        order: []const u32,
    ) Allocator.Error!void {
        var links: u32 = 0;
        var fails: u32 = std.math.maxInt(u32);
        var message: []const u8 = "";
        while (fails == std.math.maxInt(u32) or fails - links > 1) {
            _ = round_state.reset(.retain_capacity);
            const round = round_state.allocator();
            const active = try checker.active_of(round, order);
            const count: u32 = if (fails == std.math.maxInt(u32))
                @intCast(active.len)
            else
                links + (fails - links) / 2;
            const trial = try checker.trial_of(round, active[0..count]);
            if (trial.linked != null) {
                assert(count < active.len);
                links = count;
            } else {
                fails = count;
                message = try checker.arena.dupe(u8, trial.first_message());
            }
        }
        _ = round_state.reset(.retain_capacity);
        const active = try checker.active_of(round_state.allocator(), order);
        checker.texts[active[fails - 1]].fault = message;
    }

    /// Compares what each of `active` reads with what its line does.
    fn compare_reads(
        checker: *const Checker,
        round: Allocator,
        linked: *const Linked,
        active: []const u32,
    ) Allocator.Error!void {
        const source = checker.units.linked;
        var comparison: translated_reads.Comparison = try .init(round, source, linked);
        for (active) |index| {
            const unit = checker.unit_of(index);
            const text = &checker.texts[index];
            const kind: @import("line_text.zig").Kind = if (unit.kind == .tag) .tag else .prose;
            const own = try line_heads.scan(round, text.text, kind);
            const written = try line_heads.scan(round, unit.forms[0], kind);
            const found = try comparison.compare(&.{
                .message = unit.message,
                .source = written.line.heads,
                .translation = own.line.heads,
            });
            if (found.fault) |fault| text.fault = try checker.arena.dupe(u8, fault);
            const dropped = try checker.arena.alloc([]const u8, found.dropped.len);
            for (dropped, found.dropped) |*code, own_code| {
                code.* = try checker.arena.dupe(u8, own_code);
            }
            text.dropped = dropped;
        }
    }
};

fn link_entries(
    round: Allocator,
    entries: []const Entry,
    active: []const u32,
) Allocator.Error!Trial {
    const import_bytes: usize = @intCast(story_import.memory_bytes(entries));
    const imported = try round.create(story_import.Imported);
    imported.* = story_import.import(entries, try round.alignedAlloc(u8, alignment, import_bytes));
    if (imported.failed()) return .{ .active = active, .imported = imported, .linked = null };
    const link_bytes: usize = @intCast(story_link.memory_bytes(imported));
    const linking = try round.create(story_link.Linking);
    linking.* = story_link.link(imported, try round.alignedAlloc(u8, alignment, link_bytes));
    return .{
        .active = active,
        .imported = imported,
        .linked = if (linking.story) |*linked| linked else null,
    };
}
