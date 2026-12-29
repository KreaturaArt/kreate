//! A line with a plural as two texts (catalog_text.zig).

const std = @import("std");
const testing = std.testing;
const catalog_text = @import("catalog_text.zig");
const line_heads = @import("line_heads.zig");

fn expect_forms(text: []const u8, expected: ?[3][]const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const found = try catalog_text.plural_of(arena_state.allocator(), text) orelse
        return testing.expectEqual(null, expected);
    if (expected == null) std.debug.print("{s} | {s}\n", .{ found.forms[0], found.forms[1] });
    const parts = expected orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(parts[0], found.head);
    try testing.expectEqualStrings(parts[1], found.forms[0]);
    try testing.expectEqualStrings(parts[2], found.forms[1]);
    // Its forms make the line again: another one, that is the same two texts.
    const arena = arena_state.allocator();
    var lines: [catalog_text.forms_count]line_heads.Line = undefined;
    for (&lines, found.forms) |*line, form| {
        line.* = (try line_heads.scan(arena, form, .prose)).line;
    }
    const again = (try catalog_text.plural_of(
        arena,
        try catalog_text.join(arena, found.head, &lines),
    )).?;
    // A `/` outside of a choice is the same with an escape and without.
    for (again.forms, found.forms) |form, before| try testing.expectEqualStrings(
        try std.mem.replaceOwned(u8, arena, before, "\\/", "/"),
        try std.mem.replaceOwned(u8, arena, form, "\\/", "/"),
    );
}

test "a line with one plural is the whole line with each of its forms" {
    try expect_forms("{n} {@plural(n): hare / hares} ran.", .{
        "@plural(n)", "{n} hare ran.", "{n} hares ran.",
    });
    try expect_forms("{ @plural( @count(here) + 1 ) : one coin/{n} coins}", .{
        "@plural( @count(here) + 1 )", "one coin", "{n} coins",
    });
    try expect_forms("a / b \\/ {@plural(n): c \\/ {if x: d \\/ e / f} / \\{g\\} / \\\\}", null);
    try expect_forms("a / b \\/ {@plural(n): c \\/ {if x: d \\/ e / f} / \\{g\\}\\\\}\\", .{
        "@plural(n)", "a / b \\/ c / {if x: d \\/ e / f}\\", "a / b \\/ \\{g\\}\\\\\\",
    });
    try expect_forms("Gone{@plural(n): / {@em: s}}, {if a: {if b: c}}.", .{
        "@plural(n)", "Gone, {if a: {if b: c}}.", "Gone{@em: s}, {if a: {if b: c}}.",
    });
}

test "spaces before glue print, so they stand after the plural" {
    try expect_forms("{n} {@plural(n): hare / hares} \\", .{
        "@plural(n)", "{n} hare \\", "{n} hares \\",
    });
}

test "any other line isn't two texts" {
    for ([_][]const u8{
        "No number.",
        "{n} hares",
        "{@plural(n): hare}",
        "{@plural(n): a / b / c}",
        "{@plural(n): hare / hares} and {@plural(m): fox / foxes}",
        "{if n > 0: {@plural(n): hare / hares}}",
        "{@plural(n): / hares}",
        // A counter for each form.
        "{@cycle: Then / Now} {n} {@plural(n): hare / hares}",
        "{n} {@plural(n): hare / {@once: hares}}",
        // One more brace around it is too many.
        "{@plural(n): hare / hares} {if a: {if b: {c}}}",
    }) |text| try expect_forms(text, null);
}
