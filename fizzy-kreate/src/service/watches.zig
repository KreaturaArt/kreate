//! The expressions that a writer watches (spec §11.6.3): each has its value in the story as it
//! stands, as the console's `print` gives it (spec §11.4.6), or why it has none. They are linked
//! beside the story's link, so a change of the story links them again. Their names are those
//! seen from the area that the run is in: as a name of an area never hides one of the story's,
//! only those that the story's root can't check are linked anew where the run goes.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const boundary = @import("../boundary.zig");
const facts = @import("facts.zig");
const Link = @import("stage.zig").Link;
const Sheet = @import("tray.zig").Sheet;

const Expressions = kreate.expressions.Expressions;
const Page = kreate.page.Page;
const Rows = Sheet(boundary.PlayRow);
const Story = kreate.Story;
const Writer = std.Io.Writer;
const count_max = boundary.watches_max;
const none = kreate.expressions.none;

/// Longer values are cut.
const value_bytes_max = 1024;

comptime {
    assert(count_max <= kreate.expressions.count_max);
    assert(boundary.words_bytes_max >= count_max);
}

/// What an expression gave last.
const Reading = struct {
    memory: [value_bytes_max]u8,
    len: u32,
    /// It is why there is no value.
    is_failure: bool,
    is_changed: bool,

    fn text(reading: *const Reading) []const u8 {
        return reading.memory[0..reading.len];
    }

    fn hash(reading: *const Reading) u64 {
        return boundary.hash_of(reading.text()) +% @intFromBool(reading.is_failure);
    }
};

/// It must stay where it is.
pub const Watches = struct {
    words_memory: [boundary.words_bytes_max]u8,
    texts: [count_max][]const u8,
    count: u32,
    /// The player has the values below each turn.
    are_below: bool,
    /// Linked at the story's root, and those refused there, in `area`.
    everywhere: Expressions,
    within: Expressions,
    /// Of the link that they are linked beside, or null.
    number: ?u64,
    /// The record of the area, or null before they are linked in one.
    area: ?u32,
    /// Which of `within` each is, or null.
    places_within: [count_max]?u32,
    /// There was no memory to link them.
    is_out_of_memory: bool,
    readings: [count_max]Reading,
    /// There is nothing to compare the next readings with.
    is_fresh: bool,

    /// The memory isn't filled.
    pub fn init(watches: *Watches) void {
        watches.everywhere = .init(std.heap.page_allocator);
        watches.within = .init(std.heap.page_allocator);
        watches.clear();
    }

    pub fn deinit(watches: *Watches) void {
        watches.everywhere.deinit();
        watches.within.deinit();
    }

    pub fn clear(watches: *Watches) void {
        watches.set("", false);
    }

    /// Watches the expressions `words`, a line each. Those past the most are left out.
    pub fn set(watches: *Watches, words: []const u8, are_below: bool) void {
        assert(words.len <= watches.words_memory.len);
        @memcpy(watches.words_memory[0..words.len], words);
        watches.count = 0;
        var lines = std.mem.tokenizeScalar(u8, watches.words_memory[0..words.len], '\n');
        while (lines.next()) |line| {
            if (watches.count == count_max) break;
            watches.texts[watches.count] = line;
            watches.count += 1;
        }
        watches.are_below = are_below;
        watches.forget();
    }

    /// The story is another one, or begins anew.
    pub fn forget(watches: *Watches) void {
        watches.number = null;
        watches.area = null;
        watches.is_out_of_memory = false;
        watches.is_fresh = true;
    }

    /// Links them beside `link`, whose story `story` is, and where its run is, unless they are.
    fn prepare(watches: *Watches, link: *const Link, story: *const Story) void {
        assert(watches.count > 0);
        const imported = link.linking.imported;
        const texts = watches.texts[0..watches.count];
        if (watches.number != link.number) {
            watches.number = link.number;
            watches.area = null;
            watches.is_out_of_memory = false;
            watches.everywhere.link(story, imported, none, texts) catch {
                watches.is_out_of_memory = true;
            };
        }
        if (watches.is_out_of_memory) return;
        const area = area_of(story) orelse none;
        if (watches.area == area) return;
        watches.area = area;
        watches.places_within = @splat(null);
        if (area == none) return;
        var inner: [count_max][]const u8 = undefined;
        var inner_count: u32 = 0;
        for (texts, watches.places_within[0..texts.len], 0..) |text, *place, index| {
            if (watches.everywhere.refusal(@intCast(index)) == null) continue;
            inner[inner_count] = text;
            place.* = inner_count;
            inner_count += 1;
        }
        if (inner_count == 0) return;
        watches.within.link(story, imported, area, inner[0..inner_count]) catch {
            // The root's refusals stand.
            watches.places_within = @splat(null);
        };
    }

    /// Writes the value of one, or why it has none; whether it has one.
    fn write(watches: *Watches, index: u32, story: *const Story, out: *Writer) Writer.Error!bool {
        if (watches.is_out_of_memory) {
            try out.writeAll("there is no memory to work it out");
            return false;
        }
        const within = watches.places_within[index];
        const expressions = if (within == null) &watches.everywhere else &watches.within;
        const place = within orelse index;
        if (expressions.refusal(place)) |refusal| {
            try out.writeAll(refusal.message);
            return false;
        }
        var heap = expressions.fresh_heap();
        const value = expressions.value(story, place, &heap) catch |failure| {
            try out.writeAll(kreate.expressions.failure_text(failure));
            return false;
        };
        try kreate.expressions.write_value(story, out, value, &heap);
        return true;
    }

    fn read(watches: *Watches, index: u32, story: *const Story) void {
        const reading = &watches.readings[index];
        var text: Writer = .fixed(&reading.memory);
        // A long value is cut, and so it is one.
        const has_value = watches.write(index, story, &text) catch true;
        reading.is_failure = !has_value;
        reading.len = @intCast(facts.cut(text.buffered()).len);
    }

    /// Reads them all, and marks those that changed since the last time. Where none did, the
    /// marks stay.
    pub fn read_all(watches: *Watches, link: *const Link, story: *const Story) void {
        if (watches.count == 0) return;
        watches.prepare(link, story);
        var hashes: [count_max]u64 = undefined;
        const readings = watches.readings[0..watches.count];
        if (!watches.is_fresh) {
            for (hashes[0..readings.len], readings) |*hash, *reading| hash.* = reading.hash();
        }
        for (0..readings.len) |index| watches.read(@intCast(index), story);
        if (watches.is_fresh) {
            watches.is_fresh = false;
            for (readings) |*reading| reading.is_changed = false;
            return;
        }
        for (hashes[0..readings.len], readings) |hash, *reading| {
            if (hash != reading.hash()) break;
        } else return;
        for (hashes[0..readings.len], readings) |hash, *reading| {
            reading.is_changed = hash != reading.hash();
        }
    }

    /// Adds those that have a value to the page, below the turn that was played.
    pub fn add_below(
        watches: *Watches,
        page: *Page,
        link: *const Link,
        story: *const Story,
    ) void {
        if (!watches.are_below or watches.count == 0) return;
        watches.prepare(link, story);
        for (watches.texts[0..watches.count], 0..) |expression, index| {
            var buffer: [value_bytes_max]u8 = undefined;
            var text: Writer = .fixed(&buffer);
            const has_value = watches.write(@intCast(index), story, &text) catch true;
            if (!has_value) continue;
            page.add(.watch, null, &.{ .name = expression, .text = facts.cut(text.buffered()) });
        }
    }

    /// What was read last, for the scene.
    pub fn show(watches: *const Watches, rows: *Rows) error{NoRoom}!boundary.Watches {
        const shown = try rows.reserve_list(boundary.Watch, watches.count);
        const texts = watches.texts[0..watches.count];
        for (shown, texts, watches.readings[0..shown.len]) |*watch, text, *reading| {
            watch.* = .{ .text = try rows.copy(text) };
            if (watches.is_fresh) continue;
            watch.value = try rows.copy(reading.text());
            watch.is_failure = reading.is_failure;
            watch.is_changed = reading.is_changed;
        }
        return .{ .first = shown.ptr, .len = shown.len };
    }
};

/// The record of the area that the run is in.
fn area_of(story: *const Story) ?u32 {
    return if (story.idle()) null else story.current_area();
}
