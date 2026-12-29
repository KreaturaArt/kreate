//! `kreate check [DIR]` (spec §11.4.1): imports and links the story, and reports every
//! error, then the information list (§12.5.2), unbound externs included. It writes nothing.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const Status = @import("root.zig").Status;

const story_notes = compiler.story_notes;

pub fn check(context: *const Context, arguments: []const []const u8) Status {
    if (arguments.len > 1) {
        context.err.writeAll("usage: kreate check [DIR]\n") catch {};
        return .usage;
    }
    const path = if (arguments.len == 1) arguments[0] else ".";
    const linking = story.read_and_link(context, path) orelse return .failed;
    return write_information(context, &linking);
}

/// The information list of a story that linked, on `context.out`.
pub fn write_information(context: *const Context, linking: *const kreate.Linking) Status {
    assert(!linking.failed());
    const linked = linking.linked.?;
    const notes = notes_of(context, linked) orelse return .failed;
    story_notes.write_notes(linked, notes, context.out) catch {};
    return .ok;
}

/// The information list of `linked`; null, and said why, when there is no memory for it.
pub fn notes_of(context: *const Context, linked: *const kreate.Linked) ?[]const story_notes.Note {
    const count_max = story_notes.notes_count_max(linked);
    const marks = context.arena.alloc(u8, linked.tree.declarations.len) catch
        return out_of_memory(context);
    const notes = context.arena.alloc(story_notes.Note, count_max) catch
        return out_of_memory(context);
    const collected = story_notes.collect(linked, marks, notes);
    assert(collected.len <= notes.len);
    return collected;
}

fn out_of_memory(context: *const Context) ?[]const story_notes.Note {
    context.err.writeAll("kreate: no memory for the information list\n") catch {};
    return null;
}
