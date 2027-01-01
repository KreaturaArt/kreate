//! What the tests share: a repository in a temporary folder with just the files that the tool
//! reads, and the workflow's artifacts, whose libraries are only headers.

const std = @import("std");
const testing = std.testing;
const app = @import("app.zig");
const command = @import("main.zig").command;
const gather = @import("gather.zig");
const plugin = @import("plugin.zig");
const Run = @import("run.zig").Run;
const versions = @import("versions.zig");

pub const Bench = struct {
    arena: std.heap.ArenaAllocator,
    folder: testing.TmpDir,

    pub fn init(bench: *Bench) !void {
        bench.* = .{ .arena = .init(testing.allocator), .folder = testing.tmpDir(.{}) };
        try bench.write("CHANGELOG.md",
            \\# Changelog
            \\
            \\## 0.2.0 (not released yet)
            \\
            \\- More.
            \\
            \\## 0.1.0 (2027-01-31)
            \\
            \\- All of it.
            \\
        );
        try bench.write_manifests("0.1.0", "0.2.32");
    }

    pub fn deinit(bench: *Bench) void {
        bench.folder.cleanup();
        bench.arena.deinit();
    }

    /// Every file with the version, and which SDK of fizzy's the plugin and the app have.
    pub fn write_manifests(bench: *Bench, version: []const u8, sdk: []const u8) !void {
        for (versions.places) |place| {
            const is_json = std.mem.endsWith(u8, place.path, ".json");
            try bench.write(place.path, if (is_json) try bench.format(
                \\{{ "name": "kreate", "version": "{s}", "packages": {{ "": {{ "version": "{s}" }},
                \\  "other": {{ "version": "9.9.9" }} }} }}
            , .{ version, version }) else try bench.format(
                ".{{ .name = .kreate, .version = \"{s}\" }}",
                .{version},
            ));
        }
        try bench.write("fizzy-kreate/build.zig.zon", try bench.format(
            \\.{{ .version = "{s}", .dependencies = .{{ .fizzy = .{{
            \\    .url = "https://example.org/sdk-v{s}/fizzy-sdk-v{s}.tar.gz",
            \\}}, .kreate = .{{ .path = "../kreate" }} }} }}
        , .{ version, sdk, sdk }));
        try bench.write("fizzy-kreate/plugin.zig.zon", try bench.format(
            \\.{{ .id = "kreate", .name = "kreate", .version = "{s}", .min_sdk_version = "{s}",
            \\    .description = "Write \"stories\".", .tags = .{{ "games" }} }}
        , .{ version, sdk }));
        try bench.write("kreate-app/build.zig.zon", try bench.format(
            \\.{{ .version = "{s}", .dependencies = .{{ .fizzy = .{{
            \\    .url = "git+https://example.org/fizzy?ref=sdk-v{s}#644f84c",
            \\}} }} }}
        , .{ version, sdk }));
    }

    /// What the workflows would have built of a version.
    pub fn write_parts(bench: *Bench, version: []const u8) !void {
        for (plugin.systems) |system| {
            try bench.write_library(system, system);
            try bench.write_built(system, version, "0xb2a8");
        }
        for (app.systems) |system| {
            const channel = system.channel;
            try bench.write(try bench.format("in/kreate-app-{s}/Kreate{s}", .{
                channel, system.extension,
            }), "an installer");
            const package = try bench.format("kreate-{s}-{s}-full.nupkg", .{ version, channel });
            try bench.write(
                try bench.format("in/kreate-app-{s}/{s}", .{ channel, package }),
                channel,
            );
            try bench.write(
                try bench.format("in/kreate-app-{s}/releases.{s}.json", .{ channel, channel }),
                try bench.format("{{\"Assets\":[{{\"FileName\":\"{s}\"}}]}}", .{package}),
            );
        }
        try bench.write("in/kreate.vsix/kreate.vsix", "PK\x03\x04 the extension");
        var addon: []const u8 = "PK\x03\x04";
        for (gather.addon_libraries) |library| {
            addon = try bench.format("{s} addons/kreate/bin/{s}", .{ addon, library });
        }
        try bench.write("in/godot-kreate.zip/godot-kreate.zip", addon);
    }

    /// The library for `system`, which says that it is for `named`.
    pub fn write_library(bench: *Bench, system: plugin.System, named: plugin.System) !void {
        const path = try bench.format("in/fizzy-kreate-{s}/kreate.{s}", .{
            system.name, system.extension,
        });
        try bench.write(path, &header_of(named));
    }

    pub fn write_built(
        bench: *Bench,
        system: plugin.System,
        version: []const u8,
        fingerprint: []const u8,
    ) !void {
        const path = try bench.format("in/fizzy-kreate-{s}/sdk-meta.json", .{system.name});
        try bench.write(path, try bench.format(
            \\{{ "id": "kreate", "version": "{s}", "abi_fingerprint": "{s}",
            \\   "fizzy_sdk_version": "0.2.32", "min_sdk_version": "0.2.32" }}
        , .{ version, fingerprint }));
    }

    pub fn format(bench: *Bench, comptime text: []const u8, arguments: anytype) ![]const u8 {
        return std.fmt.allocPrint(bench.arena.allocator(), text, arguments);
    }

    pub fn write(bench: *Bench, path: []const u8, bytes: []const u8) !void {
        if (std.fs.path.dirname(path)) |parent| {
            try bench.folder.dir.createDirPath(testing.io, parent);
        }
        try bench.folder.dir.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }

    pub fn read(bench: *Bench, path: []const u8) ![]const u8 {
        const arena = bench.arena.allocator();
        return bench.folder.dir.readFileAlloc(testing.io, path, arena, .limited(1 << 20));
    }

    /// What the tool answers, or why it refuses.
    pub fn expect(bench: *Bench, words: []const [:0]const u8, expected: []const u8) !void {
        try testing.expectEqualStrings(expected, try bench.answer_to(words));
    }

    pub fn answer_to(bench: *Bench, words: []const [:0]const u8) ![]const u8 {
        const arena = bench.arena.allocator();
        var run: Run = .{ .arena = arena, .io = testing.io };
        const all = try std.mem.concat(arena, [:0]const u8, &.{ &.{"."}, words });
        return command(&run, bench.folder.dir, all) catch |failure| switch (failure) {
            error.Refused => bench.format("error: {s}", .{run.problem}),
            else => failure,
        };
    }

    pub fn manifest(bench: *Bench, path: []const u8) !plugin.Manifest {
        const arena = bench.arena.allocator();
        const text = try bench.read(path);
        return std.json.parseFromSliceLeaky(plugin.Manifest, arena, text, .{});
    }
};

fn header_of(system: plugin.System) [4096]u8 {
    var bytes: [4096]u8 = @splat(0);
    switch (system.format) {
        .elf => {
            bytes[0..4].* = "\x7fELF".*;
            std.mem.writeInt(u16, bytes[18..20], @intCast(system.machine), .little);
        },
        .mach_o => {
            bytes[0..4].* = "\xcf\xfa\xed\xfe".*;
            std.mem.writeInt(u32, bytes[4..8], system.machine, .little);
        },
        .pe => {
            bytes[0..2].* = "MZ".*;
            std.mem.writeInt(u32, bytes[0x3c..0x40], 0x80, .little);
            bytes[0x80..0x84].* = "PE\x00\x00".*;
            std.mem.writeInt(u16, bytes[0x84..0x86], @intCast(system.machine), .little);
        },
    }
    return bytes;
}
