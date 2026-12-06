//! A kreate editor with syntax highlighting: dvui's TextEntryWidget and tree-sitter-kreate.
//!
//! `kreate-editor [file.krt]` opens a `.krt` or `.kreate` file. The dropdown lists it first,
//! then every sample of the repository's `samples/` folder, the showcase first; each keeps its
//! edits while another is shown. "Syntax tree" shows the tree beside the text, scrolled with
//! it: each line lists the nodes that start on the source line beside it. The footer counts
//! the parse errors, with a button to the first one, and shows the cursor's line and column.

const std = @import("std");
const dvui = @import("dvui");
const kreate = @import("tree-sitter-kreate");
const samples = @import("samples");

const c = dvui.c;

/// spec §13.1: a source file holds at most 1 MiB.
const source_bytes_max: u32 = 1024 * 1024;
/// The syntax tree view holds at most this much text; past it, lines stay empty.
const tree_text_bytes_max: u32 = 8 * 1024 * 1024;
/// Spaces per level of depth in the syntax tree view.
const tree_indent: u32 = 2;
/// The error walk visits at most this many nodes; a 1 MiB file has fewer.
const nodes_visited_max: u32 = 4 * 1024 * 1024;
/// Files with mistakes in them, to try the footer's error list. Listed after the samples,
/// which all parse without errors.
const examples = [_]Document{
    .{ .name = "example/two_errors.krt", .original = @embedFile("two_errors") },
};
/// A file from the command line, the samples and the examples.
const documents_max: u32 = 1 + samples.all.len + examples.len;
/// The footer offers a Go to button for at most this many errors.
const errors_shown_max: u32 = 4;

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

fn highlight(name: []const u8, value: u24) dvui.SyntaxHighlight {
    return .{ .name = name, .opts = .{ .color_text = .{ .color = rgb(value) } } };
}

fn rgb(value: u24) dvui.Color {
    return .{ .r = @truncate(value >> 16), .g = @truncate(value >> 8), .b = @truncate(value) };
}

/// What the footer shows: the number of errors and where the first few start.
const Status = struct {
    errors: u32 = 0,
    locations: [errors_shown_max]Location = undefined,

    fn shown(self: *const Status) []const Location {
        return self.locations[0..@min(self.errors, errors_shown_max)];
    }

    fn eql(a: Status, b: Status) bool {
        if (a.errors != b.errors) return false;
        for (a.shown(), b.shown()) |location_a, location_b| {
            if (!std.meta.eql(location_a, location_b)) return false;
        }
        return true;
    }
};

/// An error: where it starts (row and column from 0, as tree-sitter counts), the bytes it
/// covers, and what kind it is.
const Location = struct {
    row: u32,
    column: u32,
    byte: u32,
    end_byte: u32,
    kind: ErrorKind,
    /// For `.missing`: the node type tree-sitter would have inserted.
    missing_type: [*:0]const u8 = "",
};

const ErrorKind = enum { syntax, missing, unclosed_inline, unclosed_block, unclosed_string };

/// Where the editor's cursor stands, for the footer (rows and columns count from 1) and for
/// the tree view (the byte).
const Cursor = struct {
    row: u32 = 1,
    column: u32 = 1,
    rows: u32 = 1,
    byte: u32 = 0,
};

/// A node's word in the tree text: the node (its bytes and symbol) and where its type stands.
const TreeEntry = struct {
    start_byte: u32,
    end_byte: u32,
    symbol: u16,
    text_start: u32,
    text_end: u32,
};

/// The colours of the chrome around the editor.
const colors = struct {
    const ok = rgb(0x98c379);
    const fail = rgb(0xe06c75);
    const dim = rgb(0x7f848e);
    const node = rgb(0x61afef);
    const field = rgb(0x5c6370);
    /// The tree view: the node under the cursor.
    const cursor_node = rgb(0x3e4451);
    const cursor_node_text = rgb(0xe5c07b);
};

/// Space around and between the panes.
const pane_gap: f32 = 8;

/// A file the dropdown offers: its name, its text as loaded, and the text being edited,
/// copied from `original` when the file is first shown.
const Document = struct {
    name: []const u8,
    original: []const u8,
    text: ?[]u8 = null,
};

var documents: [documents_max]Document = undefined;
var document_names: [documents_max][]const u8 = undefined;
var document_count: u32 = 0;
var selected: usize = 0;
var status: Status = .{};
var show_tree: bool = false;
/// Set by a footer "Go to" button: the next frame moves the cursor to that error.
var jump_to_error: ?u32 = null;
/// The editor's cursor, for the footer. The footer is laid out before the editor (dvui puts
/// bottom-aligned widgets first), so it shows the value of the frame before.
var editor_cursor: Cursor = .{};
var tree_text: []u8 = &.{};
var tree_entries: std.ArrayList(TreeEntry) = .empty;
/// The latest parse, kept to find the node under the cursor.
var parse_tree: ?*c.TSTree = null;
/// Where the highlighted node's word starts in the tree text, so the view scrolls to it only
/// when the cursor reaches another node, and otherwise leaves sideways scrolling to the user.
var tree_highlight_start: ?u32 = null;
/// Set when the highlighted node changes; cleared once the view could scroll to it (its width
/// is known only after it was laid out once).
var tree_reveal_pending: bool = false;
/// The tree view's scroll position, set to the editor's each frame.
var tree_scroll: dvui.ScrollInfo = .{ .vertical = .auto, .horizontal = .auto };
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
    var file: ?Document = null;
    if (args.len == 2) {
        const text = try std.Io.Dir.cwd().readFileAlloc(
            init.io,
            args[1],
            init.arena.allocator(),
            .limited(source_bytes_max),
        );
        // The dropdown shows the file name only, so a long path leaves room for the toolbar.
        file = .{ .name = std.fs.path.basename(args[1]), .original = text };
    }
    fill_documents(file);

    status_parser = c.ts_parser_new() orelse return error.OutOfMemory;
    if (!c.ts_parser_set_language(status_parser, language())) return error.IncompatibleLanguage;
    try refresh(init.gpa, try document_text(init.gpa, selected));
}

/// Lists `file` first when there is one, then the samples.
fn fill_documents(file: ?Document) void {
    document_count = 0;
    if (file) |document| add_document(document);
    inline for (samples.all) |sample| {
        add_document(.{ .name = "samples/" ++ sample.path, .original = sample.text });
    }
    for (examples) |example| add_document(example);
    selected = 0;
    std.debug.assert(document_count == documents_max - @intFromBool(file == null));
}

fn add_document(document: Document) void {
    std.debug.assert(document_count < documents_max);
    std.debug.assert(document.original.len <= source_bytes_max);
    documents[document_count] = document;
    document_names[document_count] = document.name;
    document_count += 1;
}

/// The text being edited for a document, copied from its original on first use.
fn document_text(gpa: std.mem.Allocator, index: usize) ![]u8 {
    std.debug.assert(index < document_count);
    const document = &documents[index];
    if (document.text == null) document.text = try gpa.dupe(u8, document.original);
    return document.text.?;
}

fn app_deinit(_: *dvui.Window) void {
    const init = dvui.App.main_init orelse return;
    for (documents[0..document_count]) |document| {
        if (document.text) |text| init.gpa.free(text);
    }
    init.gpa.free(tree_text);
    tree_entries.deinit(init.gpa);
    if (parse_tree) |tree| c.ts_tree_delete(tree);
    if (status_parser) |parser| c.ts_parser_delete(parser);
}

fn app_frame() !dvui.App.Result {
    const init = dvui.App.main_init.?;
    var column = dvui.box(@src(), .{ .dir = .vertical }, .{
        .expand = .both,
        .background = true,
        .style = .window,
    });
    defer column.deinit();

    if (toolbar()) try refresh(init.gpa, try document_text(init.gpa, selected));
    const cursor_shown = editor_cursor;
    const status_shown = status;
    footer();
    {
        var panes = dvui.box(@src(), .{ .dir = .horizontal, .equal_space = show_tree }, .{
            .expand = .both,
            .padding = .{ .x = pane_gap / 2, .w = pane_gap / 2 },
        });
        defer panes.deinit();
        const viewport_y = try editor_pane(init.gpa, &editor_cursor);
        if (show_tree) tree_pane(viewport_y);
    }
    // The footer showed last frame's cursor and errors; draw once more when they changed.
    const changed = !std.meta.eql(cursor_shown, editor_cursor) or !status_shown.eql(status);
    if (changed) dvui.refresh(null, @src(), null);
    return .ok;
}

/// The file dropdown and the tree toggle. Returns whether another document was chosen.
fn toolbar() bool {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .padding = .{ .x = pane_gap, .y = pane_gap, .w = pane_gap, .h = 0 },
    });
    defer bar.deinit();
    dvui.label(@src(), "kreate", .{}, .{
        .font = .theme(.heading),
        .gravity_y = 0.5,
        .padding = .{ .x = 0, .w = pane_gap * 2 },
    });
    const chosen = dvui.dropdown(
        @src(),
        document_names[0..document_count],
        .{ .choice = &selected },
        .{},
        .{
            .min_size_content = .{ .w = 320 },
            .max_size_content = .width(320),
            .gravity_y = 0.5,
        },
    );
    std.debug.assert(selected < document_count);
    _ = dvui.spacer(@src(), .{ .expand = .horizontal });
    _ = dvui.checkbox(@src(), &show_tree, "Syntax tree", .{ .gravity_y = 0.5 });
    return chosen;
}

/// The editor. Returns its scroll position, for the tree pane, and fills in the cursor.
fn editor_pane(gpa: std.mem.Allocator, cursor: *Cursor) !f32 {
    var editor: dvui.TextEntryWidget = undefined;
    editor.init(@src(), .{
        .placeholder = "Write kreate here...",
        .multiline = true,
        .cache_layout = false,
        .scroll_horizontal = true,
        .text = .{ .buffer_dynamic = .{
            .allocator = gpa,
            .backing = &documents[selected].text.?,
            .limit = source_bytes_max,
        } },
        .tree_sitter = .{
            .language = language(),
            .queries = kreate.queries.highlights,
            .highlights = &highlights,
        },
    }, pane_options(.{
        // One widget per document, so dvui keeps a parse tree for each.
        .id_extra = selected,
    }));
    if (jump_to_error) |index| {
        jump_to_error = null;
        std.debug.assert(index < status.shown().len);
        editor.textLayout.selection.moveCursor(status.locations[index].byte, false);
        editor.textLayout.scroll_to_cursor = true;
        dvui.focusWidget(editor.data().id, null, null);
    }
    editor.processEvents();
    editor.draw();
    const changed = editor.text_changed;
    const text = editor.textGet();
    cursor.* = cursor_position(text, editor.textLayout.selection.cursor);
    const viewport_y = editor.scroll.si.viewport.y;
    editor.deinit();
    if (changed) try refresh(gpa, text);
    return viewport_y;
}

/// The frame both panes share, so their lines stand side by side.
fn pane_options(extra: dvui.Options) dvui.Options {
    const base: dvui.Options = .{
        .expand = .both,
        .font = .theme(.mono),
        .margin = .all(pane_gap / 2),
        .border = dvui.TextEntryWidget.defaults.border,
        .corners = dvui.TextEntryWidget.defaults.corners,
    };
    return base.override(extra);
}

/// The syntax tree beside the editor, at the editor's scroll position. Its frame, padding
/// and font are the editor's, so each line stands beside the source line it describes.
fn tree_pane(viewport_y: f32) void {
    tree_scroll.viewport.y = viewport_y;
    const text = documents[selected].text orelse "";
    const byte = token_byte(text, editor_cursor.byte);
    const under_cursor = if (parse_tree) |tree|
        entry_at(c.ts_tree_root_node(tree), tree_entries.items, byte)
    else
        null;
    if (under_cursor) |entry| {
        if (tree_highlight_start != entry.text_start) {
            tree_highlight_start = entry.text_start;
            tree_reveal_pending = true;
        }
        if (tree_reveal_pending) {
            if (tree_scroll.viewport.w > 0) {
                reveal(entry);
                tree_reveal_pending = false;
            } else {
                dvui.refresh(null, @src(), null);
            }
        }
    } else {
        tree_highlight_start = null;
        tree_reveal_pending = false;
    }
    var scroll = dvui.scrollArea(@src(), .{
        .scroll_info = &tree_scroll,
        .vertical_bar = .hide,
    }, pane_options(.{ .background = true, .style = .content }));
    defer scroll.deinit();
    var layout = dvui.textLayout(@src(), .{ .break_lines = false }, .{
        .font = .theme(.mono),
        .padding = dvui.TextEntryWidget.defaults.padding,
        .background = false,
        .expand = .both,
    });
    defer layout.deinit();
    add_tree_text(layout, tree_text, under_cursor);
}

/// Scrolls the tree view sideways so the word of `entry` is visible.
fn reveal(entry: TreeEntry) void {
    std.debug.assert(entry.text_start <= entry.text_end);
    std.debug.assert(entry.text_end <= tree_text.len);
    const before = tree_text[0..entry.text_start];
    const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |index| index + 1 else 0;
    const font = (dvui.Options{ .font = .theme(.mono) }).fontGet();
    const character_width = font.textSize("M").w;
    const padding = dvui.TextEntryWidget.defaults.padding.?.x;
    const left = padding + character_width * @as(f32, @floatFromInt(entry.text_start - line_start));
    const width = character_width * @as(f32, @floatFromInt(entry.text_end - entry.text_start));
    const view = tree_scroll.viewport;
    const scroll_max = @max(0, tree_scroll.virtual_size.w - view.w);
    tree_scroll.viewport.x =
        reveal_offset(view.x, view.w, left, left + width, character_width * 4, scroll_max);
}

/// The scroll offset that shows `left..right` in a view of width `view_width` scrolled to
/// `view_x`, moving as little as possible, with `margin` to spare and within `0..scroll_max`.
fn reveal_offset(
    view_x: f32,
    view_width: f32,
    left: f32,
    right: f32,
    margin: f32,
    scroll_max: f32,
) f32 {
    std.debug.assert(left <= right);
    std.debug.assert(scroll_max >= 0);
    if (view_width <= 0) return view_x;
    var x = view_x;
    if (left < view_x) {
        x = left - margin;
    } else if (right > view_x + view_width) {
        x = right + margin - view_width;
    }
    return std.math.clamp(x, 0, scroll_max);
}

/// Adds the tree text word by word: node types, field names (dim) and errors (red), and
/// the node under the cursor highlighted.
fn add_tree_text(layout: *dvui.TextLayoutWidget, text: []const u8, under_cursor: ?TreeEntry) void {
    var start: usize = 0;
    var words: u32 = 0;
    while (start < text.len and words < tree_text_bytes_max) : (words += 1) {
        var word_end = start;
        while (word_end < text.len and text[word_end] != ' ' and text[word_end] != '\n') {
            word_end += 1;
        }
        var end = word_end;
        while (end < text.len and (text[end] == ' ' or text[end] == '\n')) end += 1;
        const word = text[start..word_end];
        const highlighted = if (under_cursor) |entry| entry.text_start == start else false;
        if (word.len > 0) layout.addText(word, if (highlighted) .{
            .color_text = .{ .color = colors.cursor_node_text },
            .color_fill = .{ .color = colors.cursor_node },
        } else .{
            .color_text = .{ .color = word_color(word) },
        });
        if (end > word_end) layout.addText(text[word_end..end], .{});
        start = end;
    }
    std.debug.assert(start == text.len);
}

fn word_color(word: []const u8) dvui.Color {
    if (std.mem.endsWith(u8, word, ":")) return colors.field;
    if (is_error_word(word)) return colors.fail;
    return colors.node;
}

/// The byte whose token the cursor at `cursor` stands on. A cursor right after a token (before
/// a space, a line end or the end of the text) stands on that token, as in most editors.
fn token_byte(text: []const u8, cursor: u32) u32 {
    std.debug.assert(text.len <= source_bytes_max);
    const at = @min(cursor, text.len);
    if (at == 0) return @intCast(at);
    const after_is_space = at == text.len or std.ascii.isWhitespace(text[at]);
    const before_is_space = std.ascii.isWhitespace(text[at - 1]);
    return @intCast(if (after_is_space and !before_is_space) at - 1 else at);
}

/// The tree entry of the smallest named node at `byte`, or of the nearest ancestor that has
/// one (the root has none).
fn entry_at(root: c.TSNode, entries: []const TreeEntry, byte: u32) ?TreeEntry {
    var node = c.ts_node_named_descendant_for_byte_range(root, byte, byte);
    var depth: u32 = 0;
    while (!c.ts_node_is_null(node) and depth < nodes_visited_max) : (depth += 1) {
        const start = c.ts_node_start_byte(node);
        const end = c.ts_node_end_byte(node);
        const symbol = c.ts_node_symbol(node);
        for (entries) |entry| {
            if (entry.start_byte == start and entry.end_byte == end and entry.symbol == symbol) {
                return entry;
            }
        }
        node = c.ts_node_parent(node);
    }
    return null;
}

fn is_error_word(word: []const u8) bool {
    return std.mem.eql(u8, word, "ERROR") or std.mem.eql(u8, word, "MISSING") or
        std.mem.startsWith(u8, word, "unclosed_");
}

/// One row per error (up to `errors_shown_max`), each with a Go to button, or "No errors";
/// the cursor position at the right of the last row, the window's bottom right corner.
fn footer() void {
    var bar = dvui.box(@src(), .{ .dir = .vertical }, .{
        .expand = .horizontal,
        .gravity_y = 1.0,
        .padding = .{ .x = pane_gap, .y = 0, .w = pane_gap, .h = pane_gap / 2 },
    });
    defer bar.deinit();
    const more = status.errors > errors_shown_max;
    if (status.errors == 0) footer_row(0, null, true);
    const shown = status.shown();
    for (shown, 0..) |location, index| {
        footer_row(@intCast(index), location, !more and index + 1 == shown.len);
    }
    if (more) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        dvui.label(@src(), "+{d} more", .{status.errors - errors_shown_max}, .{
            .gravity_y = 0.5,
            .color_text = .{ .color = colors.dim },
            .padding = .{ .x = 22 },
        });
        cursor_label();
    }
}

/// The cursor's line and column and the number of lines, right-aligned in its row.
fn cursor_label() void {
    _ = dvui.spacer(@src(), .{ .expand = .horizontal });
    dvui.label(@src(), "Ln {d}, Col {d}  \u{00b7}  {d} lines", .{
        editor_cursor.row,
        editor_cursor.column,
        editor_cursor.rows,
    }, .{ .gravity_y = 0.5, .color_text = .{ .color = colors.dim } });
}

fn footer_row(index: u32, location: ?Location, last: bool) void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .id_extra = index,
    });
    defer row.deinit();
    const color = if (location == null) colors.ok else colors.fail;
    const dot: dvui.IconRenderOptions = .{ .fill_color = .{ .color = color } };
    dvui.icon(@src(), "status", dvui.entypo.controller_record, dot, .{
        .gravity_y = 0.5,
        .min_size_content = .{ .h = 10 },
        .margin = .{ .w = 6 },
    });
    if (location) |found| {
        if (dvui.button(@src(), "Go to", .{}, .{ .gravity_y = 0.5 })) jump_to_error = index;
        dvui.label(@src(), "Line {d}, column {d}", .{ found.row + 1, found.column + 1 }, .{
            .gravity_y = 0.5,
            .color_text = .{ .color = color },
        });
        var buffer: [96]u8 = undefined;
        const text = documents[selected].text orelse "";
        dvui.labelNoFmt(@src(), describe(found, text, &buffer), .{}, .{
            .gravity_y = 0.5,
            .color_text = .{ .color = colors.dim },
        });
    } else {
        dvui.label(@src(), "No errors", .{}, .{
            .gravity_y = 0.5,
            .color_text = .{ .color = color },
        });
    }
    if (last) cursor_label();
}

/// What went wrong at `location`, in words, written into `buffer`.
fn describe(location: Location, text: []const u8, buffer: []u8) []const u8 {
    std.debug.assert(buffer.len >= 64);
    const snippet_bytes_max = 24;
    return switch (location.kind) {
        .unclosed_inline => "the `{` is not closed on its line",
        .unclosed_block => "a block is missing its `end` line",
        .unclosed_string => "the string is not closed on its line",
        .missing => std.fmt.bufPrint(buffer, "missing `{s}`", .{
            std.mem.span(location.missing_type),
        }) catch "missing a token",
        .syntax => blk: {
            const start = @min(location.byte, text.len);
            const end = @min(location.end_byte, text.len);
            var snippet = std.mem.trim(u8, text[start..end], " \t\r\n");
            if (std.mem.indexOfScalar(u8, snippet, '\n')) |line_end| snippet = snippet[0..line_end];
            if (snippet.len == 0) break :blk "unexpected input";
            const cut = snippet.len > snippet_bytes_max;
            break :blk std.fmt.bufPrint(buffer, "unexpected `{s}{s}`", .{
                snippet[0..@min(snippet.len, snippet_bytes_max)],
                if (cut) "\u{2026}" else "",
            }) catch "unexpected input";
        },
    };
}

/// The row and column (in characters) of byte `offset` in `text`, and its number of rows.
fn cursor_position(text: []const u8, offset: usize) Cursor {
    std.debug.assert(text.len <= source_bytes_max);
    const at = @min(offset, text.len);
    var result: Cursor = .{};
    for (text, 0..) |byte, index| {
        if (byte == '\n') {
            result.rows += 1;
            if (index < at) {
                result.row += 1;
                result.column = 1;
            }
        } else if (index < at and byte & 0xc0 != 0x80) {
            result.column += 1;
        }
    }
    std.debug.assert(result.row <= result.rows);
    result.byte = @intCast(at);
    return result;
}

/// Reparses `text` for the status line and the syntax tree view.
fn refresh(gpa: std.mem.Allocator, text: []const u8) !void {
    std.debug.assert(text.len <= source_bytes_max);
    const parser = status_parser.?;
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    const root = c.ts_tree_root_node(tree);
    status = find_errors(root);

    const lines: u32 = @intCast(std.mem.count(u8, text, "\n") + 1);
    tree_entries.clearRetainingCapacity();
    const next = try build_tree_text(gpa, root, lines, &tree_entries);
    gpa.free(tree_text);
    tree_text = next;
    if (parse_tree) |previous| c.ts_tree_delete(previous);
    parse_tree = tree;
}

/// One line per source line: the named nodes that start on it, in tree order, as
/// `field: type`. The first is indented by its depth.
fn build_tree_text(
    gpa: std.mem.Allocator,
    root: c.TSNode,
    lines: u32,
    entries: *std.ArrayList(TreeEntry),
) ![]u8 {
    std.debug.assert(lines > 0);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var line: Line = .{};
    var cursor = c.ts_tree_cursor_new(root);
    defer c.ts_tree_cursor_delete(&cursor);
    var visited: u32 = 0;
    walk: while (visited < nodes_visited_max) : (visited += 1) {
        const node = c.ts_tree_cursor_current_node(&cursor);
        const shown = (c.ts_node_is_named(node) or c.ts_node_is_missing(node)) and visited > 0;
        if (shown) try append_node(gpa, &out, entries, &line, &cursor, node);
        if (c.ts_tree_cursor_goto_first_child(&cursor)) continue;
        if (c.ts_tree_cursor_goto_next_sibling(&cursor)) continue;
        while (true) {
            if (!c.ts_tree_cursor_goto_parent(&cursor)) break :walk;
            if (c.ts_tree_cursor_goto_next_sibling(&cursor)) break;
        }
    }
    // As many lines as the source, so both panes scroll the same height.
    while (line.row + 1 < lines) : (line.row += 1) try out.append(gpa, '\n');
    std.debug.assert(std.mem.count(u8, out.items, "\n") + 1 >= lines);
    return out.toOwnedSlice(gpa);
}

/// Where `build_tree_text` is: the source row of its current line, and whether that line
/// holds a node yet.
const Line = struct {
    row: u32 = 0,
    used: bool = false,
};

fn append_node(
    gpa: std.mem.Allocator,
    out: *std.ArrayList(u8),
    entries: *std.ArrayList(TreeEntry),
    line: *Line,
    cursor: *const c.TSTreeCursor,
    node: c.TSNode,
) !void {
    const row = c.ts_node_start_point(node).row;
    std.debug.assert(row >= line.row);
    while (line.row < row) : (line.row += 1) {
        try out.append(gpa, '\n');
        line.used = false;
    }
    if (out.items.len > tree_text_bytes_max) return;

    if (line.used) {
        try out.append(gpa, ' ');
    } else {
        const depth = c.ts_tree_cursor_current_depth(cursor);
        std.debug.assert(depth > 0);
        var spaces: u32 = 0;
        while (spaces < (depth - 1) * tree_indent) : (spaces += 1) try out.append(gpa, ' ');
    }
    if (c.ts_tree_cursor_current_field_name(cursor)) |field| {
        try out.appendSlice(gpa, std.mem.span(field));
        try out.appendSlice(gpa, ": ");
    }
    const text_start: u32 = @intCast(out.items.len);
    if (c.ts_node_is_missing(node)) try out.appendSlice(gpa, "MISSING ");
    try out.appendSlice(gpa, std.mem.span(c.ts_node_type(node)));
    try entries.append(gpa, .{
        .start_byte = c.ts_node_start_byte(node),
        .end_byte = c.ts_node_end_byte(node),
        .symbol = c.ts_node_symbol(node),
        .text_start = text_start,
        .text_end = @intCast(out.items.len),
    });
    line.used = true;
}

/// Counts the ERROR, MISSING, `unclosed_inline` and `unclosed_block` nodes, depth first, and
/// records where the first ones start. An error inside another one is not counted again.
fn find_errors(root: c.TSNode) Status {
    var result: Status = .{};
    var cursor = c.ts_tree_cursor_new(root);
    defer c.ts_tree_cursor_delete(&cursor);
    var visited: u32 = 0;
    while (visited < nodes_visited_max) : (visited += 1) {
        const node = c.ts_tree_cursor_current_node(&cursor);
        const found = is_error(node);
        if (found) {
            if (result.errors < errors_shown_max) {
                const point = c.ts_node_start_point(node);
                const missing = c.ts_node_is_missing(node);
                result.locations[result.errors] = .{
                    .row = point.row,
                    .column = point.column,
                    .byte = c.ts_node_start_byte(node),
                    .end_byte = c.ts_node_end_byte(node),
                    .kind = error_kind(node),
                    .missing_type = if (missing) c.ts_node_type(node) else "",
                };
            }
            result.errors += 1;
        }
        if (!found and c.ts_tree_cursor_goto_first_child(&cursor)) continue;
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

fn error_kind(node: c.TSNode) ErrorKind {
    std.debug.assert(is_error(node));
    if (c.ts_node_is_missing(node)) return .missing;
    const kind = std.mem.span(c.ts_node_type(node));
    if (std.mem.eql(u8, kind, "unclosed_inline")) return .unclosed_inline;
    if (std.mem.eql(u8, kind, "unclosed_block")) return .unclosed_block;
    if (std.mem.eql(u8, kind, "unclosed_string")) return .unclosed_string;
    return .syntax;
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
    try testing.expectEqualStrings("00_showcase.krt", samples.all[0].path);
    var used: [highlights.len]bool = @splat(false);
    const sources = [_][]const u8{ samples.all[0].text, "function f = | a {x\n" };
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

test "the dropdown lists every sample, the showcase first" {
    fill_documents(null);
    try testing.expectEqual(@as(u32, samples.all.len + examples.len), document_count);
    try testing.expectEqualStrings("samples/00_showcase.krt", document_names[0]);
    try testing.expectEqualStrings("samples/01_last_ferry.krt", document_names[1]);
}

test "a file from the command line comes first" {
    fill_documents(.{ .name = "mine.krt", .original = "var x = 1\n" });
    try testing.expectEqual(@as(u32, documents_max), document_count);
    try testing.expectEqualStrings("mine.krt", document_names[0]);
    try testing.expectEqualStrings("samples/00_showcase.krt", document_names[1]);
    try testing.expectEqual(@as(usize, 0), selected);
}

test "every listed sample opens without errors" {
    fill_documents(null);
    for (documents[0..samples.all.len]) |document| {
        const result = try parse_status(document.original);
        if (result.errors != 0) std.debug.print("{s} has errors\n", .{document.name});
        try testing.expectEqual(@as(u32, 0), result.errors);
    }
}

test "the tree view has a line beside each source line" {
    const text = "area a\n\ncard b\n    | hi {x}\nend card\nend area";
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    var entries: std.ArrayList(TreeEntry) = .empty;
    defer entries.deinit(testing.allocator);
    const tree_lines =
        try build_tree_text(testing.allocator, c.ts_tree_root_node(tree), 6, &entries);
    defer testing.allocator.free(tree_lines);

    var lines = std.mem.splitScalar(u8, tree_lines, '\n');
    try testing.expectEqualStrings("area name: identifier", lines.next().?);
    try testing.expectEqualStrings("", lines.next().?);
    try testing.expectEqualStrings("  card name: identifier", lines.next().?);
    try testing.expectEqualStrings(
        "    prose text_fragment inline_expression value: path identifier",
        lines.next().?,
    );
    try testing.expectEqualStrings("", lines.next().?);
    try testing.expectEqualStrings("", lines.next().?);
    try testing.expect(lines.next() == null);
}

test "the cursor position counts rows and characters" {
    const text = "ab\nc\u{00e9}d\n";
    const expect = testing.expectEqual;
    try expect(Cursor{ .row = 1, .column = 1, .rows = 3, .byte = 0 }, cursor_position(text, 0));
    try expect(Cursor{ .row = 1, .column = 3, .rows = 3, .byte = 2 }, cursor_position(text, 2));
    // After "c" and the two bytes of "é": column 3.
    try expect(Cursor{ .row = 2, .column = 3, .rows = 3, .byte = 6 }, cursor_position(text, 6));
    try expect(Cursor{ .row = 3, .column = 1, .rows = 3, .byte = 8 }, cursor_position(text, 8));
}

test "a cursor right after a token stands on it" {
    const text = "go harbour\nx";
    try testing.expectEqual(@as(u32, 0), token_byte(text, 0));
    try testing.expectEqual(@as(u32, 1), token_byte(text, 2)); // after `go`
    try testing.expectEqual(@as(u32, 3), token_byte(text, 3)); // on `harbour`
    try testing.expectEqual(@as(u32, 9), token_byte(text, 10)); // at the line end
    try testing.expectEqual(@as(u32, 11), token_byte(text, 12)); // at the end of the text
}

test "the tree view scrolls sideways as little as needed" {
    // Already visible: no change.
    try testing.expectEqual(@as(f32, 0), reveal_offset(0, 100, 10, 20, 5, 500));
    // Right of the view: scroll so it ends `margin` inside the right edge.
    try testing.expectEqual(@as(f32, 125), reveal_offset(0, 100, 200, 220, 5, 500));
    // Left of the view: scroll back to `margin` before it.
    try testing.expectEqual(@as(f32, 45), reveal_offset(300, 100, 50, 60, 5, 500));
    // Never past either end.
    try testing.expectEqual(@as(f32, 0), reveal_offset(300, 100, 2, 6, 5, 500));
    try testing.expectEqual(@as(f32, 150), reveal_offset(0, 100, 240, 260, 5, 150));
}

test "the footer finds an error" {
    const text = "area a\ncard b\n    | fine\n    | broken {x\nend card\nend area\n";
    const result = try parse_status(text);
    try testing.expectEqual(@as(u32, 1), result.errors);
    // An unclosed `{` is reported where its line ends.
    const found = result.locations[0];
    try testing.expectEqual(@as(u32, 3), found.row);
    try testing.expectEqual(@as(u32, 15), found.column);
    try testing.expectEqual(@as(u32, 40), found.byte);
    try testing.expectEqual(ErrorKind.unclosed_inline, found.kind);
}

test "the two-error example has two errors, on lines 8 and 13, described" {
    const text = examples[0].original;
    const result = try parse_status(text);
    try testing.expectEqual(@as(u32, 2), result.errors);
    try testing.expectEqual(@as(u32, 7), result.locations[0].row);
    try testing.expectEqual(@as(u32, 12), result.locations[1].row);
    var buffer: [96]u8 = undefined;
    try testing.expectEqualStrings(
        "the `{` is not closed on its line",
        describe(result.locations[0], text, &buffer),
    );
    try testing.expectEqualStrings(
        "unexpected `(bark)`",
        describe(result.locations[1], text, &buffer),
    );
}

test "the tree view finds the node under the cursor" {
    const text = "area harbour\ncard dusk\nend card\nend area\n";
    const parser = c.ts_parser_new() orelse return error.OutOfMemory;
    defer c.ts_parser_delete(parser);
    try testing.expect(c.ts_parser_set_language(parser, language()));
    const tree = c.ts_parser_parse_string(parser, null, text.ptr, @intCast(text.len)) orelse
        return error.ParseFailed;
    defer c.ts_tree_delete(tree);
    const root = c.ts_tree_root_node(tree);
    var entries: std.ArrayList(TreeEntry) = .empty;
    defer entries.deinit(testing.allocator);
    const tree_lines = try build_tree_text(testing.allocator, root, 5, &entries);
    defer testing.allocator.free(tree_lines);

    // The cursor inside "dusk": the card's name.
    const entry = entry_at(root, entries.items, 20).?;
    try testing.expectEqualStrings("identifier", tree_lines[entry.text_start..entry.text_end]);
    try testing.expectEqual(@as(u32, 18), entry.start_byte);
    // The cursor on `end card`'s `end`: no node of its own, so the card.
    const card = entry_at(root, entries.items, 23).?;
    try testing.expectEqualStrings("card", tree_lines[card.text_start..card.text_end]);
}
