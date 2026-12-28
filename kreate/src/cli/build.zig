//! `kreate build [DIR] [-o FILE]` (spec §11.4.1): checks as `kreate check` does, then
//! writes the linked story (docs/linked_format.md), the same bytes `kreate.link` gives.
//! Without `-o`, the file is named after the story's folder or script and stands beside
//! it, never in the story: `kreate build story` writes `story.kreate`. `--strict` is taken
//! and refuses nothing yet (M5.2); the language packs come with M6.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const Status = @import("root.zig").Status;

const linked_image = compiler.linked_image;
pub const extension = ".kreate";

pub fn build(context: *const Context, arguments: []const []const u8) Status {
    var path: ?[]const u8 = null;
    var output: ?[]const u8 = null;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        if (std.mem.eql(u8, argument, "-o") and index + 1 < arguments.len and output == null) {
            index += 1;
            output = arguments[index];
        } else if (std.mem.eql(u8, argument, "--strict")) {
            // Taken, so build steps may pass it; what it refuses comes in M5.2.
            continue;
        } else if (path == null and !std.mem.startsWith(u8, argument, "-")) {
            path = argument;
        } else {
            context.err.writeAll("usage: kreate build [DIR] [-o FILE]\n") catch {};
            return .usage;
        }
    }
    const story_path = path orelse ".";
    const linking = story.read_and_link(context, story_path) orelse return .failed;
    const linked = linking.linked.?;
    const file = output orelse (default_output(context, story_path) orelse return .failed);
    assert(file.len > 0);
    const bytes = context.arena.alloc(u8, @intCast(linked_image.image_bytes(linked))) catch {
        context.err.writeAll("kreate: no memory for the linked story\n") catch {};
        return .failed;
    };
    var writer: std.Io.Writer = .fixed(bytes);
    // The image is exactly `image_bytes` long.
    linked_image.write(linked, &writer) catch unreachable;
    assert(writer.buffered().len == bytes.len);
    context.cwd.writeFile(context.io, .{ .sub_path = file, .data = bytes }) catch |failure| {
        context.err.print("kreate: can't write '{s}': {t}\n", .{ file, failure }) catch {};
        return .failed;
    };
    return .ok;
}

/// `NAME.kreate` beside the story's folder or script, NAME its folder's name or its
/// script's stem; null, and said why, when there is none.
fn default_output(context: *const Context, path: []const u8) ?[]const u8 {
    const real = context.cwd.realPathFileAlloc(context.io, path, context.arena) catch |failure|
        {
            context.err.print("kreate: can't find '{s}': {t}\n", .{ path, failure }) catch {};
            return null;
        };
    const stem = if (std.mem.endsWith(u8, real, ".krt")) real[0 .. real.len - 4] else real;
    if (std.mem.endsWith(u8, stem, extension)) {
        context.err.print("kreate: '{s}' is a story's file: name the output with -o\n", .{
            path,
        }) catch {};
        return null;
    }
    return std.mem.concat(context.arena, u8, &.{ stem, extension }) catch {
        context.err.writeAll("kreate: no memory for the output's name\n") catch {};
        return null;
    };
}
