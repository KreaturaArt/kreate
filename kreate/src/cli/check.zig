//! `kreate check [DIR] [--notes]` (spec §11.4.1): imports and links the story, and reports
//! every error, then how long the information list is (§12.5.2), unbound externs included, or
//! with `--notes` all of it. It writes nothing.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const Status = @import("root.zig").Status;

const story_notes = compiler.story_notes;

/// The command line of `kreate check` and of `kreate watch`.
pub const Options = struct {
    path: []const u8 = ".",
    /// Whether the information list is written whole, not summed up.
    are_notes_listed: bool = false,

    /// Null for a command line that isn't one.
    pub fn parse(arguments: []const []const u8) ?Options {
        var options: Options = .{};
        var paths_count: u32 = 0;
        for (arguments) |argument| {
            if (std.mem.eql(u8, argument, "--notes")) {
                options.are_notes_listed = true;
            } else if (argument.len == 0 or argument[0] == '-' or paths_count == 1) {
                return null;
            } else {
                options.path = argument;
                paths_count += 1;
            }
        }
        assert(options.path.len > 0);
        return options;
    }
};

pub fn check(context: *const Context, arguments: []const []const u8) Status {
    const options = Options.parse(arguments) orelse {
        context.err.writeAll("usage: kreate check [DIR] [--notes]\n") catch {};
        return .usage;
    };
    const linking = story.read_and_link(context, options.path) orelse return .failed;
    return write_information(context, &linking, options.are_notes_listed);
}

/// The information list of a story that linked, on `context.out`: a line that sums it up, or
/// a line for each note if they `are_listed`.
pub fn write_information(
    context: *const Context,
    linking: *const kreate.Linking,
    are_listed: bool,
) Status {
    assert(!linking.failed());
    const linked = linking.linked.?;
    const notes = notes_of(context, linked) orelse return .failed;
    if (are_listed) {
        story_notes.write_notes(linked, notes, context.out) catch {};
    } else {
        story_notes.write_summary(notes, context.out) catch {};
    }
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
