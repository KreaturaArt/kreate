//! Where to look at for a note of the information list (spec §12.5.2, §11.5.7), when that isn't
//! where the note stands: for an event no line answers, the first line that answers another of
//! its enum; for an event area no table names, the tables that name others.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");

const Linked = compiler.story_linked.Linked;
const Note = compiler.story_notes.Note;
const Table = compiler.story_cue_table.Table;
const text_bytes_max = core.limits.text_value_bytes_max;

pub const Place = compiler.story_cue_table.Place;

/// More tables than these aren't told.
pub const places_max = 8;

/// The places for `note`, in `buffer`: none for most kinds.
pub fn of(linked: *const Linked, note: Note, buffer: *[places_max]Place) []const Place {
    switch (note.kind) {
        .unanswered => {
            const place = answer_beside(linked, note.declaration) orelse return &.{};
            buffer[0] = place;
            return buffer[0..1];
        },
        .untabled => return tables_of(linked, buffer),
        .unheard, .offstage, .runs_out, .trap, .extern_routine, .extern_function => return &.{},
        .null_data => return &.{},
    }
}

/// The first `on happen` line for another item of the enum that has `item`.
fn answer_beside(linked: *const Linked, item: u32) ?Place {
    const table: Table = .{ .linked = linked };
    const declarations = linked.tree.declarations;
    assert(declarations[item].kind == .item);
    for (0..table.answers_count()) |record| {
        const answer = table.answer(@intCast(record));
        const key = answer.key orelse continue;
        if (answer.event != .happen or key.kind != .item) continue;
        assert(key.index != item);
        if (declarations[key.index].scope == declarations[item].scope) return answer.place;
    }
    return null;
}

/// In each data file with a `kreate: area` value that names an event area, the first of them.
fn tables_of(linked: *const Linked, buffer: *[places_max]Place) []const Place {
    var count: u32 = 0;
    for (linked.documents.reads, linked.tree.data_files) |*maybe_read, data_file| {
        const read = if (maybe_read.*) |*it| it else continue;
        const node = event_area_in(linked, read) orelse continue;
        const text = read.document.source;
        const place = core.source_place.place_of(text, read.document.node(node).start);
        buffer[count] = .{
            .file = data_file.document,
            .line = place.line,
            .column = place.column,
        };
        count += 1;
        if (count == buffer.len) break;
    }
    return buffer[0..count];
}

fn event_area_in(linked: *const Linked, read: *const compiler.story_data.Read) ?u32 {
    for (read.found.list()) |name| {
        if (name.kind != .area) continue;
        var buffer: [text_bytes_max]u8 = undefined;
        const path = name.path_text(&read.document, &buffer);
        const target = compiler.story_resolve.find_path(&linked.tree, path) orelse continue;
        if (target.kind != .declaration) continue;
        for (linked.tables.areas) |area| {
            if (area.declaration.to_int() == target.index and area.flags.event) return name.node;
        }
    }
    return null;
}
