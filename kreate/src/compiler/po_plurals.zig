//! The `Plural-Forms` of a PO file's header (spec §10.3.7): which of a text's forms a number
//! takes. kreate writes one with a form for each of CLDR's categories, and a translation tool
//! may write its own over it: with other forms for the same place, or without the one that
//! only fractions take. So an import works out what the header says for enough whole numbers,
//! and finds each category's form by the numbers it has.
//!
//! The expression is C's, as gettext reads it: `n`, whole numbers, `? :`, `||`, `&&`,
//! comparisons, `+ - * / %`, `!` and parentheses. It is read into steps for a stack, so
//! nothing recurses.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

const Category = core.languages.Category;
const Language = core.Language;

/// A plural has a form for each of CLDR's categories at most.
pub const forms_max = std.meta.fieldNames(Category).len;

/// The longest that kreate writes is half of it.
const steps_max = 512;
const depth_max = 64;

const Operator = enum {
    group,
    /// `?` before its `:`, and both.
    question,
    choose,
    either,
    both,
    equal,
    not_equal,
    less,
    less_equal,
    greater,
    greater_equal,
    add,
    subtract,
    multiply,
    divide,
    remainder,
    not,

    /// What binds tighter is more.
    fn precedence(operator: Operator) u8 {
        return switch (operator) {
            .group => 0,
            .question, .choose => 1,
            .either => 2,
            .both => 3,
            .equal, .not_equal => 4,
            .less, .less_equal, .greater, .greater_equal => 5,
            .add, .subtract => 6,
            .multiply, .divide, .remainder => 7,
            .not => 8,
        };
    }
};

const Step = union(enum) { number, whole: u32, operator: Operator };

/// The longer of two that start the same comes first.
const infixes = [_]struct { []const u8, Operator }{
    .{ "||", .either },        .{ "&&", .both },   .{ "==", .equal },   .{ "!=", .not_equal },
    .{ "<=", .less_equal },    .{ "<", .less },    .{ "+", .add },      .{ "-", .subtract },
    .{ ">=", .greater_equal }, .{ ">", .greater }, .{ "*", .multiply }, .{ "/", .divide },
    .{ "%", .remainder },
};

pub const Error = error{
    /// It isn't `nplurals=N; plural=EXPRESSION;`, or longer than any language's.
    PluralFormsMalformed,
};

/// A header's `Plural-Forms`, read.
pub const PluralForms = struct {
    count: u32,
    steps: [steps_max]Step = undefined,
    steps_count: u32 = 0,

    pub fn read(field: []const u8) Error!PluralForms {
        var rest = std.mem.trim(u8, field, " \t");
        rest = try after(rest, "nplurals");
        rest = try after(rest, "=");
        const end = std.mem.indexOfScalar(u8, rest, ';') orelse return error.PluralFormsMalformed;
        const count = std.fmt.parseInt(u32, std.mem.trim(u8, rest[0..end], " \t"), 10) catch
            return error.PluralFormsMalformed;
        if (count == 0 or count > forms_max) return error.PluralFormsMalformed;
        rest = try after(rest[end + 1 ..], "plural");
        rest = try after(rest, "=");
        rest = std.mem.trimEnd(u8, rest, "; \t");
        var forms: PluralForms = .{ .count = count };
        var reader: Reader = .{ .forms = &forms, .text = rest };
        try reader.run();
        assert(forms.steps_count > 0);
        return forms;
    }

    /// The place of the form that `number` takes, or null when the header gives none of its.
    pub fn form_of(forms: *const PluralForms, number: u64) ?u32 {
        var stack: core.BoundedStack(u64, depth_max) = .{};
        for (forms.steps[0..forms.steps_count]) |step| {
            const value: u64 = switch (step) {
                .number => number,
                .whole => |whole| whole,
                .operator => |operator| switch (operator) {
                    .not => @intFromBool(stack.pop().? == 0),
                    .choose => value: {
                        const otherwise = stack.pop().?;
                        const then = stack.pop().?;
                        break :value if (stack.pop().? != 0) then else otherwise;
                    },
                    else => value: {
                        const right = stack.pop().?;
                        const left = stack.pop().?;
                        break :value apply(operator, left, right) orelse return null;
                    },
                },
            };
            stack.push(value) catch return null;
        }
        const form = stack.pop().?;
        assert(stack.is_empty());
        return if (form < forms.count) @intCast(form) else null;
    }

    fn add(forms: *PluralForms, step: Step) Error!void {
        if (forms.steps_count == steps_max) return error.PluralFormsMalformed;
        forms.steps[forms.steps_count] = step;
        forms.steps_count += 1;
    }
};

fn after(text: []const u8, word: []const u8) Error![]const u8 {
    const trimmed = std.mem.trimStart(u8, text, " \t");
    if (!std.mem.startsWith(u8, trimmed, word)) return error.PluralFormsMalformed;
    return std.mem.trimStart(u8, trimmed[word.len..], " \t");
}

/// What an operator of two gives, or null for one no number has.
fn apply(operator: Operator, left: u64, right: u64) ?u64 {
    return switch (operator) {
        .either => @intFromBool(left != 0 or right != 0),
        .both => @intFromBool(left != 0 and right != 0),
        .equal => @intFromBool(left == right),
        .not_equal => @intFromBool(left != right),
        .less => @intFromBool(left < right),
        .less_equal => @intFromBool(left <= right),
        .greater => @intFromBool(left > right),
        .greater_equal => @intFromBool(left >= right),
        .add => left +| right,
        .subtract => left -% right,
        .multiply => left *| right,
        .divide => if (right == 0) null else left / right,
        .remainder => if (right == 0) null else left % right,
        .group, .question, .choose, .not => unreachable,
    };
}

/// Reads an expression into steps, operators after their operands, by the operators that
/// wait for theirs (Dijkstra's shunting yard).
const Reader = struct {
    forms: *PluralForms,
    text: []const u8,
    index: u32 = 0,
    waiting: core.BoundedStack(Operator, depth_max) = .{},

    fn run(reader: *Reader) Error!void {
        var wants_value = true;
        while (reader.index < reader.text.len) {
            const byte = reader.text[reader.index];
            if (byte == ' ' or byte == '\t') {
                reader.index += 1;
            } else if (wants_value) {
                wants_value = !try reader.read_value(byte);
            } else {
                wants_value = try reader.read_infix(byte);
            }
        }
        if (wants_value) return error.PluralFormsMalformed;
        while (reader.waiting.pop()) |operator| {
            if (operator == .group or operator == .question) return error.PluralFormsMalformed;
            try reader.forms.add(.{ .operator = operator });
        }
    }

    /// At a value or what may stand before one; whether it was the value.
    fn read_value(reader: *Reader, byte: u8) Error!bool {
        const start = reader.index;
        reader.index += 1;
        switch (byte) {
            'n' => try reader.forms.add(.number),
            '0'...'9' => {
                while (reader.index < reader.text.len and
                    std.ascii.isDigit(reader.text[reader.index])) reader.index += 1;
                const digits = reader.text[start..reader.index];
                const whole = std.fmt.parseInt(u32, digits, 10) catch
                    return error.PluralFormsMalformed;
                try reader.forms.add(.{ .whole = whole });
            },
            '(', '!' => {
                const operator: Operator = if (byte == '(') .group else .not;
                reader.waiting.push(operator) catch return error.PluralFormsMalformed;
                return false;
            },
            else => return error.PluralFormsMalformed,
        }
        assert(reader.index > start);
        return true;
    }

    /// At what stands after a value; whether another value follows it.
    fn read_infix(reader: *Reader, byte: u8) Error!bool {
        switch (byte) {
            ')' => {
                try reader.end_until(.group);
                reader.index += 1;
                return false;
            },
            ':' => {
                try reader.end_until(.question);
                reader.waiting.push(.choose) catch unreachable;
                reader.index += 1;
                return true;
            },
            '?' => {
                try reader.end_tighter(Operator.question.precedence() + 1);
                reader.waiting.push(.question) catch return error.PluralFormsMalformed;
                reader.index += 1;
                return true;
            },
            else => {},
        }
        for (infixes) |infix| {
            const written, const operator = infix;
            if (!std.mem.startsWith(u8, reader.text[reader.index..], written)) continue;
            try reader.end_tighter(operator.precedence());
            reader.waiting.push(operator) catch return error.PluralFormsMalformed;
            reader.index += @intCast(written.len);
            return true;
        }
        return error.PluralFormsMalformed;
    }

    /// Ends the operators that bind at least as tight as `precedence`.
    fn end_tighter(reader: *Reader, precedence: u8) Error!void {
        assert(precedence > 0);
        while (reader.waiting.top()) |operator| {
            if (operator.precedence() < precedence) return;
            try reader.forms.add(.{ .operator = reader.waiting.pop().? });
        }
    }

    /// Ends the operators up to `opened`, and takes that.
    fn end_until(reader: *Reader, opened: Operator) Error!void {
        while (reader.waiting.pop()) |operator| {
            if (operator == opened) return;
            if (operator == .group or operator == .question) break;
            try reader.forms.add(.{ .operator = operator });
        }
        return error.PluralFormsMalformed;
    }
};

/// Where a file has the form of each category of a language, in CLDR's order.
pub const Order = struct {
    /// How many forms a text of the file has.
    file_count: u32,
    places: [forms_max]u8 = undefined,
    count: u32,

    pub fn list(order: *const Order) []const u8 {
        assert(order.count > 0 and order.count <= forms_max);
        return order.places[0..order.count];
    }
};

pub const Found = union(enum) {
    order: Order,
    /// The file's forms split the numbers of this category, or none is for it.
    missing: Category,
};

/// The order of kreate's own files.
pub fn own_order(language: Language) Order {
    var order: Order = .{ .file_count = language.forms_count(), .count = language.forms_count() };
    for (order.places[0..order.count], 0..) |*place, index| place.* = @intCast(index);
    return order;
}

/// Enough whole numbers to tell any language's categories, and those of the languages that
/// have one for millions.
const numbers_end = 1000;
const millions = [_]u64{ 1_000_000, 2_000_000, 1_000_001 };

/// The order of the forms of `field`, a file's `Plural-Forms`, for `language`.
pub fn order_of(field: []const u8, language: Language) Error!Found {
    const forms: PluralForms = try .read(field);
    const none = std.math.maxInt(u8);
    var by_category: [forms_max]u8 = @splat(none);
    var is_used: [forms_max]bool = @splat(false);
    for (0..numbers_end + millions.len) |index| {
        const number: u64 = if (index < numbers_end) index else millions[index - numbers_end];
        var buffer: [16]u8 = undefined;
        const printed = std.fmt.bufPrint(&buffer, "{d}", .{number}) catch unreachable;
        const category = language.category(printed);
        const form = forms.form_of(number) orelse return error.PluralFormsMalformed;
        const known = &by_category[@backingInt(category)];
        if (known.* != none and known.* != form) return .{ .missing = category };
        known.* = @intCast(form);
        is_used[form] = true;
    }
    var order: Order = .{ .file_count = forms.count, .count = 0 };
    var own = language.categories().iterator();
    while (own.next()) |category| : (order.count += 1) {
        var form = by_category[@backingInt(category)];
        if (form == none) {
            // No whole number has it: it is the form that the header counts and never gives.
            if (order.count >= forms.count or is_used[order.count]) return .{ .missing = category };
            form = @intCast(order.count);
        }
        order.places[order.count] = form;
    }
    assert(order.count == language.forms_count());
    return .{ .order = order };
}
