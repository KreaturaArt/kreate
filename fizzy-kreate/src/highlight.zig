//! The colours of a story's files, by the captures of each grammar's highlights: scripts
//! (tree-sitter-kreate), story tests (tree-sitter-krtest), and Ziggy's documents and schemas
//! (ziggy/README.md).
//!
//! fizzy asks on every frame, so the colours follow its theme: one table is for dark themes and
//! one for light ones. For a capture it takes the last entry whose name the capture starts with.

const std = @import("std");
const dvui = @import("dvui");
const sdk = @import("fizzy_sdk");
const script_grammar = @import("tree-sitter-kreate");
const test_grammar = @import("tree-sitter-krtest");
const ziggy_grammars = @import("ziggy-grammars");

const assert = std.debug.assert;

const Colour = struct {
    capture: []const u8,
    dark: u24,
    light: u24,
};

/// The text a reader sees isn't captured, and keeps the theme's own colour.
const colours = [_]Colour{
    .{ .capture = "variable", .dark = 0xd8dee9, .light = 0x24292f },
    .{ .capture = "variable.member", .dark = 0x62c4d0, .light = 0x00707c },
    .{ .capture = "variable.parameter", .dark = 0xd8dee9, .light = 0x24292f },
    .{ .capture = "keyword", .dark = 0xd79aeb, .light = 0x8e24aa },
    .{ .capture = "function", .dark = 0x7cbcf5, .light = 0x1259c3 },
    .{ .capture = "function.builtin", .dark = 0x4fd0dd, .light = 0x00707c },
    .{ .capture = "function.macro", .dark = 0xe0ab78, .light = 0xa04a00 },
    .{ .capture = "type", .dark = 0xe8c88a, .light = 0x7d5700 },
    .{ .capture = "label", .dark = 0x8ad2d2, .light = 0x0e6e6e },
    .{ .capture = "constant", .dark = 0xe0ab78, .light = 0xa04a00 },
    .{ .capture = "number", .dark = 0xe0ab78, .light = 0xa04a00 },
    .{ .capture = "string", .dark = 0xa3cf85, .light = 0x2e7018 },
    .{ .capture = "string.escape", .dark = 0x62c4d0, .light = 0x00707c },
    .{ .capture = "attribute", .dark = 0xdcc285, .light = 0x845410 },
    .{ .capture = "markup", .dark = 0xa3dcfe, .light = 0x0a5c99 },
    .{ .capture = "comment", .dark = 0xa3a8b3, .light = 0x5f656e },
    .{ .capture = "comment.documentation", .dark = 0xb4bbc9, .light = 0x4c535d },
    .{ .capture = "punctuation", .dark = 0xb4bbc9, .light = 0x4c535d },
    .{ .capture = "punctuation.special", .dark = 0xf08e96, .light = 0xb3122a },
    .{ .capture = "operator", .dark = 0x93e0ff, .light = 0x0f6480 },
    .{ .capture = "error", .dark = 0xff8f8f, .light = 0xc00000 },
};

const styles_dark = styles_of("dark");
const styles_light = styles_of("light");

fn styles_of(comptime theme: []const u8) [colours.len]sdk.HighlightStyle {
    var styles: [colours.len]sdk.HighlightStyle = undefined;
    for (&styles, colours) |*style, colour| {
        const text = dvui_colour(@field(colour, theme));
        style.* = .{ .name = colour.capture, .opts = .{ .color_text = .{ .color = text } } };
    }
    return styles;
}

fn dvui_colour(value: u24) dvui.Color {
    return .{
        .r = @truncate(value >> 16),
        .g = @truncate(value >> 8),
        .b = @truncate(value),
        .a = 0xff,
    };
}

/// `sdk.LanguageSupport.VTable.treeSitterHighlight`.
pub fn tree_sitter_highlight(_: *anyopaque, extension: []const u8) ?sdk.TreeSitterHighlight {
    if (!dvui.useTreeSitter) return null;
    return highlight_for(kind_of(extension) orelse return null, dvui.themeGet().dark);
}

const Kind = enum { script, story_test, data, schema };

/// `.kreate` is also the extension of a linked story, which isn't text.
const extensions = [_]struct { []const u8, Kind }{
    .{ ".krt", .script },
    .{ ".kreate", .script },
    .{ ".krtest", .story_test },
    .{ ".ziggy", .data },
    .{ ".ziggy-schema", .schema },
};

fn kind_of(extension: []const u8) ?Kind {
    for (extensions) |entry| {
        const known, const kind = entry;
        assert(known[0] == '.');
        if (std.ascii.eqlIgnoreCase(extension, known)) return kind;
    }
    return null;
}

fn highlight_for(kind: Kind, is_dark: bool) sdk.TreeSitterHighlight {
    const queries = switch (kind) {
        .script => script_grammar.queries.highlights,
        .story_test => test_grammar.queries.highlights,
        .data => ziggy_grammars.data().highlights,
        .schema => ziggy_grammars.schema().highlights,
    };
    assert(queries.len > 0);
    return .{
        // The hook's type has no const; the runtime only reads the language.
        .language = switch (kind) {
            .script => @ptrCast(@constCast(script_grammar.language())),
            .story_test => @ptrCast(@constCast(test_grammar.language())),
            .data => @ptrCast(@constCast(ziggy_grammars.data().language)),
            .schema => @ptrCast(@constCast(ziggy_grammars.schema().language)),
        },
        .queries = queries,
        .highlights = if (is_dark) &styles_dark else &styles_light,
    };
}

const testing = std.testing;
const c = dvui.c;

test "a story's files are ours, and nothing else is" {
    for ([_][]const u8{ ".krt", ".kreate", ".KRT" }) |extension| {
        try testing.expectEqual(.script, kind_of(extension));
    }
    try testing.expectEqual(.story_test, kind_of(".krtest"));
    try testing.expectEqual(.data, kind_of(".ziggy"));
    try testing.expectEqual(.schema, kind_of(".ziggy-schema"));
    for ([_][]const u8{ "", ".", "krt", ".po", ".zig" }) |extension| {
        try testing.expectEqual(null, kind_of(extension));
    }
}

/// The colour behind a document's text in fizzy's themes, their `window.fill` (its `Editor.zig`):
/// Fizzy Dark and Strawberry, and Fizzy Light.
const backgrounds_dark = [_]u24{ 0x1c1d24, 0x600c20 };
const backgrounds_light = [_]u24{0xf0f0f5};

/// The contrast that WCAG 2 asks of text (level AA).
const contrast_min: f64 = 4.5;

test "every colour can be read on fizzy's own themes" {
    for (colours) |colour| {
        for (backgrounds_dark) |background| {
            errdefer std.debug.print("dark {s}\n", .{colour.capture});
            try testing.expect(contrast(colour.dark, background) >= contrast_min);
        }
        for (backgrounds_light) |background| {
            errdefer std.debug.print("light {s}\n", .{colour.capture});
            try testing.expect(contrast(colour.light, background) >= contrast_min);
        }
    }
}

fn contrast(first: u24, second: u24) f64 {
    const lighter = @max(luminance(first), luminance(second));
    const darker = @min(luminance(first), luminance(second));
    return (lighter + 0.05) / (darker + 0.05);
}

fn luminance(value: u24) f64 {
    const colour = dvui_colour(value);
    return 0.2126 * linear(colour.r) + 0.7152 * linear(colour.g) + 0.0722 * linear(colour.b);
}

fn linear(channel: u8) f64 {
    const part = @as(f64, @floatFromInt(channel)) / 255;
    return if (part <= 0.04045) part / 12.92 else std.math.pow(f64, (part + 0.055) / 1.055, 2.4);
}

test "every capture of the grammars' queries has a colour" {
    for (std.enums.values(Kind)) |kind| try expect_colours(kind);
}

fn expect_colours(kind: Kind) !void {
    const highlight = highlight_for(kind, true);
    var offset: u32 = 0;
    var problem: c.TSQueryError = 0;
    const query = c.ts_query_new(
        @ptrCast(@alignCast(highlight.language)),
        highlight.queries.ptr,
        @intCast(highlight.queries.len),
        &offset,
        &problem,
    ) orelse {
        std.debug.print("query error {d} at {d}\n", .{ problem, offset });
        return error.InvalidQuery;
    };
    defer c.ts_query_delete(query);

    const captures_count = c.ts_query_capture_count(query);
    try testing.expect(captures_count > 0);
    for (0..captures_count) |index| {
        var length: u32 = 0;
        const name = c.ts_query_capture_name_for_id(query, @intCast(index), &length)[0..length];
        errdefer std.debug.print("capture {s}\n", .{name});
        try testing.expect(has_colour(name));
    }
}

test "a schema's default has the colours of a document's value" {
    const defaults = [_]struct { []const u8, []const u8 }{
        .{ "1.5", "number" },
        .{ "true", "constant.builtin" },
        .{ "null", "constant.builtin" },
        .{ ".plain", "constant" },
        .{ "\"x\"", "string" },
    };
    for (defaults) |default| {
        const value, const capture = default;
        errdefer std.debug.print("default {s}\n", .{value});
        var buffer: [64]u8 = undefined;
        const schema = try std.fmt.bufPrint(&buffer, "$ = A struct A {{ a: B = {s} }}", .{value});
        const start: u32 = @intCast(std.mem.lastIndexOf(u8, schema, value).?);
        try expect_capture(.schema, schema, start, capture);
        try expect_capture(.data, value, 0, capture);
    }
}

/// The last capture that starts at `start` is the one that gives the colour.
fn expect_capture(kind: Kind, text: []const u8, start: u32, capture: []const u8) !void {
    const highlight = highlight_for(kind, true);
    const language: *const c.TSLanguage = @ptrCast(@alignCast(highlight.language));
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.OutOfMemory;
    defer c.ts_tree_delete(tree);
    const queries = highlight.queries;
    var offset: u32 = 0;
    var problem: c.TSQueryError = 0;
    const queries_length: u32 = @intCast(queries.len);
    const query = c.ts_query_new(language, queries.ptr, queries_length, &offset, &problem) orelse
        return error.InvalidQuery;
    defer c.ts_query_delete(query);
    const cursor = c.ts_query_cursor_new() orelse return error.OutOfMemory;
    defer c.ts_query_cursor_delete(cursor);
    c.ts_query_cursor_exec(cursor, query, c.ts_tree_root_node(tree));
    var found: []const u8 = "";
    var match: c.TSQueryMatch = undefined;
    var index: u32 = 0;
    // Every capture is of a part of the text, and few are of the same one.
    for (0..text.len * 8) |_| {
        if (!c.ts_query_cursor_next_capture(cursor, &match, &index)) break;
        const one = match.captures[index];
        if (c.ts_node_start_byte(one.node) != start) continue;
        var length: u32 = 0;
        found = c.ts_query_capture_name_for_id(query, one.index, &length)[0..length];
    }
    try testing.expectEqualStrings(capture, found);
}

fn has_colour(capture: []const u8) bool {
    for (colours) |colour| {
        if (std.mem.startsWith(u8, capture, colour.capture)) return true;
    }
    return false;
}

test "a more exact name comes after the one it starts with, as the last match wins" {
    for (colours, 0..) |colour, index| {
        for (colours[0..index]) |earlier| {
            try testing.expect(!std.mem.startsWith(u8, earlier.capture, colour.capture));
        }
    }
}

test "the samples parse without an error in the runtime that fizzy brings" {
    const io = testing.io;
    var folder = try std.Io.Dir.cwd().openDir(io, "../samples", .{ .iterate = true });
    defer folder.close(io);
    var walker = try folder.walk(testing.allocator);
    defer walker.deinit();
    var counts: std.EnumArray(Kind, u32) = .initFill(0);
    while (try walker.next(io)) |entry| {
        const kind = kind_of(std.fs.path.extension(entry.path)) orelse continue;
        errdefer std.debug.print("file {s}\n", .{entry.path});
        const text = try folder.readFileAlloc(io, entry.path, testing.allocator, .unlimited);
        defer testing.allocator.free(text);
        try expect_parses(kind, text);
        counts.getPtr(kind).* += 1;
    }
    for (counts.values) |count| try testing.expect(count > 0);
}

fn expect_parses(kind: Kind, text: []const u8) !void {
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    const language = highlight_for(kind, true).language;
    try testing.expect(c.ts_parser_set_language(parser, @ptrCast(@alignCast(language))));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.OutOfMemory;
    defer c.ts_tree_delete(tree);
    try testing.expect(!c.ts_node_has_error(c.ts_tree_root_node(tree)));
}
