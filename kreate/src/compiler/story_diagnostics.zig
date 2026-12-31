//! A story's diagnostics (spec §13.2): those of its files' layout and limits, and its units',
//! each on the path in the story it is about. A story keeps the first `diagnostics_max` and
//! counts the rest, as a unit does, and prints them as `diagnostics.write_unit` prints a
//! unit's.

const std = @import("std");
const assert = std.debug.assert;
const unit_module = @import("unit.zig");
const diagnostics = @import("diagnostics.zig");
const memory_carver = @import("memory_carver.zig");

pub const diagnostics_max = unit_module.diagnostics_max;
pub const message_bytes_max = unit_module.message_bytes_max;

/// The path of a diagnostic about the whole story: its folder.
pub const story_path = ".";

/// What kind of problem a diagnostic is: a unit's codes, and the story's own.
pub const Code = enum(u32) {
    syntax,
    too_dense,
    duplicate_name,
    reserved_name,
    duplicate_item_value,
    too_many_items,
    unknown_builtin,
    builtin_form,
    self_name,
    self_timing,
    placement,
    limit,
    range,
    /// A file or folder outside the rules of a story's layout (spec §3.1).
    layout,
    /// A data file or schema that breaks a rule (spec §13.2.7).
    data,
    /// A name or path that names nothing visible from where it stands (spec §13.2.3.2).
    unresolved_name,
    /// A name that a scope around its own has too (spec §13.2.3.5).
    shadowed_name,
    /// A reference whose form doesn't fit what it names (spec §3.4.4, §13.2.3.3).
    reference_form,
    /// A typed parameter whose type is no enum, or an item argument of another enum (spec
    /// §13.2.3.8).
    argument_type,
    /// A value that an operator, a condition, a variable or a built-in can't take, or a literal
    /// that divides by zero (spec §6.4, §13.2.3.9).
    operand_type,
    /// A folder's or a character's starting value that reaches state (spec §4.2.2,
    /// §13.2.3.8).
    starting_value,
    /// An `on` line whose key, characters or areas break a rule of §4.11 or §8.7, or a
    /// handle two actors have (spec §13.2.5).
    answer,
    /// A tool file, or its schema, that breaks a rule of §3.7 (spec §13.2.8).
    tool,

    pub fn of_unit(code: unit_module.DiagnosticCode) Code {
        return switch (code) {
            inline else => |unit_code| @field(Code, @tagName(unit_code)),
        };
    }
};

comptime {
    // Every unit code has a story code of its name.
    for (std.meta.fieldNames(unit_module.DiagnosticCode)) |name| assert(@hasField(Code, name));
}

pub const Place = diagnostics.Place;

pub const Diagnostic = struct {
    /// A file's or folder's path in the story, or `story_path`: a slice of a path the
    /// story was given, which must outlive it.
    path: []const u8,
    code: Code,
    /// None for the whole file, folder or story.
    place: ?Place,
    message: []const u8,
    /// The name or word that was nearly right, corrected: a note says it (spec §13.2.10).
    nearly: ?Edit = null,
    /// What is missing, added where it belongs: an editor offers it, and no note says it.
    addition: ?Edit = null,
};

/// The bytes `start` to `end` of the file at `path`, to become `text`.
pub const Edit = struct {
    path: []const u8,
    start: u32,
    end: u32,
    /// At most `edit_bytes_max` long.
    text: []const u8,
};

pub const edit_bytes_max = 256;

pub const Buffers = struct {
    diagnostics: []Diagnostic,
    message_bytes: []u8,

    /// The longest message, and the texts of two edits.
    const diagnostic_bytes_max = message_bytes_max + 2 * edit_bytes_max;
    pub const message_bytes_length = diagnostics_max * diagnostic_bytes_max;

    pub fn carve(carver: *memory_carver.Carver) Buffers {
        const buffers: Buffers = .{
            .diagnostics = carver.take(Diagnostic, diagnostics_max),
            .message_bytes = carver.take(u8, message_bytes_length),
        };
        assert(carver.counting or buffers.diagnostics.len == diagnostics_max);
        return buffers;
    }
};

/// Collects diagnostics into the caller's buffers; adding never fails.
pub const Sink = struct {
    buffers: Buffers,
    count: u32 = 0,
    message_bytes_used: u32 = 0,
    /// Those past `diagnostics_max`, and those a unit counted but didn't keep.
    dropped: u32 = 0,

    pub fn init(buffers: Buffers) Sink {
        assert(buffers.diagnostics.len >= diagnostics_max);
        assert(buffers.message_bytes.len >= Buffers.message_bytes_length);
        return .{ .buffers = buffers };
    }

    pub fn add(sink: *Sink, path: []const u8, code: Code, place: ?Place, message: []const u8) void {
        sink.put(.{ .path = path, .code = code, .place = place, .message = message });
    }

    /// Adds a diagnostic with what it offers; its texts are copied.
    pub fn put(sink: *Sink, diagnostic: Diagnostic) void {
        assert(diagnostic.path.len > 0);
        assert(diagnostic.message.len > 0 and diagnostic.message.len <= message_bytes_max);
        if (sink.count == diagnostics_max) {
            sink.dropped += 1;
            return;
        }
        const kept = &sink.buffers.diagnostics[sink.count];
        kept.* = diagnostic;
        kept.message = sink.copy(diagnostic.message);
        for ([_]*?Edit{ &kept.nearly, &kept.addition }) |maybe_edit| {
            const edit = if (maybe_edit.*) |*it| it else continue;
            assert(edit.start <= edit.end and edit.text.len <= edit_bytes_max);
            edit.text = sink.copy(edit.text);
        }
        sink.count += 1;
        assert(sink.message_bytes_used <= sink.count * Buffers.diagnostic_bytes_max);
    }

    fn copy(sink: *Sink, text: []const u8) []const u8 {
        const bytes = sink.buffers.message_bytes[sink.message_bytes_used..][0..text.len];
        @memcpy(bytes, text);
        sink.message_bytes_used += @intCast(text.len);
        return bytes;
    }

    /// Whether another diagnostic is kept: only then is it worth to look for what it offers.
    pub fn has_room(sink: *const Sink) bool {
        return sink.count < diagnostics_max;
    }

    pub fn add_dropped(sink: *Sink, count: u32) void {
        sink.dropped += count;
    }

    pub fn total(sink: *const Sink) u32 {
        return sink.count + sink.dropped;
    }

    pub fn list(sink: *const Sink) []const Diagnostic {
        assert(sink.count <= diagnostics_max);
        return sink.buffers.diagnostics[0..sink.count];
    }

    /// One line each, `path:line:column: message` or `path: message`, with a note after one
    /// that a name nearly right explains, and a last line for those dropped.
    pub fn write(sink: *const Sink, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (sink.list()) |item| {
            try diagnostics.write_line(writer, item.path, item.place, item.message);
            const edit = item.nearly orelse continue;
            var buffer: [edit_bytes_max + 32]u8 = undefined;
            const note = std.fmt.bufPrint(&buffer, "note: did you mean '{s}'?", .{edit.text}) catch
                unreachable;
            try diagnostics.write_line(writer, item.path, item.place, note);
        }
        try diagnostics.write_dropped(writer, story_path, sink.dropped);
    }
};

test "a sink keeps the first diagnostics and counts the rest" {
    var memory: [Buffers.message_bytes_length + 64 * 1024]u8 align(8) = undefined;
    var carver: memory_carver.Carver = .init(&memory);
    var sink: Sink = .init(.carve(&carver));
    sink.add("a.krt", .layout, null, "one");
    sink.add("b/c.krt", .syntax, .{ .line = 2, .column = 3 }, "two");
    for (0..diagnostics_max) |_| sink.add(story_path, .limit, null, "more");
    try std.testing.expectEqual(diagnostics_max, sink.count);
    try std.testing.expectEqual(2, sink.dropped);
    var buffer: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try diagnostics.write_line(&writer, "x", null, sink.list()[1].message);
    try std.testing.expectEqualStrings("x: two\n", writer.buffered());
    try std.testing.expectEqual(Code.too_dense, Code.of_unit(.too_dense));
}
