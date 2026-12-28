//! The built-ins (spec §7), which the compiler checks and the runtime works out: a built-in's
//! id, which code names it by, is its place in `builtins`.

const std = @import("std");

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
