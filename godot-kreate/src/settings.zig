//! The project's settings of the plugin (spec §12.3), each with what it is where a project has
//! none.

const std = @import("std");
const godot = @import("godot");
const variants = @import("variants.zig");

const ProjectSettings = godot.class.ProjectSettings;
const Variant = godot.builtin.Variant;

/// The folder that holds the story.
pub const story_default = "res://story";
/// The group of the player's body, which enters the zones.
pub const player_group_default = "player";
/// How long an actor that barked at the player stays silent when the player comes near again.
pub const bark_cooldown_ms_default = 5000;

/// The text of the setting `path`, in `buffer`, or `default` where the project has none.
pub fn text_of(
    comptime path: [:0]const u8,
    default: []const u8,
    buffer: *[variants.text_bytes_max]u8,
) []const u8 {
    const value = value_of(path) orelse return default;
    defer value.deinit();
    const text = variants.text_of(value, buffer) orelse return default;
    return if (text.len == 0) default else text;
}

/// The milliseconds of the setting `path`, or `default`: none are negative.
pub fn milliseconds_of(comptime path: [:0]const u8, default: u64) u64 {
    const value = value_of(path) orelse return default;
    defer value.deinit();
    return switch (value.tag) {
        .int => std.math.cast(u64, value.as(i64).?) orelse default,
        .float => @intFromFloat(@max(0, @min(value.as(f64).?, std.math.maxInt(i32)))),
        else => default,
    };
}

pub fn truth_of(comptime path: [:0]const u8) bool {
    const value = value_of(path) orelse return false;
    defer value.deinit();
    return value.as(bool) orelse false;
}

fn value_of(comptime path: [:0]const u8) ?Variant {
    var name = variants.string_of(path);
    defer name.deinit();
    if (!ProjectSettings.hasSetting(name)) return null;
    return ProjectSettings.getSetting(name, .{});
}
