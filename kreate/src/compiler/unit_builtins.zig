//! The built-in rules one file decides (M2.4, spec §13.2.3.7): an unknown built-in, and one
//! used in a form its class doesn't take (spec §6.2, §7). A value takes `( )` and stands in
//! an expression; a routine is a row; a text form takes `:`; a variation is a text form that
//! is also a row; a marker stands alone in `{ }`. `@shuffle` and `@event` are an area's play
//! words, and `@wait` a routine's header word, which M2.5 checks.

const std = @import("std");
const assert = std.debug.assert;
const ast = @import("ast.zig");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const unit_references = @import("unit_references.zig");

const Node = ast.Node;
const Error = unit_module.Error;
const add = unit_references.add_diagnostic;

pub const Class = enum {
    value,
    routine,
    text_form,
    variation,
    marker,
    /// `@event`, after an area's name only.
    play_word,
    /// `@wait`, after an extern routine's parameters only.
    header_word,
};

pub const Builtin = struct { name: []const u8, class: Class };

/// Every built-in (spec §7). A built-in's id, which code names it by, is its place here.
pub const builtins = [_]Builtin{
    .{ .name = "@turns", .class = .value },
    .{ .name = "@choice_count", .class = .value },
    .{ .name = "@random", .class = .value },
    .{ .name = "@min", .class = .value },
    .{ .name = "@max", .class = .value },
    .{ .name = "@mod", .class = .value },
    .{ .name = "@int", .class = .value },
    .{ .name = "@floor", .class = .value },
    .{ .name = "@float", .class = .value },
    .{ .name = "@count", .class = .value },
    .{ .name = "@lowest", .class = .value },
    .{ .name = "@highest", .class = .value },
    .{ .name = "@range", .class = .value },
    .{ .name = "@random_item", .class = .value },
    .{ .name = "@value", .class = .value },
    .{ .name = "@item", .class = .value },
    .{ .name = "@times", .class = .value },
    .{ .name = "@this_visit", .class = .value },
    .{ .name = "@picks_since", .class = .value },
    .{ .name = "@plural_of", .class = .value },
    .{ .name = "@field", .class = .value },
    .{ .name = "@seed_random", .class = .routine },
    .{ .name = "@reset", .class = .routine },
    .{ .name = "@stopping", .class = .variation },
    .{ .name = "@cycle", .class = .variation },
    .{ .name = "@shuffle", .class = .variation },
    .{ .name = "@once", .class = .variation },
    .{ .name = "@plural", .class = .text_form },
    .{ .name = "@em", .class = .text_form },
    .{ .name = "@style", .class = .text_form },
    .{ .name = "@pause", .class = .marker },
    .{ .name = "@event", .class = .play_word },
    .{ .name = "@wait", .class = .header_word },
};

/// Each built-in's id, by its name.
pub const ids = std.StaticStringMap(u8).initComptime(entries: {
    var result: [builtins.len]struct { []const u8, u8 } = undefined;
    for (builtins, &result, 0..) |builtin, *entry, id| entry.* = .{ builtin.name, id };
    break :entries result;
});

/// Each built-in's class, by its name.
pub const classes = std.StaticStringMap(Class).initComptime(entries: {
    var result: [builtins.len]struct { []const u8, Class } = undefined;
    for (builtins, &result) |builtin, *entry| entry.* = .{ builtin.name, builtin.class };
    break :entries result;
});

/// Where a built-in stands, which decides the classes it may have.
const Place = enum {
    /// `{@pause(1)}`: alone in inline logic.
    inline_alone,
    /// As a row: a use.
    row,
    /// Inside an expression.
    expression,
    /// `{@em: …}`: a text form's head.
    form_head,
    /// `@stopping: …` as a row.
    variation_row,
    /// After an area's name.
    play_word,
};

/// A diagnostic for each built-in that is unknown or stands where its class can't.
pub fn check(context: *const unit_references.Context) Error!void {
    const tree = context.tree;
    assert(context.node_blocks.len >= tree.node_tags.len);
    for (1..tree.node_tags.len) |position| {
        const index: u32 = @intCast(position);
        if (context.node_blocks[index] == unit_references.skipped) continue;
        const node = tree.node(index);
        switch (node.tag) {
            .builtin_call => {
                const parent = tree.node_tags[context.node_parents[index]];
                const place: Place = switch (parent) {
                    .prose, .prompt, .tag => .inline_alone,
                    else => if (unit_references.is_row(context, index)) .row else .expression,
                };
                try check_one(context, node.main_token, place);
            },
            .form_builtin => try check_one(context, node.main_token, .form_head),
            .variation => try check_one(context, node.main_token, .variation_row),
            .area => if (node.data.rhs != ast.none) {
                try check_one(context, node.data.rhs, .play_word);
                const bark = tree.token_tags[node.main_token + 2] == .keyword_bark;
                const word = tree.token_text(node.data.rhs);
                if (bark and std.mem.eql(u8, word, "@event")) {
                    const message = "'@event' stands alone: not with 'bark'";
                    try add(context, node.data.rhs, .builtin_form, message);
                }
            },
            else => {},
        }
    }
}

fn check_one(
    context: *const unit_references.Context,
    token: ast.TokenIndex,
    place: Place,
) Error!void {
    const tree = context.tree;
    assert(tree.token_tags[token] == .builtin);
    const name = tree.token_text(token);
    var buffer: [unit_module.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const class = classes.get(name) orelse {
        unit_names.write_quoted(&writer, "", name) catch unreachable;
        writer.writeAll(" is no built-in") catch unreachable;
        return add(context, token, .unknown_builtin, writer.buffered());
    };
    const problem = problem_of(class, place) orelse {
        // Of the variations, only `@shuffle` is a play word.
        if (place != .play_word or class != .variation) return;
        if (std.mem.eql(u8, name, "@shuffle")) return;
        writer.print("'{s}' {s}", .{ name, play_word_problem }) catch unreachable;
        return add(context, token, .builtin_form, writer.buffered());
    };
    // A known name is short.
    writer.print("'{s}' {s}", .{ name, problem }) catch unreachable;
    try add(context, token, .builtin_form, writer.buffered());
}

const play_word_problem = "is no play word: an area takes '@shuffle' or '@event'";

/// What is wrong with a built-in of `class` at `place`, or null when nothing is.
fn problem_of(class: Class, place: Place) ?[]const u8 {
    if (place == .play_word) {
        if (class == .play_word or class == .variation) return null;
        return play_word_problem;
    }
    return switch (class) {
        .value => switch (place) {
            .inline_alone, .expression => null,
            .row => "is a value: it stands in an expression, not as a row",
            else => "is a value: it takes '( )' and no ':'",
        },
        .routine => switch (place) {
            .row => null,
            else => "is a routine: it stands as a row of its own",
        },
        .text_form => switch (place) {
            .form_head => null,
            .variation_row => "is no variation: a variation row takes '@stopping', " ++
                "'@cycle', '@shuffle' or '@once'",
            else => "is a text form: it takes ':' and its text",
        },
        .variation => switch (place) {
            .form_head, .variation_row => null,
            else => "is a text form: it takes ':' and its text",
        },
        .marker => switch (place) {
            .inline_alone => null,
            .form_head, .variation_row => "is a marker: it takes '( )' and no ':'",
            else => "is a marker: it stands alone in '{ }'",
        },
        .play_word => "stands only after an area's name",
        .header_word => "stands only after an extern routine's parameters",
    };
}

comptime {
    // Every built-in of spec §7, the play word and the header word.
    assert(classes.keys().len == 33 and ids.keys().len == builtins.len);
}
