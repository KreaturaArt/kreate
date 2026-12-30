//! data_edit.zig's tests: values put into a language's data file, and the file as it is written.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const kreate_data = @import("kreate_data");
const data_edit = @import("data_edit.zig");
const data_tree = @import("data_tree.zig");
const grammar_units = @import("grammar_units.zig");

const Step = grammar_units.Step;
const Tree = data_tree.Tree;

const Part = union(enum) { field: []const u8, entry: []const u8, element: u32 };

/// The last of the steps `parts`.
fn steps_of(arena: Allocator, parts: []const Part) !?*const Step {
    var last: ?*const Step = null;
    for (parts) |part| {
        const step = try arena.create(Step);
        step.* = switch (part) {
            .field => |name| .{ .parent = last, .kind = .field, .name = name },
            .entry => |name| .{
                .parent = last,
                .kind = .entry,
                .name = name,
                .key = try std.fmt.allocPrint(arena, "\"{s}\"", .{name}),
            },
            .element => |index| .{ .parent = last, .kind = .element, .index = index },
        };
        last = step;
    }
    return last;
}

fn tree_of(arena: Allocator, source: []const u8) !Tree {
    var diagnostic: kreate_data.Diagnostic = .{};
    const nodes = try arena.alloc(kreate_data.document.Node, source.len + 16);
    const document = try kreate_data.document.parse(source, nodes, "t.ziggy", &diagnostic);
    return .of(arena, &document, 0);
}

fn written_of(arena: Allocator, tree: *const Tree, heading: []const u8) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    try data_edit.write(tree, heading, &text.writer);
    // What is written reads as the same data, and is written so again.
    var again: std.Io.Writer.Allocating = .init(arena);
    try data_edit.write(&try tree_of(arena, text.written()), heading, &again.writer);
    try testing.expectEqualStrings(text.written(), again.written());
    return text.written();
}

const Set = struct { []const Part, []const u8 };

/// Expects `own`, over `source`, to be `expected` once it has `sets`.
fn expect_edited(
    source: []const u8,
    own: []const u8,
    sets: []const Set,
    expected: []const u8,
) !void {
    try expect_edited_over(source, source, own, sets, expected);
}

/// The same for a language that falls back on another, whose data is `base`.
fn expect_edited_over(
    source: []const u8,
    base: []const u8,
    own: []const u8,
    sets: []const Set,
    expected: []const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source_tree = try tree_of(arena, source);
    var tree = if (own.len > 0) try tree_of(arena, own) else try Tree.empty(arena, .map, 0);
    var edit: data_edit.Edit = .{
        .tree = &tree,
        .source = &source_tree,
        .base = &try tree_of(arena, base),
    };
    for (sets, 0..) |set, unit| {
        const last = try steps_of(arena, set[0]);
        try edit.set(last, set[1], @intCast(unit));
        try testing.expectEqualStrings(set[1], data_edit.value_at(&tree, last).?);
    }
    _ = try edit.arrange();
    const written = try written_of(arena, &tree, data_edit.heading_of(own));
    try testing.expectEqualStrings(expected, written);
}

const nouns =
    \\.lamp = .{ .article = "the", .gender = null, .cases = ["lamp", "lamp's"] },
    \\.nouns = {
    \\    "rope": .{ .article = "the", .count = 1 },
    \\    "bell": .{ .article = "the", .count = 2 },
    \\},
    \\
;

test "values make the structs, entries and arrays that they stand in" {
    try expect_edited(nouns, "", &.{
        .{ &.{ .{ .field = "nouns" }, .{ .entry = "bell" }, .{ .field = "article" } }, "\"die\"" },
        .{ &.{ .{ .field = "nouns" }, .{ .entry = "rope" }, .{ .field = "article" } }, "\"das\"" },
        .{ &.{ .{ .field = "lamp" }, .{ .field = "cases" }, .{ .element = 1 } }, "\"Lampe\"" },
        .{ &.{ .{ .field = "lamp" }, .{ .field = "gender" } }, ".f" },
    },
        \\.lamp = .{ .gender = .f, .cases = ["lamp", "Lampe"] },
        \\.nouns = {
        \\    "rope": .{ .article = "das" },
        \\    "bell": .{ .article = "die" },
        \\},
        \\
    );
}

test "a file keeps what it has, in the story's order, but for entries that are gone" {
    try expect_edited(nouns,
        \\// Die Hauptwörter.
        \\
        \\// Fest.
        \\.nouns = {
        \\    "gone": .{ .article = "der" },
        \\    "bell": .{ .count = 2, .article = "die" },
        \\},
        \\.extra = 1,
        \\.lamp = .{ .cases = ["Lampe"] },
    , &.{
        .{ &.{ .{ .field = "nouns" }, .{ .entry = "bell" }, .{ .field = "article" } }, "\"den\"" },
        .{ &.{ .{ .field = "lamp" }, .{ .field = "cases" }, .{ .element = 1 } }, "\"Lampen\"" },
    },
        \\// Die Hauptwörter.
        \\
        \\// Fest.
        \\.lamp = .{ .cases = ["Lampe", "Lampen"] },
        \\.nouns = {
        \\    "bell": .{ .article = "den", .count = 2 },
        \\},
        \\.extra = 1,
        \\
    );
}

test "an array has what stood under it in its other places" {
    const source = ".a = [.{ .n = [\"x\", \"y\"] }, .{ .n = [\"z\"] }],\n";
    const base = ".a = [.{ .n = [\"X\"] }],\n";
    const step = [_]Part{ .{ .field = "a" }, .{ .element = 0 }, .{ .field = "n" } };
    const sets = [_]Set{.{ &(step ++ [_]Part{.{ .element = 1 }}), "\"why\"" }};
    try expect_edited_over(source, base, "", &sets,
        \\.a = [.{ .n = ["X", "why"] }, .{ .n = ["z"] }],
        \\
    );
    try expect_edited(source, "", &sets,
        \\.a = [.{ .n = ["x", "why"] }, .{ .n = ["z"] }],
        \\
    );
}

test "what fits a line stands on one, but for a map" {
    try expect_edited(
        \\.words = {
        \\    "a": .{ .text = "a", .list = ["1", "2"], .none = {}, .empty = [] },
        \\},
        \\
    ,
        \\.words = { "a": .{ .none = {}, .empty = [], .text =
        \\    \\eine Zeile
        \\    \\  und noch eine
        \\, .list = ["eins, das so lang ist, dass es keinen Platz hat",
        \\ "zwei, das so lang ist, dass es keinen Platz hat"] } },
    , &.{},
        \\.words = {
        \\    "a": .{
        \\        .text =
        \\            \\eine Zeile
        \\            \\  und noch eine
        \\        ,
        \\        .list = [
        \\            "eins, das so lang ist, dass es keinen Platz hat",
        \\            "zwei, das so lang ist, dass es keinen Platz hat",
        \\        ],
        \\        .none = {},
        \\        .empty = [],
        \\    },
        \\},
        \\
    );
}

test "a document that is a map, and one that is a value" {
    try expect_edited("{ \"a\": 1, \"b\": 2 }", "{}", &.{
        .{ &.{.{ .entry = "b" }}, "3" },
        .{ &.{.{ .entry = "a" }}, "4" },
    },
        \\{
        \\    "a": 4,
        \\    "b": 3,
        \\}
        \\
    );
    try expect_edited("\"a\"", "\"b\"", &.{.{ &.{}, "\"c\"" }}, "\"c\"\n");
    try expect_edited("{ \"a\": 1 }", "", &.{.{ &.{.{ .entry = "a" }}, "4" }},
        \\{
        \\    "a": 4,
        \\}
        \\
    );
}

test "the comments of a file" {
    const cases = [_]struct { []const u8, bool, bool }{
        .{ "// a\n.a = 1,\n", false, false },
        .{ "// a\n.a = 1, // b\n", false, true },
        .{ ".a = \"//\",\n// b", false, true },
        .{ ".a = \"//\",\n", false, false },
        .{ "\n// a\n\n", true, false },
        .{ "", true, false },
    };
    for (cases) |case| {
        const source, const is_empty, const has_inner = case;
        try testing.expectEqual(is_empty, data_edit.has_only_comments(source));
        try testing.expectEqual(has_inner, data_edit.has_inner_comments(source));
    }
}

test "a value that isn't there" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const tree = try tree_of(arena, nouns);
    const missing = [_][]const Part{
        &.{ .{ .field = "nouns" }, .{ .entry = "door" }, .{ .field = "article" } },
        &.{ .{ .field = "lamp" }, .{ .field = "cases" }, .{ .element = 2 } },
        &.{ .{ .field = "lamp" }, .{ .field = "article" }, .{ .field = "x" } },
        &.{ .{ .field = "lamp" }, .{ .element = 0 } },
        &.{.{ .field = "lamp" }},
    };
    for (missing) |parts| {
        try testing.expectEqual(null, data_edit.value_at(&tree, try steps_of(arena, parts)));
    }
    const last = try steps_of(arena, &.{ .{ .field = "lamp" }, .{ .field = "gender" } });
    try testing.expectEqualStrings("null", data_edit.value_at(&tree, last).?);
}
