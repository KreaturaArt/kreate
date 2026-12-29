//! A plural in ICU MessageFormat (icu_plural.zig): what is written, that it is read back the
//! same whatever the text is, and what a translator's is read as.

const std = @import("std");
const testing = std.testing;
const icu_plural = @import("icu_plural.zig");

const Allocator = std.mem.Allocator;
const Form = icu_plural.Form;

fn write(arena: Allocator, number: []const u8, one: []const u8, other: []const u8) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    const forms = [_]Form{
        .{ .category = .one, .text = one },
        .{ .category = .other, .text = other },
    };
    try icu_plural.write(number, &forms, &text.writer);
    return text.written();
}

/// The text of `one` and `other` is `expected`, which is read as both again.
fn expect_written(
    number: []const u8,
    one: []const u8,
    other: []const u8,
    expected: []const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text = try write(arena, number, one, other);
    try testing.expectEqualStrings(expected, text);
    try expect_forms(arena, text, one, other);
}

fn expect_forms(arena: Allocator, text: []const u8, one: []const u8, other: []const u8) !void {
    const reading = try icu_plural.read(arena, text);
    try testing.expectEqualStrings(one, reading.plural.get(.one).?);
    try testing.expectEqualStrings(other, reading.plural.get(.other).?);
    try testing.expectEqual(null, reading.plural.get(.few));
}

test "a plural is written, and read back the same" {
    try expect_written("coins", "{coins} coin", "{coins} coins for {offer}.",
        \\{coins, plural, one {# coin} other {# coins for {offer}.}}
    );
    // What it counts is no name, so nothing is its number.
    try expect_written("wren.debt", "{wren.debt} coin", "{n} coins",
        \\{n, plural, one {'{wren.debt}' coin} other {{n} coins}}
    );
    try expect_written("", "hare", "hares", "{n, plural, one {hare} other {hares}}");
    try expect_written("n", "{@em: it's} #1", "a } and '{' \\{n\\}",
        \\{n, plural, one {'{@em: it''s}' '#'1} other {a '}' and '''{''' \'{'n\'}'}}
    );
    // An apostrophe is written twice where one would start a quote, or end one.
    try expect_written("n", "it's 'so'", "'{n}' '|'",
        \\{n, plural, one {it's 'so''} other {''#' ''|''}}
    );
}

test "what a translator writes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try expect_forms(arena, " {n,plural,\n  other{{n} {@em: x {n}}'s}\n  one{# '#'} } ", //
        "{n} #", "{n} {@em: x {n}}'s");
    for ([_][]const u8{
        "", "{", "hares", "{n}", "{n, plural}", "{n, select, other {a}}", "{a.b, plural, other {}}",
    }) |text| try testing.expectEqual(.none, try icu_plural.read(arena, text));
    var faults: std.Io.Writer.Allocating = .init(arena);
    for ([_][]const u8{
        "{n, plural,",
        "{n, plural, one {a}",
        "{n, plural, one {a}}",
        "{n, plural, one {a} one {b} other {c}}",
        "{n, plural, =1 {a} other {c}}",
        "{n, plural, offset:1 other {c}}",
        "{n, plural, other c}",
        "{n, plural, other {c}",
        "{n, plural, other {c",
        "{n, plural, other {c'}}",
        "{n, plural, other {c}} more",
    }) |text| try faults.writer.print("{s}\n", .{(try icu_plural.read(arena, text)).fault});
    try testing.expectEqualStrings(
        \\the plural doesn't end: a '}' is missing
        \\the plural doesn't end: a '}' is missing
        \\the plural has no 'other'
        \\the plural has 'one' twice
        \\'=1' is no form of a plural that kreate has
        \\'offset:1' is no form of a plural that kreate has
        \\no text in '{…}' follows 'other'
        \\the plural doesn't end: a '}' is missing
        \\the text of 'other' doesn't end: a '}' is missing
        \\the text of 'other' doesn't end: a '}' is missing
        \\a text stands after the plural: each form is a whole one
        \\
    , faults.written());
}

/// Any text is written so that it is read back.
fn expect_kept(arena: Allocator, number: []const u8, text: []const u8) !void {
    try expect_forms(arena, try write(arena, number, text, "x"), text, "x");
}

fn write_any(_: void, smith: *testing.Smith) anyerror!void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var buffer: [256]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    try expect_kept(arena_state.allocator(), "n", text);
    // Any text at all is read as something.
    _ = try icu_plural.read(arena_state.allocator(), text);
}

test "fuzz: any text is written so that it is read back" {
    try testing.fuzz({}, write_any, .{});
}

test "many texts, without the fuzzer" {
    var random_state: std.Random.DefaultPrng = .init(0);
    const random = random_state.random();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var buffer: [12]u8 = undefined;
    for (0..20_000) |_| {
        defer _ = arena_state.reset(.retain_capacity);
        const text = buffer[0..random.uintAtMost(usize, buffer.len)];
        const alphabet = "'''{{}}#\\|n,a .@";
        for (text) |*byte| byte.* = alphabet[random.uintLessThan(usize, alphabet.len)];
        const arena = arena_state.allocator();
        for ([_][]const u8{ "n", "a", "" }) |number| try expect_kept(arena, number, text);
        const after = try std.mem.concat(arena, u8, &.{ "{n, plural, other {", text, "}}" });
        _ = try icu_plural.read(arena, after);
    }
}
