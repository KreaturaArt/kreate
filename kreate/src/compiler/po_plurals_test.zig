//! What a file's `Plural-Forms` says (po_plurals.zig): kreate's own for every language, those
//! that gettext's tools write, and headers that are none.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const po_plurals = @import("po_plurals.zig");

const Language = core.Language;
const PluralForms = po_plurals.PluralForms;

fn expect_order(code: []const u8, field: []const u8, expected: []const u8) !void {
    const found = try po_plurals.order_of(field, try .find(code));
    try testing.expectEqualSlices(u8, expected, found.order.list());
}

test "kreate's own header gives each category its place" {
    // One for each way to count.
    const codes = [_][]const u8{
        "ja", "en", "fr", "de", "pl", "cs", "ru", "uk", "ar", "cy", "ga", "lt", "lv", "sl",
        "he", "ro", "es", "it", "pt", "gd", "br", "mt", "kw", "da", "is", "mk", "hy", "fa",
    };
    for (codes) |code| {
        const language: Language = try .find(code);
        var field: std.Io.Writer.Allocating = .init(testing.allocator);
        defer field.deinit();
        try language.write_plural_forms(&field.writer);
        const found = try po_plurals.order_of(field.written(), language);
        const own = po_plurals.own_order(language);
        try testing.expectEqualSlices(u8, own.list(), found.order.list());
        try testing.expectEqual(language.forms_count(), found.order.file_count);
        for (0..200) |number| {
            var buffer: [8]u8 = undefined;
            const printed = try std.fmt.bufPrint(&buffer, "{d}", .{number});
            const forms: PluralForms = try .read(field.written());
            try testing.expectEqual(language.form_index(printed), forms.form_of(number).?);
        }
    }
}

test "a header of another tool is read by what it gives" {
    try expect_order("de", "nplurals=2; plural=(n != 1);", &.{ 0, 1 });
    try expect_order("de", "nplurals=2; plural=n!=1", &.{ 0, 1 });
    // The forms the other way round.
    try expect_order("de", " nplurals = 2 ; plural = n == 1 ? 1 : 0 ; ", &.{ 1, 0 });
    // Spanish has a form for millions, which gettext's header leaves out.
    try expect_order("es", "nplurals=2; plural=(n != 1);", &.{ 0, 1, 1 });
    try expect_order("ja", "nplurals=1; plural=0;", &.{0});
}

test "a header without a form that the language needs says which" {
    // gettext's for Polish has none for fractions.
    const polish = "nplurals=3; plural=(n==1 ? 0 : n%10>=2 && n%10<=4 && " ++
        "(n%100<10 || n%100>=20) ? 1 : 2);";
    const found = try po_plurals.order_of(polish, try .find("pl"));
    try testing.expectEqual(core.languages.Category.other, found.missing);
    // Two forms can't tell Polish's few from its many.
    const two = try po_plurals.order_of("nplurals=2; plural=n>4;", try .find("pl"));
    try testing.expectEqual(core.languages.Category.many, two.missing);
}

test "operators bind as in C" {
    const cases = [_]struct { []const u8, u64, u32 }{
        .{ "n+1*2", 1, 3 },             .{ "(n+1)*2", 1, 4 },           .{ "!n", 0, 1 },
        .{ "!n == 0", 5, 1 },           .{ "n - 1 - 1", 5, 3 },         .{ "n / 2 % 3", 10, 2 },
        .{ "n ? 1 : n ? 2 : 3", 0, 3 }, .{ "n ? 0 ? 4 : 5 : 3", 1, 5 }, .{ "n || 0 && 0", 1, 1 },
    };
    for (cases) |case| {
        const expression, const number, const expected = case;
        var buffer: [64]u8 = undefined;
        const field = try std.fmt.bufPrint(&buffer, "nplurals=6; plural={s};", .{expression});
        const forms: PluralForms = try .read(field);
        try testing.expectEqual(expected, forms.form_of(number));
    }
}

test "a header that is none is refused" {
    const fields = [_][]const u8{
        "",
        "nplurals=2;",
        "nplurals=INTEGER; plural=EXPRESSION;",
        "nplurals=0; plural=0;",
        "nplurals=7; plural=0;",
        "nplurals=2; plural=;",
        "nplurals=2; plural=(n;",
        "nplurals=2; plural=n);",
        "nplurals=2; plural=n ? 1;",
        "nplurals=2; plural=n : 1;",
        "nplurals=2; plural=n n;",
        "nplurals=2; plural=n +;",
        "nplurals=2; plural=1 % 0;",
        "nplurals=2; plural=2;",
        "nplurals=2; plural=m;",
        "nplurals=2; plural=(n ? 1) : 0;",
        "nplurals=2; plural=99999999999;",
    };
    const german: Language = try .find("de");
    for (fields) |field| {
        const refused = error.PluralFormsMalformed;
        try testing.expectError(refused, po_plurals.order_of(field, german));
    }
    var long: [4096]u8 = undefined;
    @memset(&long, '(');
    const start = "nplurals=2; plural=";
    @memcpy(long[0..start.len], start);
    try testing.expectError(error.PluralFormsMalformed, PluralForms.read(&long));
}
