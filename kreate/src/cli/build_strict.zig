//! What `kreate build --strict` refuses (spec §11.4.1), each at its place: an event area that
//! no data file names, and, in a story with a lock file, a text that the file doesn't have
//! (§10.2.6), as no language pack can translate it. A story without a lock file isn't
//! translated yet. The externs a host lacks are the Zig build's to refuse, as the command sees
//! no host (§11.3.3). Fuzzy lines come with the language packs.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const Context = @import("context.zig").Context;
const check = @import("check.zig");

const line_lock = compiler.line_lock;
const story_cue_table = compiler.story_cue_table;
const translation_units = compiler.translation_units;
const Linked = kreate.Linked;
const Unit = translation_units.Unit;

/// Whether a strict build takes the story of `linking`; what it refuses is written.
pub fn passes(context: *const Context, linking: *const kreate.Linking) bool {
    assert(!linking.failed());
    const linked = linking.linked.?;
    const notes = check.notes_of(context, linked) orelse return false;
    var refused: u32 = 0;
    for (notes) |note| {
        if (note.kind != .untabled) continue;
        refused += 1;
        write_untabled(context.err, linked, note) catch {};
    }
    assert(refused <= linked.tables.areas.len);
    const source = linking.imported.listing.lock orelse return refused == 0;
    refused += refuse_lines(context, linking, source) catch |failure| {
        const message = switch (failure) {
            error.LockInvalid => return false,
            error.OutOfMemory => "no memory for the story's lines",
            error.TooManyUnits => translation_units.too_many_message,
        };
        context.err.print("kreate: {s}\n", .{message}) catch {};
        return false;
    };
    return refused == 0;
}

fn write_untabled(
    err: *std.Io.Writer,
    linked: *const Linked,
    note: compiler.story_notes.Note,
) std.Io.Writer.Error!void {
    assert(note.kind == .untabled);
    try write_start(err, linked, note.place);
    try err.writeAll("the event area ");
    try story_cue_table.write_path(linked, err, note.declaration);
    try err.writeAll(": no 'kreate: area' field or key names it\n");
}

fn write_start(
    err: *std.Io.Writer,
    linked: *const Linked,
    place: story_cue_table.Place,
) std.Io.Writer.Error!void {
    const path = linked.files[place.file].path;
    assert(path.len > 0);
    try err.print("{s}:{d}:{d}: a strict build refuses ", .{ path, place.line, place.column });
}

/// The live lines of the lock file by owner and text, and how many of each no unit is yet.
const Lines = std.StringHashMapUnmanaged(u32);

/// Writes each unit that the lock file `source` has no line for, and gives how many they are.
fn refuse_lines(
    context: *const Context,
    linking: *const kreate.Linking,
    source: []const u8,
) (translation_units.Error || line_lock.Error)!u32 {
    const linked = linking.linked.?;
    assert(linked.line_ids.len == linked.tables.messages.len);
    const files = linking.imported.listing.files;
    const units_max = limits.translation_units_max;
    const units = try translation_units.collect(context.arena, files, linked, units_max);
    var lines = try live_lines(context, source);
    var refused: u32 = 0;
    for (units.list) |*unit| {
        if (try has_line(context.arena, linked, &lines, unit)) continue;
        refused += 1;
        write_start(context.err, linked, unit.at) catch {};
        context.err.print("a text without a line ID: run 'kreate lines'\n", .{}) catch {};
    }
    assert(refused <= units.list.len);
    return refused;
}

/// The link read of the lock file what it needs: a fault in the rest of it is told here.
fn live_lines(context: *const Context, source: []const u8) line_lock.Error!Lines {
    const arena = context.arena;
    var diagnostic: kreate_data.Diagnostic = .{};
    const lock = line_lock.read(arena, source, &diagnostic) catch |failure| {
        if (failure == error.LockInvalid) context.err.print("{s}:{d}:{d}: {s}\n", .{
            diagnostic.path,
            diagnostic.line,
            diagnostic.column,
            diagnostic.message(),
        }) catch {};
        return failure;
    };
    var lines: Lines = .empty;
    for (lock.lines) |*line| {
        if (line.state != .ok) continue;
        const key = try key_of(arena, line.owner, line.fingerprint);
        const entry = try lines.getOrPutValue(arena, key, 0);
        entry.value_ptr.* += 1;
    }
    return lines;
}

/// The link gave a script's texts their IDs. A data text has no message: its entry is the one
/// of its owner and text.
fn has_line(
    arena: std.mem.Allocator,
    linked: *const Linked,
    lines: *Lines,
    unit: *const Unit,
) error{OutOfMemory}!bool {
    if (unit.message != translation_units.none) return linked.line_id(unit.message) != null;
    const left = lines.getPtr(try key_of(arena, unit.owner, unit.fingerprint)) orelse return false;
    if (left.* == 0) return false;
    left.* -= 1;
    return true;
}

fn key_of(arena: std.mem.Allocator, owner: []const u8, fingerprint: u32) ![]const u8 {
    return std.fmt.allocPrint(arena, "{x:0>8} {s}", .{ fingerprint, owner });
}
