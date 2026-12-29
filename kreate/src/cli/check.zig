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
    const marks = context.arena.alloc(u8, linked.tree.declarations.len) catch
        return out_of_memory(context);
    const notes = context.arena.alloc(story_notes.Note, story_notes.notes_count_max(linked)) catch
        return out_of_memory(context);
    const collected = story_notes.collect(linked, marks, notes);
    assert(collected.len <= notes.len);
    story_notes.write_notes(linked, collected, context.out) catch {};
    return .ok;
}

fn out_of_memory(context: *const Context) Status {
    context.err.writeAll("kreate: no memory for the information list\n") catch {};
    return .failed;
}
