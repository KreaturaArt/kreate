//! A story as a player of another language reads it (spec §10.3.4), for `kreate preview`: a file
//! of it with what each text shows in that language in the text's place, and above it a comment
//! with its line ID, how its translation stands, and the source's text. A text of the data has
//! the lines that print it there too (data_printers.zig).
//!
//! All else is the file as it is, so that the two can be read side by side. Nothing reads the
//! result but people: a plural has the language's forms, and the names in the code stay.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate_data = @import("kreate_data");
const data_printers = @import("data_printers.zig");
const language_packs = @import("language_packs.zig");
const line_lock = @import("line_lock.zig");
const story_files = @import("story_files.zig");
const tokenizer = @import("tokenizer.zig");
const translation_units = @import("translation_units.zig");

const File = story_files.File;
const LineStarts = @import("core").source_place.LineStarts;
const Shown = language_packs.Shown;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const Writer = std.Io.Writer;
const none = translation_units.none;

/// Of the lines that print a text of the data; the others are counted.
const printers_shown_max = 8;

pub const Story = struct {
    files: []const File,
    units: *const Units,
    /// Each unit's line in the lock file, and what it shows, or null for the source's text.
    lines: []const *const line_lock.Line,
    shown: []const ?Shown,
    printers: *const data_printers.Printers,
    /// The language.
    code: []const u8,
};

/// The preview of file `file` of `story`, or null for one that has none: a schema, or a data
/// file without a text.
pub fn of_file(arena: Allocator, story: *const Story, file: u32) Allocator.Error!?[]const u8 {
    assert(story.lines.len == story.units.list.len);
    assert(story.shown.len == story.units.list.len);
    const source = story.files[file].bytes;
    var spans: std.ArrayList(Span) = .empty;
    const starts = try arena.alloc(u32, source.len + 1);
    const line_starts: LineStarts = .init(source, starts);
    for (story.units.list, 0..) |*unit, index| {
        if (unit.at.file != file) continue;
        const line_start = line_starts.starts[unit.at.line - 1];
        try spans.append(arena, .of(source, unit, @intCast(index), line_start));
    }
    if (spans.items.len == 0 and story.files[file].kind != .script) return null;
    std.mem.sort(Span, spans.items, {}, Span.stands_before);
    var written: Writer.Allocating = .init(arena);
    const preview: Preview = .{
        .arena = arena,
        .story = story,
        .source = source,
        .spans = spans.items,
        .writer = &written.writer,
    };
    preview.write() catch return error.OutOfMemory;
    return written.written();
}

/// Where a unit's text stands in its file.
const Span = struct {
    unit: u32,
    /// Where the line starts that the text begins on.
    line_start: u32,
    start: u32,
    end: u32,

    fn of(source: []const u8, unit: *const Unit, index: u32, line_start: u32) Span {
        const start = offset_of(source, line_start, unit.at.column);
        var span: Span = .{ .unit = index, .line_start = line_start, .start = start, .end = start };
        if (unit.message == none) {
            span.end = value_end(source, start);
        } else {
            var tokens: tokenizer.Tokenizer = .init_at(source, start);
            const token = tokens.next();
            assert(token.tag.is_line_token());
            // The text ends its token, but for the spaces after it.
            span.end = @intCast(std.mem.trimEnd(u8, source[0..token.end], " ").len);
            span.start = span.end - @as(u32, @intCast(unit.forms[0].len));
            assert(std.mem.eql(u8, source[span.start..span.end], unit.forms[0]));
        }
        assert(span.start < span.end);
        return span;
    }

    fn stands_before(_: void, left: Span, right: Span) bool {
        return left.start < right.start;
    }
};

/// The byte at `column`, in code points, of the line that starts at `line_start`.
fn offset_of(source: []const u8, line_start: u32, column: u32) u32 {
    assert(column >= 1);
    var offset = line_start;
    for (1..column) |_| {
        // The story linked, so its files are UTF-8.
        offset += std.unicode.utf8ByteSequenceLength(source[offset]) catch unreachable;
    }
    assert(offset < source.len);
    return offset;
}

/// Where the value at `start` of a data file ends: a string, its lines, or a list of them.
fn value_end(source: []const u8, start: u32) u32 {
    var tokens: kreate_data.tokenizer.Tokenizer = .init(source);
    tokens.index = start;
    const first = tokens.next();
    assert(first.start == start);
    var end = first.end;
    switch (first.tag) {
        .string, .string_escaped => {},
        .string_line => while (true) {
            const token = tokens.next();
            if (token.tag != .string_line) break;
            end = token.end;
        },
        .bracket_left => while (true) {
            const token = tokens.next();
            assert(token.tag != .end_of_file and token.tag != .bracket_left);
            end = token.end;
            if (token.tag == .bracket_right) break;
        },
        // The unit is a text or a list of its forms.
        else => unreachable,
    }
    assert(end > start);
    return end;
}

const Preview = struct {
    arena: Allocator,
    story: *const Story,
    source: []const u8,
    /// The texts of the file, by where they stand.
    spans: []const Span,
    writer: *Writer,

    const Error = Writer.Error || Allocator.Error;

    fn write(preview: *const Preview) Error!void {
        const writer = preview.writer;
        const source = preview.source;
        try writer.print("// Written by `kreate preview {s}`, which writes it anew: change " ++
            "nothing here.\n", .{preview.story.code});
        var copied: u32 = 0;
        var commented: usize = 0;
        for (preview.spans, 0..) |*span, index| {
            if (index == commented) {
                try writer.writeAll(source[copied..span.line_start]);
                copied = span.line_start;
                commented = try preview.write_comments(index);
            }
            assert(copied <= span.start);
            try writer.writeAll(source[copied..span.start]);
            try preview.write_text(span);
            copied = span.end;
        }
        assert(commented == preview.spans.len);
        try writer.writeAll(source[copied..]);
    }

    /// The comments of the text at `first`, and of those after it on the same lines, for which
    /// there is no other place. Gives the first text after them.
    fn write_comments(preview: *const Preview, first: usize) Error!usize {
        const line_start = preview.spans[first].line_start;
        const line = preview.source[line_start..];
        const indent = line[0 .. line.len - std.mem.trimStart(u8, line, " \t").len];
        var next = first;
        while (next < preview.spans.len) : (next += 1) {
            const span = &preview.spans[next];
            if (next > first and span.line_start >= preview.spans[next - 1].end) break;
            try preview.write_comment(span.unit, indent);
        }
        assert(next > first);
        return next;
    }

    fn write_comment(preview: *const Preview, unit_index: u32, indent: []const u8) Error!void {
        const writer = preview.writer;
        const story = preview.story;
        const unit = &story.units.list[unit_index];
        try writer.print("{s}// {s}", .{ indent, story.lines[unit_index].id.text() });
        if (story.shown[unit_index]) |*shown| {
            if (!shown.is_own) try writer.print(", in {s}", .{shown.code.text()});
            if (shown.is_stale) try writer.writeAll(", changed since");
            try writer.writeAll(": ");
            for (unit.forms, 0..) |form, index| {
                if (index > 0) try writer.writeAll(" / ");
                try write_source(writer, form, indent);
            }
            try writer.writeByte('\n');
        } else {
            try writer.writeAll(", not translated\n");
        }
        try preview.write_printers(unit, indent);
    }

    fn write_printers(preview: *const Preview, unit: *const Unit, indent: []const u8) Error!void {
        const writer = preview.writer;
        const units = preview.story.units;
        const printers = try preview.story.printers.of(preview.arena, unit);
        if (printers.len == 0) return;
        try writer.print("{s}// printed by ", .{indent});
        const count = @min(printers.len, printers_shown_max);
        for (printers[0..count], 0..) |printer, index| {
            const at = units.list[printer].at;
            if (index > 0) try writer.writeAll(", ");
            try writer.print("{s}:{d}", .{ units.linked.files[at.file].path, at.line });
        }
        if (printers.len > count) try writer.print(" and {d} more", .{printers.len - count});
        try writer.writeByte('\n');
    }

    /// What stands in the place of the text at `span`.
    fn write_text(preview: *const Preview, span: *const Span) Error!void {
        const writer = preview.writer;
        const written = preview.source[span.start..span.end];
        const shown = preview.story.shown[span.unit] orelse return writer.writeAll(written);
        const unit = &preview.story.units.list[span.unit];
        if (unit.message != none) return writer.writeAll(shown.forms[0]);
        if (unit.kind == .plural) {
            try writer.writeByte('[');
            for (shown.forms, 0..) |form, index| {
                if (index > 0) try writer.writeAll(", ");
                try kreate_data.values.write_string(form, writer);
            }
            return writer.writeByte(']');
        }
        if (written[0] != '\\') return kreate_data.values.write_string(shown.forms[0], writer);
        // A text written as lines stays one.
        const line = preview.source[span.line_start..];
        const indent = line[0 .. line.len - std.mem.trimStart(u8, line, " \t").len];
        var lines = std.mem.splitScalar(u8, shown.forms[0], '\n');
        var is_first = true;
        while (lines.next()) |text| {
            if (!is_first) try writer.print("\n{s}", .{indent});
            is_first = false;
            try writer.print("\\\\{s}", .{text});
        }
    }
};

/// Writes `text` in a comment that starts with `indent`: each of its lines has its own.
fn write_source(writer: *Writer, text: []const u8, indent: []const u8) Writer.Error!void {
    for (text) |byte| {
        switch (byte) {
            '\n' => try writer.print("\n{s}//   ", .{indent}),
            // No comment holds one.
            0...'\n' - 1, '\n' + 1...0x1f, 0x7f => try writer.writeByte(' '),
            else => try writer.writeByte(byte),
        }
    }
}
