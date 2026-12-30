//! A hover's text (spec §11.5.7) as it is put together: sections of code or of words, in
//! Markdown for an editor that shows it, or else as plain text, and cut where it gets too long.

const std = @import("std");
const assert = std.debug.assert;
const lsp = @import("lsp");
const limits = @import("limits.zig");

const Allocator = std.mem.Allocator;
const MarkupContent = lsp.types.MarkupContent;
const Writer = std.Io.Writer;

const fence = "```";
const cut_mark = "…";

/// The language an editor colours a section of code as.
pub const Code = enum { kreate, ziggy };

pub const Page = struct {
    is_markdown: bool,
    text: Writer.Allocating,
    is_code: bool = false,

    pub fn init(arena: Allocator, is_markdown: bool) Page {
        return .{ .is_markdown = is_markdown, .text = .init(arena) };
    }

    pub fn writer(page: *Page) *Writer {
        return &page.text.writer;
    }

    /// Starts a section of words.
    pub fn start_words(page: *Page) Writer.Error!void {
        assert(!page.is_code);
        if (page.text.written().len > 0) try page.writer().writeAll("\n\n");
    }

    pub fn start_code(page: *Page, code: Code) Writer.Error!void {
        try page.start_words();
        page.is_code = true;
        if (page.is_markdown) try page.writer().print(fence ++ "{t}\n", .{code});
    }

    pub fn end_code(page: *Page) Writer.Error!void {
        assert(page.is_code);
        page.is_code = false;
        if (page.is_markdown) try page.writer().writeAll("\n" ++ fence);
    }

    /// Code among words: a name or a path.
    pub fn write_name(
        page: *Page,
        comptime format: []const u8,
        arguments: anytype,
    ) Writer.Error!void {
        assert(!page.is_code);
        const tick = if (page.is_markdown) "`" else "";
        try page.writer().print("{s}" ++ format ++ "{s}", .{tick} ++ arguments ++ .{tick});
    }

    /// The bytes from `start` to `end` of `source`, at most `lines_max` lines of them, each
    /// without the spaces its first line starts with.
    pub fn write_lines(
        page: *Page,
        source: []const u8,
        start: u32,
        end: u32,
        lines_max: u32,
    ) Writer.Error!void {
        assert(page.is_code and lines_max > 0);
        assert(start <= end and end <= source.len);
        const before = std.mem.lastIndexOfScalar(u8, source[0..start], '\n');
        const line_start = if (before) |at| at + 1 else 0;
        const line = source[line_start..end];
        const indent = line.len - std.mem.trimStart(u8, line, " ").len;
        var lines = std.mem.splitScalar(u8, source[start..end], '\n');
        for (0..lines_max) |index| {
            const text = std.mem.trimEnd(u8, lines.next() orelse return, "\r");
            if (index > 0) try page.writer().writeByte('\n');
            const spaces = text.len - std.mem.trimStart(u8, text, " ").len;
            try page.writer().writeAll(if (index == 0) text else text[@min(indent, spaces)..]);
        }
        if (lines.next() != null) try page.writer().writeAll("\n" ++ cut_mark);
    }

    /// What was written, at most `limits.hover_bytes_max` bytes of it.
    pub fn finish(page: *Page) Writer.Error!MarkupContent {
        assert(!page.is_code);
        const written = page.text.written();
        assert(written.len > 0);
        const room = limits.hover_bytes_max - "\n".len - cut_mark.len - "\n".len - fence.len;
        if (written.len > limits.hover_bytes_max) {
            const kept = cut(written[0..room]);
            const is_code = page.is_markdown and ends_in_code(kept);
            page.text.shrinkRetainingCapacity(kept.len);
            try page.writer().writeAll("\n" ++ cut_mark);
            if (is_code) try page.writer().writeAll("\n" ++ fence);
        }
        const value = page.text.written();
        assert(value.len <= limits.hover_bytes_max);
        return .{ .kind = if (page.is_markdown) .markdown else .plaintext, .value = value };
    }
};

/// Whether `text` opens a section of code that it doesn't close. A schema's docs may hold some.
fn ends_in_code(text: []const u8) bool {
    var is_code = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, fence)) is_code = !is_code;
    }
    return is_code;
}

/// The whole lines of `text`, or if its last one is long, the whole code points.
fn cut(text: []const u8) []const u8 {
    assert(text.len > 4);
    if (std.mem.lastIndexOfScalar(u8, text, '\n')) |at| {
        if (at >= text.len / 2) return text[0..at];
    }
    var end = text.len;
    for (0..3) |_| {
        if (text[end - 1] & 0xc0 != 0x80) break;
        end -= 1;
    }
    // The last byte that starts one, which may go on past the cut.
    return text[0 .. end - 1];
}

test "a page in Markdown and as plain text" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    const source = "a\n    b(\n        c,\r\n    )\n  d\n";
    for ([_]bool{ true, false }, [_][]const u8{
        "```ziggy\nb(\n    c,\n…\n```\n\nIt is `b 1`.",
        "b(\n    c,\n…\n\nIt is b 1.",
    }) |is_markdown, expected| {
        var page: Page = .init(memory.allocator(), is_markdown);
        try page.start_code(.ziggy);
        try page.write_lines(source, 6, 27, 2);
        try page.end_code();
        try page.start_words();
        try page.writer().writeAll("It is ");
        try page.write_name("b {d}", .{1});
        try page.writer().writeAll(".");
        const content = try page.finish();
        try std.testing.expectEqualStrings(expected, content.value);
    }
}

test "a page that is too long is cut at a line, with its code closed" {
    var memory: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer memory.deinit();
    for ([_][]const u8{ "0123456\n", "é" }) |piece| {
        var page: Page = .init(memory.allocator(), true);
        try page.start_code(.kreate);
        for (0..limits.hover_bytes_max / 2) |_| try page.writer().writeAll(piece);
        try page.end_code();
        const value = (try page.finish()).value;
        try std.testing.expect(value.len <= limits.hover_bytes_max);
        try std.testing.expect(value.len > limits.hover_bytes_max - 32);
        try std.testing.expect(std.unicode.utf8ValidateSlice(value));
        try std.testing.expect(std.mem.endsWith(u8, value, "\n…\n```"));
    }
}
