//! Tests of languages.zig: every set of plural rules on CLDR's own numbers, the codes and
//! what a lookup falls back to.

const std = @import("std");
const testing = std.testing;
const languages = @import("languages.zig");
const table = @import("language_table.zig");
const Category = languages.Category;
const Language = languages.Language;

/// A line for a set of rules and a category: `4 one 1`, `4 other 0 2~16 0.0~1.5`.
const samples = @embedFile("language_samples.txt");

/// A language with the set of rules `plurals`.
fn language_with(plurals: u8) Language {
    for (table.rows, 0..) |row, index| {
        if (row.plurals == plurals) return .{ .index = @intCast(index) };
    }
    unreachable;
}

/// A sample's number: its digits without the point, and how many of them follow it.
const Sample = struct {
    digits: u64,
    decimals: u32,

    fn read(text: []const u8) !Sample {
        const point = std.mem.indexOfScalar(u8, text, '.');
        var sample: Sample = .{ .digits = 0, .decimals = 0 };
        for (text) |character| {
            if (character == '.') continue;
            sample.digits = sample.digits * 10 + try std.fmt.charToDigit(character, 10);
        }
        if (point) |at| sample.decimals = @intCast(text.len - at - 1);
        return sample;
    }

    fn write(sample: Sample, buffer: []u8) ![]const u8 {
        const scale = try std.math.powi(u64, 10, sample.decimals);
        const whole = sample.digits / scale;
        if (sample.decimals == 0) return std.fmt.bufPrint(buffer, "{d}", .{whole});
        const fraction = sample.digits % scale;
        return std.fmt.bufPrint(buffer, "{d}.{d:0>[2]}", .{ whole, fraction, sample.decimals });
    }
};

test "every set of plural rules agrees with CLDR's own numbers" {
    var checked: u32 = 0;
    var categories_seen: [table.plurals.len]std.EnumSet(Category) = @splat(.empty);
    var lines = std.mem.tokenizeScalar(u8, samples, '\n');
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        var words = std.mem.tokenizeScalar(u8, line, ' ');
        const plurals = try std.fmt.parseInt(u8, words.next().?, 10);
        const category = std.meta.stringToEnum(Category, words.next().?).?;
        const language = language_with(plurals);
        while (words.next()) |word| {
            // `1c6` is a compact number, "1 million", which kreate never prints.
            if (std.mem.indexOfScalar(u8, word, 'c') != null) continue;
            const tilde = std.mem.indexOfScalar(u8, word, '~');
            var sample: Sample = try .read(word[0 .. tilde orelse word.len]);
            const last: Sample = if (tilde) |at| try .read(word[at + 1 ..]) else sample;
            try testing.expectEqual(sample.decimals, last.decimals);
            try testing.expect(sample.digits <= last.digits);
            while (sample.digits <= last.digits) : (sample.digits += 1) {
                var buffer: [32]u8 = undefined;
                const printed = try sample.write(&buffer);
                testing.expectEqual(category, language.category(printed)) catch |failure| {
                    std.debug.print("rules {d}: {s}\n", .{ plurals, printed });
                    return failure;
                };
                checked += 1;
            }
        }
        categories_seen[plurals].insert(category);
    }
    // Every category has samples, and nothing else does.
    for (categories_seen, 0..) |seen, plurals| {
        try testing.expect(seen.eql(language_with(@intCast(plurals)).categories()));
    }
    try testing.expect(checked > 1000);
}

test "a form's place is its category's among the language's" {
    const polish: Language = try .find("pl");
    try testing.expectEqual(4, polish.forms_count());
    const cases = [_]struct { []const u8, u32 }{
        .{ "1", 0 }, .{ "2", 1 }, .{ "22", 1 }, .{ "5", 2 }, .{ "12", 2 }, .{ "1.5", 3 },
    };
    for (cases) |case| try testing.expectEqual(case[1], polish.form_index(case[0]));

    const japanese: Language = try .find("ja");
    try testing.expectEqual(1, japanese.forms_count());
    try testing.expectEqual(0, japanese.form_index("1"));
}

test "numbers as kreate prints them" {
    const english: Language = .english;
    try testing.expectEqual(2, english.forms_count());
    // CLDR's rules see no sign.
    try testing.expectEqual(.one, english.category("-1"));
    // `1.0` is another number to CLDR than `1`; kreate prints the shortest form, `1`.
    try testing.expectEqual(.other, english.category("1.0"));
    try testing.expectEqual(.other, english.category("0"));
    for ([_][]const u8{ "inf", "-inf", "nan", "" }) |printed| {
        try testing.expectEqual(.other, english.category(printed));
    }
    // Past 64 bits: the last digits count.
    const russian: Language = try .find("ru");
    try testing.expectEqual(.one, russian.category("340282350000000000000000000000000000001"));
    try testing.expectEqual(.many, russian.category("340282350000000000000000000000000000011"));
    try testing.expectEqual(.other, english.category("1000000000000000000000000000001"));
    const tiny = std.fmt.comptimePrint("{d}", .{std.math.floatTrueMin(f32)});
    try testing.expectEqual(.other, english.category(tiny));
}

test "a code finds its region's row, its script's, or its language's" {
    const german: Language = try .find("de");
    try testing.expectEqualStrings(",", german.decimal_sign());
    try testing.expectEqualStrings(", ", german.list_separator());
    try testing.expectEqual(.left_to_right, german.direction());
    try testing.expectEqual(german, try Language.find("de_AT"));
    try testing.expectEqualStrings(".", (try Language.find("de_CH")).decimal_sign());
    try testing.expectEqual(try Language.find("es"), try Language.find("es_CL"));
    try testing.expectEqualStrings(".", (try Language.find("es_419")).decimal_sign());
    try testing.expectEqual(try Language.find("zh"), try Language.find("zh_Hant_HK"));
    try testing.expectEqual(.right_to_left, (try Language.find("ar")).direction());
    try testing.expectEqual(.right_to_left, (try Language.find("uz_Arab_AF")).direction());
    try testing.expectEqual(.left_to_right, (try Language.find("uz_UZ")).direction());
}

test "a code no language has, and one not written as a code" {
    for ([_][]const u8{ "xx", "tlh", "xx_DE" }) |code| {
        try testing.expectError(error.LanguageUnknown, Language.find(code));
    }
    const malformed = [_][]const u8{
        "",      "d",      "DE",    "german",  "de-AT",      "de_",     "de_at",
        "_AT",   "de_A",   "de_41", "zh_hant", "zh_HK_Hant", "de_AT_x", "d\xc3\xa9",
        "de AT", "de_4A9",
    };
    for (malformed) |code| {
        try testing.expectError(error.LanguageMalformed, Language.find(code));
    }
}

test "gettext's Plural-Forms, from CLDR's rules" {
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    for ([_][]const u8{
        "en", "ja", "fr", "cs", "ru", "ar", "lt", "lv", "sl", "tzm", "he",
    }) |code| {
        var buffer: [512]u8 = undefined;
        var forms: std.Io.Writer = .fixed(&buffer);
        const language = try Language.find(code);
        try language.write_plural_forms(&forms);
        try text.writer.print("{s} ", .{code});
        // A line for each category.
        var parts = std.mem.splitSequence(u8, forms.buffered(), " : ");
        while (parts.next()) |part| {
            try text.writer.print("{s}\n", .{part});
        }
    }
    try testing.expectEqualStrings(
        \\en nplurals=2; plural=(n == 1) ? 0
        \\1;
        \\ja nplurals=1; plural=0;
        \\fr nplurals=3; plural=(n <= 1) ? 0
        \\(n != 0 && n % 1000000 == 0) ? 1
        \\2;
        \\cs nplurals=4; plural=(n == 1) ? 0
        \\((n >= 2 && n <= 4)) ? 1
        \\3;
        \\ru nplurals=4; plural=(n % 10 == 1 && n % 100 != 11) ? 0
        \\((n % 10 >= 2 && n % 10 <= 4) && (n % 100 < 12 || n % 100 > 14)) ? 1
        \\(n % 10 == 0 || (n % 10 >= 5 && n % 10 <= 9) || (n % 100 >= 11 && n % 100 <= 14)) ? 2
        \\3;
        \\ar nplurals=6; plural=(n == 0) ? 0
        \\(n == 1) ? 1
        \\(n == 2) ? 2
        \\((n % 100 >= 3 && n % 100 <= 10)) ? 3
        \\((n % 100 >= 11 && n % 100 <= 99)) ? 4
        \\5;
        \\lt nplurals=4; plural=(n % 10 == 1 && (n % 100 < 11 || n % 100 > 19)) ? 0
        \\((n % 10 >= 2 && n % 10 <= 9) && (n % 100 < 11 || n % 100 > 19)) ? 1
        \\3;
        \\lv nplurals=3; plural=(n % 10 == 0 || (n % 100 >= 11 && n % 100 <= 19)) ? 0
        \\(n % 10 == 1 && n % 100 != 11) ? 1
        \\2;
        \\sl nplurals=4; plural=(n % 100 == 1) ? 0
        \\(n % 100 == 2) ? 1
        \\((n % 100 >= 3 && n % 100 <= 4)) ? 2
        \\3;
        \\tzm nplurals=2; plural=(n <= 1 || (n >= 11 && n <= 99)) ? 0
        \\1;
        \\he nplurals=3; plural=(n == 1) ? 0
        \\(n == 2) ? 1
        \\2;
        \\
    , text.written());
}
