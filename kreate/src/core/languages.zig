//! What kreate knows of a language (spec §10.1.2, §10.5): its plural rules, decimal sign, list
//! separator and direction. The data is the Unicode CLDR's (language_table.zig, which
//! tools/languages.zig writes).
//!
//! A code is a language with an optional script and region: `de`, `de_AT`, `zh_Hant`,
//! `zh_Hant_HK`. One the table doesn't have is looked up without its region, then without its
//! script: the table holds every script and region that differs from what that finds.
//!
//! A plural category depends on the number as it prints: CLDR tells `1` from `1.0`. So a
//! number comes here as text.

const std = @import("std");
const assert = std.debug.assert;
const table = @import("language_table.zig");

pub const Direction = enum { left_to_right, right_to_left };

/// CLDR's plural categories, in its order, which is the order of a story's forms.
pub const Category = enum { zero, one, two, few, many, other };

/// A set of plural rules, as CLDR writes them; empty for a category it doesn't have. Every
/// language has `other`, which is what no rule holds for.
pub const Plurals = struct {
    zero: []const u8 = "",
    one: []const u8 = "",
    two: []const u8 = "",
    few: []const u8 = "",
    many: []const u8 = "",
};

pub const Row = struct {
    code: []const u8,
    plurals: u8,
    decimal_sign: []const u8,
    list_separator: []const u8,
    direction: Direction,
};

/// A row of the table, on one line there.
pub fn row(
    code: []const u8,
    plurals: u8,
    decimal_sign: []const u8,
    list_separator: []const u8,
    direction: Direction,
) Row {
    assert(plurals < table.plurals.len);
    assert(decimal_sign.len > 0 and list_separator.len > 0);
    return .{
        .code = code,
        .plurals = plurals,
        .decimal_sign = decimal_sign,
        .list_separator = list_separator,
        .direction = direction,
    };
}

pub const FindError = error{
    /// Not `de`, `de_AT`, `zh_Hant` or `zh_Hant_HK` in form.
    LanguageMalformed,
    /// CLDR has no plural rules for it, or none of its other data.
    LanguageUnknown,
};

/// The longest a code is: `zgh_Tfng_MA` in the table, `xxx_Xxxx_XX` or `_000` in form.
pub const code_bytes_max = 12;

pub const Language = struct {
    index: u16,

    /// The source language of a story that names none.
    pub const english: Language = find("en") catch unreachable;

    /// The language of `code`, by its longest part the table has.
    pub fn find(code: []const u8) FindError!Language {
        if (!is_well_formed(code)) return error.LanguageMalformed;
        assert(code.len <= code_bytes_max);
        var name = code;
        for (0..parts_max) |_| {
            if (find_exactly(name)) |index| return .{ .index = index };
            const end = std.mem.lastIndexOfScalar(u8, name, '_') orelse
                return error.LanguageUnknown;
            name = name[0..end];
        }
        unreachable;
    }

    pub fn decimal_sign(language: Language) []const u8 {
        return table.rows[language.index].decimal_sign;
    }

    /// What stands between two items of a list, its spaces included.
    pub fn list_separator(language: Language) []const u8 {
        return table.rows[language.index].list_separator;
    }

    pub fn direction(language: Language) Direction {
        return table.rows[language.index].direction;
    }

    /// The categories the language has, in CLDR's order.
    pub fn categories(language: Language) std.EnumSet(Category) {
        return categories_of(table.rows[language.index].plurals);
    }

    /// How many plural forms a text has in the language: at least 1, for `other`.
    pub fn forms_count(language: Language) u32 {
        return @intCast(language.categories().count());
    }

    pub fn category(language: Language, printed: []const u8) Category {
        return category_of(table.rows[language.index].plurals, printed);
    }

    /// gettext's `Plural-Forms` for the language: how many forms a text has, and the place of
    /// the one for the whole number `n`, a C expression, among the forms as `form_index` has
    /// them. A category that only fractions have is counted, and never chosen.
    pub fn write_plural_forms(
        language: Language,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        return write_plurals(table.rows[language.index].plurals, writer);
    }

    /// The place of the form for the number that prints as `printed` among the language's
    /// forms. `printed` has ASCII digits and a point, whatever the language's decimal sign.
    pub fn form_index(language: Language, printed: []const u8) u32 {
        const wanted = language.category(printed);
        var index: u32 = 0;
        var own = language.categories().iterator();
        while (own.next()) |found| : (index += 1) {
            if (found == wanted) return index;
        }
        unreachable;
    }
};

/// A code as a linked story keeps it: its bytes, then zeros.
pub const Code = extern struct {
    bytes: [code_bytes_max]u8,

    /// `code` as `Language.find` takes it.
    pub fn of(code: []const u8) Code {
        assert(is_well_formed(code));
        var result: Code = .{ .bytes = @splat(0) };
        @memcpy(result.bytes[0..code.len], code);
        return result;
    }

    pub fn text(code: *const Code) []const u8 {
        const end = std.mem.indexOfScalar(u8, &code.bytes, 0) orelse code.bytes.len;
        return code.bytes[0..end];
    }

    /// Whether it is a code of a language the table finds, as `of` makes it.
    pub fn is_valid(code: *const Code) bool {
        const found = code.text();
        _ = Language.find(found) catch return false;
        return std.mem.allEqual(u8, code.bytes[found.len..], 0);
    }
};

/// The place among `codes` of the language that the one at `place` falls back on, if the story
/// is translated to it: a language of a region has the language's own, but one in another script
/// is another language, and the source's, the first, is what every one falls back on.
pub fn fallback_of(codes: []const Code, place: u32) ?u32 {
    assert(place > 0 and place < codes.len);
    const code = codes[place].text();
    const end = std.mem.lastIndexOfScalar(u8, code, '_') orelse return null;
    // `Hant` is a script; `AT` and `419` are regions.
    if (code.len - end - 1 > 3) return null;
    for (codes[1..], 1..) |*own, index| {
        if (std.mem.eql(u8, own.text(), code[0..end])) return @intCast(index);
    }
    return null;
}

/// A language, a script and a region.
const parts_max = 3;

fn find_exactly(code: []const u8) ?u16 {
    var low: u16 = 0;
    var high: u16 = table.rows.len;
    while (low < high) {
        const middle = low + (high - low) / 2;
        switch (std.mem.order(u8, code, table.rows[middle].code)) {
            .eq => return middle,
            .lt => high = middle,
            .gt => low = middle + 1,
        }
    }
    return null;
}

/// `de`, `gsw`, then `_Latn`, then `_AT` or `_419`.
fn is_well_formed(code: []const u8) bool {
    var parts = std.mem.splitScalar(u8, code, '_');
    const language = parts.first();
    if (language.len < 2 or language.len > 3) return false;
    for (language) |letter| if (!std.ascii.isLower(letter)) return false;
    var part = parts.next() orelse return true;
    if (part.len == 4) {
        if (!std.ascii.isUpper(part[0])) return false;
        for (part[1..]) |letter| if (!std.ascii.isLower(letter)) return false;
        part = parts.next() orelse return true;
    }
    if (parts.next() != null) return false;
    return switch (part.len) {
        2 => std.ascii.isUpper(part[0]) and std.ascii.isUpper(part[1]),
        3 => for (part) |digit| {
            if (!std.ascii.isDigit(digit)) break false;
        } else true,
        else => false,
    };
}

/// What a rule asks of a number, without its sign: `n` its value, `i` its whole part, `v` the
/// count of its fraction's digits, `f` those digits as a number, `t` without their trailing
/// zeros. `e` is the exponent of a number like `1.2 million`, which kreate never prints: 0.
const Operand = enum { n, i, v, f, t, e };

const Range = struct { low: u32, high: u32 };

/// `i % 100 != 12..14,17`.
const Relation = struct {
    operand: Operand,
    /// 0 for none.
    modulus: u32,
    negated: bool,
    ranges: []const Range,
    /// The next relation is another `or`'s, or there is none: the rule holds if all since the
    /// last such one do.
    last: bool,

    fn holds(relation: *const Relation, number: *const Operands) bool {
        const whole = number.value(relation.operand) orelse return relation.negated;
        const value = if (relation.modulus == 0) whole else whole % relation.modulus;
        for (relation.ranges) |range| {
            if (value >= range.low and value <= range.high) return !relation.negated;
        }
        return relation.negated;
    }
};

const Operands = struct {
    i: u64,
    v: u32,
    f: u64,
    t: u64,

    /// Null for a number that isn't digits with a point: one not finite.
    fn of(printed: []const u8) ?Operands {
        const text = if (printed.len > 0 and printed[0] == '-') printed[1..] else printed;
        if (text.len == 0 or !std.ascii.isDigit(text[0])) return null;
        const point = std.mem.indexOfScalar(u8, text, '.') orelse text.len;
        const fraction = text[@min(point + 1, text.len)..];
        return .{
            .i = number_of(text[0..point]),
            .v = @intCast(fraction.len),
            .f = number_of(fraction),
            .t = number_of(std.mem.trimEnd(u8, fraction, "0")),
        };
    }

    /// Null for a value that isn't whole, which is in no rule's range.
    fn value(operands: *const Operands, operand: Operand) ?u64 {
        return switch (operand) {
            .n => if (operands.t == 0) operands.i else null,
            .i => operands.i,
            .v => operands.v,
            .f => operands.f,
            .t => operands.t,
            .e => 0,
        };
    }
};

/// More than any number a rule names, and a multiple of every modulus.
const large: u64 = 1_000_000_000_000_000_000;

/// The number the digits write. One past `large` keeps its last 18 digits, above `large`: no
/// rule tells it from the number itself.
fn number_of(digits: []const u8) u64 {
    var number: u64 = 0;
    var is_large = false;
    for (digits) |digit| {
        assert(std.ascii.isDigit(digit));
        number = number * 10 + (digit - '0');
        if (number >= large) {
            is_large = true;
            number %= large;
        }
    }
    return if (is_large) number + large else number;
}

/// The categories with a rule of their own: all but `other`.
const ruled = std.meta.fieldNames(Plurals);

fn categories_of(plurals: u8) std.EnumSet(Category) {
    var found: std.EnumSet(Category) = .initOne(.other);
    for (rules[plurals], 0..) |rule, index| {
        if (rule.len > 0) found.insert(@fromBackingInt(@as(u3, @intCast(index))));
    }
    return found;
}

fn category_of(plurals: u8, printed: []const u8) Category {
    const number = Operands.of(printed) orelse return .other;
    for (rules[plurals], 0..) |rule, index| {
        var all = true;
        for (rule) |*relation| {
            all = all and relation.holds(&number);
            if (!relation.last) continue;
            if (all) return @fromBackingInt(@as(u3, @intCast(index)));
            all = true;
        }
    }
    return .other;
}

/// The rules as gettext's `Plural-Forms` has them (`Language.write_plural_forms`): each
/// category's rule and its place, tried in order, then the last place.
fn write_plurals(plurals: u8, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const count = categories_of(plurals).count();
    try writer.print("nplurals={d}; plural=", .{count});
    var place: u32 = 0;
    for (rules[plurals]) |rule| {
        if (rule.len == 0) continue;
        switch (truth_of_rule(rule)) {
            .never => {},
            // No rule holds for every whole number: `other` would be of no use.
            .always => unreachable,
            .depends => {
                try writer.writeAll("(");
                try write_rule(rule, writer);
                try writer.print(") ? {d} : ", .{place});
            },
        }
        place += 1;
    }
    assert(place + 1 == count);
    try writer.print("{d};", .{place});
}

/// What a relation or a rule says of the whole numbers, which `n` stands for: they have no
/// fraction and no exponent.
const Truth = enum { always, never, depends };

fn truth_of(relation: *const Relation) Truth {
    if (relation.operand == .n or relation.operand == .i) return .depends;
    const whole: Operands = .{ .i = 0, .v = 0, .f = 0, .t = 0 };
    return if (relation.holds(&whole)) .always else .never;
}

/// Of the relations up to the next `or`: `never` if one never holds.
fn truth_of_all(relations: []const Relation) Truth {
    var truth: Truth = .always;
    for (relations) |*relation| {
        switch (truth_of(relation)) {
            .never => return .never,
            .depends => truth = .depends,
            .always => {},
        }
        if (relation.last) break;
    }
    return truth;
}

fn truth_of_rule(rule: []const Relation) Truth {
    var truth: Truth = .never;
    var is_start = true;
    for (rule, 0..) |*relation, index| {
        if (is_start) switch (truth_of_all(rule[index..])) {
            .always => return .always,
            .depends => truth = .depends,
            .never => {},
        };
        is_start = relation.last;
    }
    return truth;
}

/// The parts of `rule` that depend on `n`: `n % 10 == 1 && n % 100 != 11 || n == 0`.
fn write_rule(rule: []const Relation, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    var is_start = true;
    var skipped = false;
    // What joins the next relation to what is written.
    var join: []const u8 = "";
    for (rule, 0..) |*relation, index| {
        if (is_start) skipped = truth_of_all(rule[index..]) == .never;
        is_start = relation.last;
        if (skipped) continue;
        if (truth_of(relation) == .depends) {
            try writer.writeAll(join);
            try write_relation(relation, writer);
            join = " && ";
        }
        if (relation.last) join = " || ";
    }
    assert(join.len > 0);
}

/// One comparison stands alone; more of them in parentheses, as `&&` and `||` mix.
fn write_relation(
    relation: *const Relation,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    var buffer: [32]u8 = undefined;
    const value = if (relation.modulus == 0)
        "n"
    else
        std.fmt.bufPrint(&buffer, "n % {d}", .{relation.modulus}) catch unreachable;
    const single = relation.ranges.len == 1 and
        (relation.ranges[0].low == relation.ranges[0].high or relation.ranges[0].low == 0);
    if (!single) try writer.writeAll("(");
    for (relation.ranges, 0..) |range, index| {
        if (index > 0) try writer.writeAll(if (relation.negated) " && " else " || ");
        if (range.low == range.high) {
            const sign = if (relation.negated) "!=" else "==";
            try writer.print("{s} {s} {d}", .{ value, sign, range.low });
        } else if (range.low == 0) {
            const sign = if (relation.negated) ">" else "<=";
            try writer.print("{s} {s} {d}", .{ value, sign, range.high });
        } else if (relation.negated) {
            // Among others, joined by `&&`.
            const open, const close = if (relation.ranges.len > 1) .{ "(", ")" } else .{ "", "" };
            try writer.print("{s}{s} < {d} || {s} > {d}{s}", .{
                open, value, range.low, value, range.high, close,
            });
        } else {
            try writer.print("{s} >= {d} && {s} <= {d}", .{ value, range.low, value, range.high });
        }
    }
    if (!single) try writer.writeAll(")");
}

/// Each set of `table.plurals`, read when kreate is compiled.
const rules: [table.plurals.len][ruled.len][]const Relation = read: {
    @setEvalBranchQuota(1_000_000);
    var read: [table.plurals.len][ruled.len][]const Relation = undefined;
    for (table.plurals, &read) |plurals, *set| {
        for (ruled, set) |name, *rule| rule.* = parse_rule(@field(plurals, name));
    }
    break :read read;
};

/// Reads a rule: relations joined by `and`, which binds tighter, and `or`.
fn parse_rule(comptime text: []const u8) []const Relation {
    comptime {
        var relations: []const Relation = &.{};
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        while (words.next()) |operand| {
            var relation: Relation = .{
                .operand = std.meta.stringToEnum(Operand, operand).?,
                .modulus = 0,
                .negated = false,
                .ranges = &.{},
                .last = true,
            };
            var word = words.next().?;
            if (std.mem.eql(u8, word, "%")) {
                relation.modulus = number_in(words.next().?);
                assert(large % relation.modulus == 0);
                word = words.next().?;
            }
            relation.negated = std.mem.eql(u8, word, "!=");
            assert(relation.negated or std.mem.eql(u8, word, "="));
            relation.ranges = parse_ranges(words.next().?);
            if (words.next()) |join| {
                relation.last = std.mem.eql(u8, join, "or");
                assert(relation.last or std.mem.eql(u8, join, "and"));
                assert(words.peek() != null);
            }
            relations = relations ++ .{relation};
        }
        return relations;
    }
}

/// `2..4,9`.
fn parse_ranges(comptime text: []const u8) []const Range {
    comptime {
        var ranges: []const Range = &.{};
        var parts = std.mem.splitScalar(u8, text, ',');
        while (parts.next()) |part| {
            const dots = std.mem.indexOf(u8, part, "..");
            const low = number_in(part[0 .. dots orelse part.len]);
            const high = if (dots) |at| number_in(part[at + 2 ..]) else low;
            assert(low <= high);
            ranges = ranges ++ .{Range{ .low = low, .high = high }};
        }
        return ranges;
    }
}

fn number_in(comptime text: []const u8) u32 {
    return std.fmt.parseInt(u32, text, 10) catch unreachable;
}

comptime {
    @setEvalBranchQuota(100_000);
    for (std.meta.fieldNames(Category)[0..ruled.len], ruled) |category, name| {
        assert(std.mem.eql(u8, category, name));
    }
    for (table.rows[0 .. table.rows.len - 1], table.rows[1..]) |a, b| {
        assert(std.mem.order(u8, a.code, b.code) == .lt);
        assert(is_well_formed(a.code) and is_well_formed(b.code));
    }
}
