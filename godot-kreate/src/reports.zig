//! What the plugin tells the developer: in Godot's output and its debugger, as an error or a
//! warning of kreate's.

const std = @import("std");
const godot = @import("godot");

const String = godot.builtin.String;
const Variant = godot.builtin.Variant;

/// A report's text, at most: a longer one is cut.
pub const text_bytes_max = 16 * 1024;

pub fn failed(comptime format: []const u8, arguments: anytype) void {
    const text = text_of(format, arguments);
    defer text.deinit();
    godot.general.pushError(text, .{});
}

pub fn warned(comptime format: []const u8, arguments: anytype) void {
    const text = text_of(format, arguments);
    defer text.deinit();
    godot.general.pushWarning(text, .{});
}

/// Good news, in the output alone.
pub fn told(comptime format: []const u8, arguments: anytype) void {
    const text = text_of(format, arguments);
    defer text.deinit();
    godot.general.print(text, .{});
}

/// What keeps the story in `folder` from being played, a line each.
pub fn story_errors(folder: []const u8, errors: []const u8) void {
    failed("the story in {s} has errors:\n{s}", .{
        folder, std.mem.trimEnd(u8, errors, "\n"),
    });
}

fn text_of(comptime format: []const u8, arguments: anytype) Variant {
    var buffer: [text_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    writer.print("kreate: " ++ format, arguments) catch {};
    // A name from the story may be cut in the middle of a character.
    var string = String.fromUtf8(writer.buffered()) catch String.fromLatin1("kreate: ?");
    defer string.deinit();
    return .init(String, string);
}
