//! A kreate editor with syntax highlighting: dvui's TextEntryWidget and tree-sitter-kreate.
//!
//! `kreate-editor [file.krt]` opens a `.krt` or `.kreate` file, or the showcase. The status
//! line counts the parse errors and shows where the first one is; "Syntax tree" shows the
//! tree beside the text.

const std = @import("std");
const dvui = @import("dvui");
const kreate = @import("tree-sitter-kreate");

const c = dvui.c;

/// spec §13.1: a source file holds at most 1 MiB.
const source_bytes_max: u32 = 1024 * 1024;
/// The syntax tree view shows at most this much of the tree's text.
const tree_text_bytes_max: u32 = 64 * 1024;
/// The error walk visits at most this many nodes; a 1 MiB file has fewer.
const nodes_visited_max: u32 = 4 * 1024 * 1024;

pub const dvui_app: dvui.App = .{
    .config = .{ .options = .{
        .size = .{ .w = 1000, .h = 700 },
        .min_size = .{ .w = 400, .h = 300 },
        .title = "kreate syntax highlighting",
        .app = "kreate-editor",
        .org = "kreate",
    } },
    .initFn = app_init,
    .deinitFn = app_deinit,
    .frameFn = app_frame,
};

pub const main = dvui.App.main;
pub const panic = dvui.App.panic;
pub const std_options: std.Options = .{ .logFn = dvui.App.logFn };

/// Capture names to colours. dvui picks the last entry whose name starts the capture's
/// name, so specific names come after general ones.
const highlights = [_]dvui.SyntaxHighlight{
    highlight("variable", 0xd8dee9),
    highlight("variable.member", 0x56b6c2),
    highlight("keyword", 0xc678dd),
    highlight("function", 0x61afef),
    highlight("function.builtin", 0x2bbac5),
    highlight("function.macro", 0xd19a66),
    highlight("type", 0xe5c07b),
    highlight("label", 0x7ec7c7),
    highlight("constant", 0xd19a66),
    highlight("number", 0xd19a66),
    highlight("string", 0x98c379),
    highlight("string.escape", 0x56b6c2),
    highlight("attribute", 0xd7ba7d),
    highlight("markup", 0x9cdcfe),
    highlight("comment", 0x7f848e),
    highlight("comment.documentation", 0xa0a8b7),
    highlight("punctuation", 0xabb2bf),
    highlight("punctuation.special", 0xe06c75),
    highlight("operator", 0x89ddff),
    highlight("error", 0xff5555),
};

fn highlight(name: []const u8, rgb: u24) dvui.SyntaxHighlight {
    const color: dvui.Color = .{
        .r = @truncate(rgb >> 16),
        .g = @truncate(rgb >> 8),
        .b = @truncate(rgb),
    };
    return .{ .name = name, .opts = .{ .color_text = .{ .color = color } } };
}

/// What the status line shows: the error nodes and where the first one starts.
const Status = struct {
    errors: u32 = 0,
    first_row: u32 = 0,
    first_column: u32 = 0,
};

var source: []u8 = &.{};
var status: Status = .{};
var show_tree: bool = false;
var tree_text: []u8 = &.{};
var status_parser: ?*c.TSParser = null;

fn language() *c.TSLanguage {
    return @ptrCast(@constCast(kreate.language()));
}

fn app_init(_: *dvui.Window) !void {
    const init = dvui.App.main_init.?;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) {
        std.log.err("usage: {s} [file.krt]", .{args[0]});
        return error.InvalidArguments;
    }
    source = if (args.len == 2)
        try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], init.gpa, .limited(source_bytes_max))
    else
        try init.gpa.dupe(u8, @embedFile("showcase"));
    std.debug.assert(source.len <= source_bytes_max);

    status_parser = c.ts_parser_new() orelse return error.OutOfMemory;
    if (!c.ts_parser_set_language(status_parser, language())) return error.IncompatibleLanguage;
    try refresh(init.gpa, source);
}

fn app_deinit(_: *dvui.Window) void {
    const init = dvui.App.main_init orelse return;
    init.gpa.free(source);
    init.gpa.free(tree_text);
    if (status_parser) |parser| c.ts_parser_delete(parser);
}

fn app_frame() !dvui.App.Result {
    const init = dvui.App.main_init.?;
    var column = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
    defer column.deinit();

    status_bar();
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both });
    defer row.deinit();

    var editor: dvui.TextEntryWidget = undefined;
    editor.init(@src(), .{
        .placeholder = "Write kreate here...",
        .multiline = true,
        .cache_layout = false,
        .scroll_horizontal = true,
        .text = .{ .buffer_dynamic = .{
            .allocator = init.gpa,
            .backing = &source,
            .limit = source_bytes_max,
        } },
        .tree_sitter = .{
            .language = language(),
            .queries = kreate.queries.highlights,
            .highlights = &highlights,
        },
    }, .{
        .expand = .both,
        .font = .theme(.mono),
        .margin = .all(12),
    });
    editor.processEvents();
    editor.draw();
    const changed = editor.text_changed;
    const text = editor.textGet();
    editor.deinit();
    if (changed) try refresh(init.gpa, text);

    if (show_tree) {
        var scroll = dvui.scrollArea(@src(), .{}, .{
            .expand = .both,
            .min_size_content = .{ .w = 360 },
        });
        defer scroll.deinit();
        dvui.labelNoFmt(@src(), tree_text, .{}, .{ .font = .theme(.mono) });
    }
    return .ok;
}

fn status_bar() void {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer bar.deinit();
    _ = dvui.checkbox(@src(), &show_tree, "Syntax tree", .{});
    if (status.errors == 0) {
        dvui.label(@src(), "No errors", .{}, .{ .gravity_y = 0.5 });
    } else {
        dvui.label(@src(), "{d} error{s}, the first at line {d}, column {d}", .{
            status.errors,
            if (status.errors == 1) "" else "s",
            status.first_row + 1,
            status.first_column + 1,
        }, .{ .gravity_y = 0.5, .color_text = highlights[highlights.len - 1].opts.color_text });
    }
}

/// Reparses `text` for the status line and the syntax tree view.
fn refresh(gpa: std.mem.Allocator, text: []const u8) !void {
    std.debug.assert(text.len <= source_bytes_max);
    const parser = status_parser.?;
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    const root = c.ts_tree_root_node(tree);
    status = find_errors(root);

    const string = c.ts_node_string(root);
    defer std.c.free(string);
    const full = std.mem.span(string);
    const shown = full[0..@min(full.len, tree_text_bytes_max)];
    gpa.free(tree_text);
    tree_text = try gpa.dupe(u8, shown);
}

/// Counts the ERROR, MISSING, `unclosed_inline` and `unclosed_block` nodes, depth first.
fn find_errors(root: c.TSNode) Status {
    var result: Status = .{};
    var cursor = c.ts_tree_cursor_new(root);
    defer c.ts_tree_cursor_delete(&cursor);
    var visited: u32 = 0;
    while (visited < nodes_visited_max) : (visited += 1) {
        const node = c.ts_tree_cursor_current_node(&cursor);
        if (is_error(node)) {
            if (result.errors == 0) {
                const point = c.ts_node_start_point(node);
                result.first_row = point.row;
                result.first_column = point.column;
            }
            result.errors += 1;
        }
        if (c.ts_tree_cursor_goto_first_child(&cursor)) continue;
        if (c.ts_tree_cursor_goto_next_sibling(&cursor)) continue;
        // Climb until a parent has a next sibling, or the walk is back at the root.
        while (true) {
            if (!c.ts_tree_cursor_goto_parent(&cursor)) return result;
            if (c.ts_tree_cursor_goto_next_sibling(&cursor)) break;
        }
    }
    std.debug.assert(visited == nodes_visited_max);
    return result;
}

fn is_error(node: c.TSNode) bool {
    if (c.ts_node_is_error(node) or c.ts_node_is_missing(node)) return true;
    const kind = std.mem.span(c.ts_node_type(node));
    return std.mem.startsWith(u8, kind, "unclosed_");
}

// ------------------------------------------------------------------------------- tests

const testing = std.testing;

fn query_new(text: []const u8) !*c.TSQuery {
    var error_offset: u32 = 0;
    var error_type: c.TSQueryError = c.TSQueryErrorNone;
    const length: u32 = @intCast(text.len);
    return c.ts_query_new(language(), text.ptr, length, &error_offset, &error_type) orelse {
        std.debug.print("query error {d} at byte {d}\n", .{ error_type, error_offset });
        return error.InvalidQuery;
    };
}

/// The palette entry dvui picks for a capture name: the last whose name starts it.
fn palette_index(capture_name: []const u8) ?u32 {
    var index: u32 = highlights.len;
    while (index > 0) {
        index -= 1;
        if (std.mem.startsWith(u8, capture_name, highlights[index].name)) return index;
    }
    return null;
}

fn parse_status(text: []const u8) !Status {
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    return find_errors(c.ts_tree_root_node(tree));
}

test "the highlight query compiles" {
    const query = try query_new(kreate.queries.highlights);
    defer c.ts_query_delete(query);
    try testing.expect(c.ts_query_capture_count(query) > 0);
}

test "every capture name has a colour" {
    const query = try query_new(kreate.queries.highlights);
    defer c.ts_query_delete(query);
    const count = c.ts_query_capture_count(query);
    var index: u32 = 0;
    while (index < count) : (index += 1) {
        var length: u32 = 0;
        const name = c.ts_query_capture_name_for_id(query, index, &length)[0..length];
        if (palette_index(name) == null) {
            std.debug.print("no colour for @{s}\n", .{name});
            return error.UncolouredCapture;
        }
    }
}

test "every colour is used by the showcase or an unclosed form" {
    var used: [highlights.len]bool = @splat(false);
    const sources = [_][]const u8{ @embedFile("showcase"), "function f = | a {x\n" };
    for (sources) |text| try mark_used(text, &used);
    for (used, 0..) |is_used, index| {
        if (!is_used) std.debug.print("unused colour {s}\n", .{highlights[index].name});
        try testing.expect(is_used);
    }
}

fn mark_used(text: []const u8, used: *[highlights.len]bool) !void {
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    const query = try query_new(kreate.queries.highlights);
    defer c.ts_query_delete(query);
    const cursor = c.ts_query_cursor_new() orelse return error.OutOfMemory;
    defer c.ts_query_cursor_delete(cursor);
    c.ts_query_cursor_exec(cursor, query, c.ts_tree_root_node(tree));

    var match: c.TSQueryMatch = undefined;
    var capture_index: u32 = 0;
    while (c.ts_query_cursor_next_capture(cursor, &match, &capture_index)) {
        var length: u32 = 0;
        const id = match.captures[capture_index].index;
        const name = c.ts_query_capture_name_for_id(query, id, &length)[0..length];
        used[palette_index(name).?] = true;
    }
}

test "the status line finds no error in the showcase" {
    const result = try parse_status(@embedFile("showcase"));
    try testing.expectEqual(@as(u32, 0), result.errors);
}

test "the status line finds the first error" {
    const text = "area a\ncard b\n    | fine\n    | broken {x\nend card\nend area\n";
    const result = try parse_status(text);
    try testing.expectEqual(@as(u32, 1), result.errors);
    try testing.expectEqual(@as(u32, 3), result.first_row);
    // An unclosed `{` is reported where its line ends.
    try testing.expectEqual(@as(u32, 15), result.first_column);
}
