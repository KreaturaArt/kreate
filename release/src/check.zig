//! Whether everything is as a release needs it: one version, its changes, and one fizzy for the
//! plugin and the app that has it built in.

const std = @import("std");
const Io = std.Io;
const changelog = @import("changelog.zig");
const Run = @import("run.zig").Run;
const versions = @import("versions.zig");

/// What the two packages say of where they have fizzy from.
const Package = struct {
    dependencies: struct { fizzy: struct { url: []const u8 } },
};

const PluginPins = struct { min_sdk_version: []const u8 };

/// Without a tag it says what is still to do for the right one, and only refuses what is wrong
/// at any time.
pub fn check(run: *Run, folder: Io.Dir, tag: ?[]const u8) ![]const u8 {
    const version = try versions.current(run, folder);
    try check_pins(run, folder);
    if (tag) |name| {
        const named = std.mem.cutPrefix(u8, name, "v") orelse "";
        if (!std.mem.eql(u8, named, version)) {
            return run.refuse("the tag is '{s}', but the version is {s}, whose tag is 'v{s}'", .{
                name, version, version,
            });
        }
    }
    const changes = try run.read(folder, changelog.path);
    if (try changelog.problem_with(run, changes, version)) |problem| {
        if (tag != null) return run.refuse("{s}", .{problem});
        return run.print("{s} can't be released yet: {s}", .{ version, problem });
    }
    return run.print("{s} can be released", .{version});
}

/// The plugin is compiled against the fizzy that is in the app.
fn check_pins(run: *Run, folder: Io.Dir) !void {
    const plugin_path = "fizzy-kreate/build.zig.zon";
    const app_path = "kreate-app/build.zig.zon";
    const plugin = try run.read_zon(Package, folder, plugin_path);
    const sdk = between(plugin.dependencies.fizzy.url, "/fizzy-sdk-v", ".tar.gz") orelse {
        return run.refuse("{s} takes fizzy from '{s}', which is no release of its SDK", .{
            plugin_path, plugin.dependencies.fizzy.url,
        });
    };
    const pins = try run.read_zon(PluginPins, folder, "fizzy-kreate/plugin.zig.zon");
    if (!std.mem.eql(u8, sdk, pins.min_sdk_version)) {
        return run.refuse(
            "fizzy-kreate/plugin.zig.zon has min_sdk_version {s}, but build.zig.zon has {s}",
            .{ pins.min_sdk_version, sdk },
        );
    }
    const app = try run.read_zon(Package, folder, app_path);
    const built_in = between(app.dependencies.fizzy.url, "?ref=sdk-v", "#") orelse "";
    if (!std.mem.eql(u8, sdk, built_in)) {
        return run.refuse("the plugin is made for fizzy's SDK {s}, but {s} has fizzy from '{s}'", .{
            sdk, app_path, app.dependencies.fizzy.url,
        });
    }
}

fn between(text: []const u8, before: []const u8, after: []const u8) ?[]const u8 {
    const start = (std.mem.indexOf(u8, text, before) orelse return null) + before.len;
    const end = std.mem.indexOfPos(u8, text, start, after) orelse return null;
    return text[start..end];
}
