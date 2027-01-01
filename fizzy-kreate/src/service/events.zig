//! What there is to play in a story beside its start (spec §11.6.3): its answer lines, each with
//! the areas that it reaches and the console's commands that play it, and what a line of a
//! script stands for.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const Link = @import("stage.zig").Link;
const Sheet = @import("tray.zig").Sheet;
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Call = kreate.answer_calls.Call;
const Event = boundary.Event;
const Events = boundary.Events;
const Linked = kreate.Linked;
const Rows = Sheet(boundary.PlayRow);
const Table = kreate.cue_table.Table;
const Writer = std.Io.Writer;
const none = std.math.maxInt(u32);

/// What the events of a story may take of a scene's memory: what goes beyond isn't listed.
const events_bytes_max: u32 = 1024 * 1024;
const text_bytes_max: u32 = 4096;

/// The commands that begin a session: a level, and what plays there.
pub const Opening = struct {
    buffer: [2 * kreate.answer_calls.command_bytes_max]u8,
    len: u32,

    pub const empty: Opening = .{ .buffer = undefined, .len = 0 };

    /// A line each.
    pub fn lines(opening: *const Opening) []const u8 {
        return opening.buffer[0..opening.len];
    }

    /// `command`, in the level that has the file it is of.
    fn set(opening: *Opening, linked: *const Linked, file: u32, command: []const u8) void {
        var writer: Writer = .fixed(&opening.buffer);
        if (kreate.answer_calls.level_of(linked, file)) |level| {
            writer.print("level {s}\n", .{level}) catch unreachable;
        }
        // Each is at most half as long.
        writer.writeAll(command) catch unreachable;
        opening.len = @intCast(writer.end);
        assert(opening.len > 0);
    }

    /// False for one that the story has no item for.
    fn set_answer(opening: *Opening, linked: *const Linked, record: u32) bool {
        const answer = (Table{ .linked = linked }).answer(record);
        const call: Call = .of(linked, &answer);
        var buffer: [kreate.answer_calls.command_bytes_max]u8 = undefined;
        const command = call.command(linked, &buffer) orelse return false;
        opening.set(linked, answer.place.file, command);
        return true;
    }

    fn set_area(opening: *Opening, story: *const kreate.Story, record: u32) void {
        const area = (Table{ .linked = story.linked }).area(record);
        var buffer: [kreate.console.start_command_bytes_max]u8 = undefined;
        const command = kreate.console.start_area_command(story, record, &buffer);
        opening.set(story.linked, area.place.file, command);
    }
};

/// The answer lines of the story of `link`, whose files are in the folder `root`.
pub fn list(rows: *Rows, link: *const Link, root: []const u8) error{NoRoom}!Events {
    const table: Table = .{ .linked = link.linking.linked.? };
    const count = count_fitting(table);
    const events = try rows.reserve_list(Event, count);
    const end = rows.bytes_start;
    for (events, 0..) |*event, record| {
        event.* = .{};
        if (end - rows.bytes_start > events_bytes_max) {
            return .{ .first = events.ptr, .len = record };
        }
        try set_event(rows, event, table, @intCast(record));
        const spot = link.spot_of(table.answer(@intCast(record)).place);
        var buffer: [2 * path_bytes_max]u8 = undefined;
        const path = board.join(&buffer, root, spot.path) orelse continue;
        event.path = try rows.copy_path(path);
        event.line = spot.line;
        event.column = spot.column;
    }
    return .{ .first = events.ptr, .len = events.len };
}

fn count_fitting(table: Table) u32 {
    const count_max = events_bytes_max / @sizeOf(Event);
    return @min(table.answers_count(), count_max);
}

fn set_event(rows: *Rows, event: *Event, table: Table, record: u32) error{NoRoom}!void {
    const linked = table.linked;
    const answer = table.answer(record);
    const call: Call = .of(linked, &answer);
    // A long one is cut.
    var buffer: [text_bytes_max]u8 = undefined;
    var text: Writer = .fixed(&buffer);
    call.write_call(linked, &text) catch {};
    event.text = try rows.copy(text.buffered());
    text.end = 0;
    for (answer.areas.start..answer.areas.start + answer.areas.count) |reference| {
        const area = table.answer_area(@intCast(reference));
        if (area == none) continue;
        if (text.end > 0) text.writeAll(", ") catch break;
        kreate.answer_calls.write_path(linked, &text, table.area(area).declaration) catch break;
    }
    event.areas = try rows.copy(text.buffered());
    event.level = try rows.copy(kreate.answer_calls.level_of(linked, answer.place.file) orelse "");
    var opening: Opening = .empty;
    if (opening.set_answer(linked, record)) event.opening = try rows.copy(opening.lines());
}

/// What the line `line`, from 1, of the script `file` stands for: an answer line's event, or the
/// area that it is in, or the next one. False, with why, for nothing that can be played.
pub fn opening_at(
    story: *const kreate.Story,
    file: u32,
    line: u32,
    opening: *Opening,
) union(enum) { found, nothing: []const u8 } {
    const table: Table = .{ .linked = story.linked };
    for (0..table.answers_count()) |record| {
        const place = table.answer(@intCast(record)).place;
        if (place.file != file or place.line != line) continue;
        if (opening.set_answer(story.linked, @intCast(record))) return .found;
        return .{ .nothing = "the story has no item that the event could be sent with" };
    }
    const record = area_at(table, file, line) orelse {
        return .{ .nothing = "there is no area here to play" };
    };
    if (!table.area(record).bark) {
        opening.set_area(story, record);
        return .found;
    }
    // A bark is no run: an event plays it.
    const answer = answer_with(table, record) orelse {
        return .{ .nothing = "no event plays this bark" };
    };
    if (opening.set_answer(story.linked, answer)) return .found;
    return .{ .nothing = "the story has no item that the event could be sent with" };
}

/// The last area that begins at `line` or before it, or the first of the file.
fn area_at(table: Table, file: u32, line: u32) ?u32 {
    var found: ?u32 = null;
    var found_line: u32 = 0;
    for (0..table.areas_count()) |record| {
        const place = table.area(@intCast(record)).place;
        if (place.file != file) continue;
        const is_better = if (found == null)
            true
        else if (found_line <= line)
            place.line <= line and place.line > found_line
        else
            place.line < found_line;
        if (!is_better) continue;
        found = @intCast(record);
        found_line = place.line;
    }
    return found;
}

/// The first answer line that reaches the area.
fn answer_with(table: Table, area: u32) ?u32 {
    for (0..table.answers_count()) |record| {
        const areas = table.answer(@intCast(record)).areas;
        for (areas.start..areas.start + areas.count) |reference| {
            if (table.answer_area(@intCast(reference)) == area) return @intCast(record);
        }
    }
    return null;
}
