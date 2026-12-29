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
const unit_lines = compiler.unit_lines;
const Linked = kreate.Linked;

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
    const lock = try read_lock(context, source);
    const lines = try unit_lines.of(context.arena, units.list, &lock);
    var refused: u32 = 0;
    for (units.list, lines) |*unit, line| {
        if (unit.message != translation_units.none) {
            // The link found the same.
            assert((linked.line_id(unit.message) == null) == (line == null));
        }
        if (line != null) continue;
        refused += 1;
        write_start(context.err, linked, unit.at) catch {};
        context.err.print("a text without a line ID: run 'kreate lines'\n", .{}) catch {};
    }
    assert(refused <= units.list.len);
    return refused;
}

/// The link read of the lock file what it needs: a fault in the rest of it is told here.
fn read_lock(context: *const Context, source: []const u8) line_lock.Error!line_lock.Lock {
    var diagnostic: kreate_data.Diagnostic = .{};
    return line_lock.read(context.arena, source, &diagnostic) catch |failure| {
        if (failure == error.LockInvalid) context.err.print("{s}:{d}:{d}: {s}\n", .{
            diagnostic.path,
            diagnostic.line,
            diagnostic.column,
            diagnostic.message(),
        }) catch {};
        return failure;
    };
}
