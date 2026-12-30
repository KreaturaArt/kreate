//! What a translation of a text may change, and what it keeps (translated_text.zig, spec
//! §10.1.6, §10.1.8): each rule kept, and broken.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const translated_text = @import("translated_text.zig");
const translation_units = @import("translation_units.zig");

const Unit = translation_units.Unit;

const Case = struct {
    kind: translation_units.Kind = .text,
    text: []const u8,
    length_max: u32 = 0,
    source: []const u8 = "en",
    /// It has few and many too.
    target: []const u8 = "cs",
    forms: []const []const u8,
    is_plural: bool = false,

    fn check(case: *const Case, arena: std.mem.Allocator) !translated_text.Checked {
        const texts: [2][]const u8 = .{ case.text, case.text };
        const unit: Unit = .{
            .owner = "pier.ferry",
            .kind = case.kind,
            .forms = texts[0..if (case.kind == .plural) 2 else 1],
            .fingerprint = 0,
            .at = .{ .file = 0, .line = 1, .column = 1 },
            .length_max = case.length_max,
        };
        return translated_text.check(arena, .{
            .source = try .find(case.source),
            .target = try .find(case.target),
        }, &unit, &.{ .forms = case.forms, .is_plural = case.is_plural });
    }
};

fn expect_line(case: Case, expected: ?[]const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try case.check(arena_state.allocator())) {
        .line => |line| if (expected) |text| {
            try testing.expectEqualStrings(text, line.?);
        } else try testing.expectEqual(null, line),
        .fault => |fault| {
            std.debug.print("refused: {s}\n", .{fault});
            return error.TestUnexpectedResult;
        },
    }
}

/// A translation that stands in the story as it is.
fn expect_same(text: []const u8, translation: []const u8) !void {
    try expect_line(.{ .text = text, .forms = &.{translation} }, translation);
}

fn expect_fault(case: Case, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    switch (try case.check(arena_state.allocator())) {
        .line => |line| {
            std.debug.print("taken: {s}\n", .{line orelse "data"});
            return error.TestUnexpectedResult;
        },
        .fault => |fault| try testing.expectEqualStrings(expected, fault),
    }
}

fn expect_refused(text: []const u8, translation: []const u8, expected: []const u8) !void {
    try expect_fault(.{ .text = text, .forms = &.{translation} }, expected);
}

test "a variation stays, with as many choices, and may move" {
    const text = "{@cycle: A / The} gull {@once: cries / }.";
    try expect_same(text, "{@once: Kraa / } {@cycle: x / y}");
    try expect_refused(text, "{@cycle: x / y}", "the variation '{@once: …}' is missing");
    try expect_refused(
        text,
        "{@cycle: x / y / z} {@once: a / }",
        "'{@cycle: …}' has 3 choices, and the text's 2",
    );
    try expect_refused(
        text,
        "{@cycle: x / y} {@once: a / } {@cycle: x / y}",
        "the text has no such variation: '{@cycle: …}'",
    );
    // Two of the same are told apart by their choices.
    try expect_same("{@cycle: a / b} {@cycle: a / b / c}", "{@cycle: a / b / c} {@cycle: a / b}");
}

test "glue stays" {
    try expect_same("Then \\", "Potom \\");
    const none = "the text ends in glue, '\\', and its translation doesn't";
    try expect_refused("Then \\", "Potom", none);
    const new = "the translation ends in glue, '\\', and the text doesn't";
    try expect_refused("Then", "Potom \\", new);
}

test "a condition's choices may change, move or go, and one may be new" {
    const text = "{if coins > 1: rich / poor}, she says.";
    try expect_same(text, "{if coins > 1: bohatá / chudá}, prý.");
    try expect_same(text, "Prý.");
    try expect_same(text, "{if coins > 1: a}{if day == 1: b}");
}

test "pauses and styles stay, their words don't" {
    const text = "It's {@em: a  {@style(.low): sad}} day.{@pause( 0.5 )} Go.";
    try expect_same(text, "{@pause( 0.5 )}{@style(.low): x} {@em: y}");
    try expect_refused(text, "{@em: {@style(.low): x}}", "'{@pause( 0.5 )}' is missing");
    try expect_refused(text, "{@pause( 0.5 )} {@em: x}", "'{@style(.low): …}' is missing");
    const louder = "{@pause( 0.5 )} {@em: x} {@style(.low): y} {@style(.loud): z}";
    try expect_refused(text, louder, "the text has no '{@style(.loud): …}'");
    // Where the line may show without it, a translation may too.
    try expect_same("{if a: {@em: b}} c", "d");
}

test "a plural has the language's forms" {
    try expect_same("{n} hares", "{n} {@plural(n): a / b / c / d}");
    try expect_same("{@plural(n): hare / hares} and {@plural(m): fox / foxes}", "zvířata");
    try expect_refused(
        "{n} hares",
        "{n} {@plural(n): a / b}",
        "'{@plural(n): …}' has 2 forms, and the language has 4: one, few, many, other",
    );
    const one: Case = .{ .text = "a", .target = "ja", .forms = &.{"{@plural(n): a / b}"} };
    try expect_fault(one, "'{@plural(n): …}' has 2 forms, and the language has 1: other");
}

test "a catalog's plural becomes one line again" {
    const text = "{n} {@plural(n): hare / hares} \\";
    const forms: []const []const u8 = &.{ "{n} a/b \\", "{n} b \\", "c \\", "{if x: d / e} \\" };
    try expect_line(
        .{ .text = text, .forms = forms, .is_plural = true },
        "{@plural(n): {n} a\\/b  / {n} b  / c  / {if x: d / e} } \\",
    );
    const single: Case = .{
        .text = text,
        .target = "ja",
        .forms = &.{"{n} a/b \\"},
        .is_plural = true,
    };
    try expect_line(single, "{n} a/b \\");
    const mixed: []const []const u8 = &.{ "a \\", "b", "c", "d" };
    try expect_fault(
        .{ .text = text, .forms = mixed, .is_plural = true },
        "glue ('\\' at the end) in one form and not in another",
    );
    const gone: Case = .{ .text = "Hares.", .forms = forms, .is_plural = true };
    try expect_fault(gone, "the story's text is no plural any more: export the catalog again");
}

test "each form of a catalog's plural keeps what each of the text's has" {
    const text = "{@em: {n}} {@plural(n): hare / hares{@pause(1)}}";
    const forms = [_][]const u8{ "{@em: a}", "{@em: b}", "{@em: c}{@pause(1)}", "{@em: d}" };
    try expect_line(
        .{ .text = text, .forms = &forms, .is_plural = true },
        "{@plural(n): {@em: a} / {@em: b} / {@em: c}{@pause(1)} / {@em: d}}",
    );
    var less = forms;
    less[1] = "b";
    const without: Case = .{ .text = text, .forms = &less, .is_plural = true };
    try expect_fault(without, "'{@em: …}' is missing");
    less[1] = "{@em: b}{@pause(2)}";
    const with: Case = .{ .text = text, .forms = &less, .is_plural = true };
    try expect_fault(with, "the text has no '{@pause(2)}'");
}

test "a form without its code" {
    const expected = "empty inline logic: '{}' or '{:'";
    try expect_refused("Then.", "{: a}", expected);
    try expect_refused("Then.", "{  }", expected);
}

test "a text is no longer than its limit, by its longest choices" {
    const forms: []const []const u8 = &.{"žluť {if a: b / {n} ccc } \\{ {coins}"};
    // `žluť  ccc { `: a value isn't counted, nor are the spaces at a choice's ends.
    try expect_line(.{ .text = "a", .length_max = 12, .forms = forms }, forms[0]);
    const long: Case = .{ .text = "a", .length_max = 11, .forms = forms };
    try expect_fault(long, "12 characters: the text may have 11");
}

test "a text that is no line's is refused" {
    try expect_refused("a", "a\nb", "a line break: a line of the story is one line");
    try expect_refused("a", "{n", "inline logic isn't closed with '}' on its line");
    try expect_refused("a", "a\tb", "a control byte, or a tab in a line token, string or comment");
    try expect_refused("a", "a\r", "a '\\r' that isn't part of a '\\r\\n' line end");
    try expect_refused("a", "  ", "only spaces");
    const long: [1024]u8 = @splat('x');
    try expect_refused("a", &long, "a line token longer than 1024 bytes");
    const tag: Case = .{ .kind = .tag, .text = "a", .forms = &.{"b \\"} };
    try expect_fault(tag, "glue ('\\' at the end) is for a text line or a 'say' title");
}

test "data's texts are literal" {
    try expect_line(.{ .kind = .data, .text = "a", .forms = &.{"{n\n\\ b"} }, null);
    const control: Case = .{ .kind = .data, .text = "a", .forms = &.{"a\x07"} };
    try expect_fault(control, "a control character");
    const long: Case = .{ .kind = .data, .text = "a", .length_max = 3, .forms = &.{"žluť"} };
    try expect_fault(long, "4 characters: the text may have 3");
    const forms: []const []const u8 = &.{ "a", "b", "c", "d" };
    try expect_line(.{ .kind = .plural, .text = "a", .forms = forms, .is_plural = true }, null);
    const single: Case = .{ .kind = .plural, .text = "a", .forms = &.{"a"} };
    try expect_fault(single, "the story's text is a plural now: export the catalog again");
    const many: Case = .{ .kind = .data, .text = "a", .forms = forms, .is_plural = true };
    try expect_fault(many, "the story's text is no plural any more: export the catalog again");
}
