//! The project's settings of the plugin (spec §12.3), each with what it is where a project has
//! none.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const variants = @import("variants.zig");

const Dictionary = godot.builtin.Dictionary;
const ProjectSettings = godot.class.ProjectSettings;
const String = godot.builtin.String;
const Variant = godot.builtin.Variant;

/// The folder that holds the story.
pub const story_default = "res://story";
/// The group of the player's body, which enters the zones.
pub const player_group_default = "player";
/// How long an actor that barked at the player stays silent when the player comes near again.
pub const bark_cooldown_ms_default = 5000;

const bundle_extension = ".kreate.bin";
pub const bundle_path_bytes_max = variants.text_bytes_max + bundle_extension.len;

/// The folder of the story, in `buffer`, without a `/` at its end.
pub fn story_folder(buffer: *[variants.text_bytes_max]u8) []const u8 {
    return std.mem.trimEnd(u8, text_of("kreate/story", story_default, buffer), "/");
}

/// Where an exported game has the bundle of the story in `folder`, in `buffer`: beside it, named
/// after it, as `kreate build` does.
pub fn bundle_path(folder: []const u8, buffer: *[bundle_path_bytes_max]u8) []const u8 {
    assert(folder.len > 0 and folder.len <= variants.text_bytes_max);
    // The project's own folder, `res://`, has no name.
    const place = if (folder[folder.len - 1] == ':') story_default else folder;
    return std.fmt.bufPrint(buffer, "{s}" ++ bundle_extension, .{place}) catch unreachable;
}

/// Shows the settings in the project's settings, in the editor. One that a project leaves as it is
/// isn't written to its `project.godot`.
pub fn declare() void {
    declare_one("kreate/story", .string, variants.variant_of_text(story_default));
    const player_group = variants.variant_of_text(player_group_default);
    declare_one("kreate/player_group", .string, player_group);
    declare_one("kreate/bark_cooldown_ms", .int, .init(i64, bark_cooldown_ms_default));
    declare_one("kreate/talk_on_click", .bool, .init(bool, false));
}

fn declare_one(comptime path: [:0]const u8, tag: Variant.Tag, default: Variant) void {
    defer default.deinit();
    var name: String = .fromLatin1(path);
    defer name.deinit();
    if (!ProjectSettings.hasSetting(name)) ProjectSettings.setSetting(name, default);
    ProjectSettings.setInitialValue(name, default);
    ProjectSettings.setAsBasic(name, true);
    var info: Dictionary = .init();
    defer info.deinit();
    variants.put(&info, "name", .init(String, name));
    variants.put(&info, "type", .init(i64, @backingInt(tag)));
    const is_story = comptime std.mem.eql(u8, path, "kreate/story");
    if (is_story) {
        const hint: i64 = @backingInt(@as(godot.global.PropertyHint, .property_hint_dir));
        variants.put(&info, "hint", .init(i64, hint));
    }
    ProjectSettings.addPropertyInfo(info);
}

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
