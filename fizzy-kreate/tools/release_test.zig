const std = @import("std");
const testing = std.testing;
const release = @import("release.zig");

/// A plugin's folder in a temporary one, with libraries for all systems that are only headers.
const Bench = struct {
    arena: std.heap.ArenaAllocator,
    folder: testing.TmpDir,

    fn init(bench: *Bench) !void {
        bench.* = .{ .arena = .init(testing.allocator), .folder = testing.tmpDir(.{}) };
        try bench.write("build.zig.zon",
            \\.{
            \\    .name = .fizzy_kreate,
            \\    .dependencies = .{
            \\        .fizzy = .{
            \\            .url = "https://example.org/sdk-v0.2.32/fizzy-sdk-v0.2.32.tar.gz",
            \\            .hash = "fizzy-0.2.32",
            \\        },
            \\        .kreate = .{ .path = "../kreate" },
            \\    },
            \\}
        );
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
        try bench.pin("0.1.0");
        for (release.systems) |system| {
            try bench.write(try bench.format("in/{s}/kreate.{s}", .{
                system.name, system.extension,
            }), &header_of(system));
        }
    }

    fn deinit(bench: *Bench) void {
        bench.folder.cleanup();
        bench.arena.deinit();
    }

    /// The plugin's version, and what the builds say of it.
    fn pin(bench: *Bench, version: []const u8) !void {
        try bench.write("plugin.zig.zon", try bench.format(
            \\.{{
            \\    .id = "kreate",
            \\    .name = "kreate",
            \\    .version = "{s}",
            \\    .min_sdk_version = "0.2.32",
            \\    .description = "Write \"stories\".",
            \\    .tags = .{{ "games" }},
            \\}}
        , .{version}));
        for (release.systems) |system| try bench.build(system.name, version, "0xb2a8");
    }

    fn build(
        bench: *Bench,
        system: []const u8,
        version: []const u8,
        fingerprint: []const u8,
    ) !void {
        const path = try bench.format("in/{s}/sdk-meta.json", .{system});
        try bench.write(path, try bench.format(
            \\{{ "id": "kreate", "version": "{s}", "abi_fingerprint": "{s}",
            \\   "fizzy_sdk_version": "0.2.32", "min_sdk_version": "0.2.32" }}
        , .{ version, fingerprint }));
    }

    fn format(bench: *Bench, comptime text: []const u8, arguments: anytype) ![]const u8 {
        return std.fmt.allocPrint(bench.arena.allocator(), text, arguments);
    }

    fn write(bench: *Bench, path: []const u8, bytes: []const u8) !void {
        if (std.fs.path.dirname(path)) |parent| {
            try bench.folder.dir.createDirPath(testing.io, parent);
        }
        try bench.folder.dir.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }

    fn read(bench: *Bench, path: []const u8) ![]const u8 {
        const arena = bench.arena.allocator();
        return bench.folder.dir.readFileAlloc(testing.io, path, arena, .limited(1 << 20));
    }

    /// What the tool answers, or why it refuses.
    fn expect(bench: *Bench, words: []const [:0]const u8, expected: []const u8) !void {
        var run: release.Run = .{ .arena = bench.arena.allocator(), .io = testing.io };
        const folder = bench.folder.dir;
        const answer = release.command(&run, folder, words) catch |failure| switch (failure) {
            error.Refused => try bench.format("error: {s}", .{run.problem}),
            else => return failure,
        };
        try testing.expectEqualStrings(expected, answer orelse "");
    }

    fn manifest(bench: *Bench, path: []const u8) !release.Manifest {
        return std.json.parseFromSliceLeaky(
            release.Manifest,
            bench.arena.allocator(),
            try bench.read(path),
            .{},
        );
    }
};

fn header_of(system: release.System) [4096]u8 {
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

test "a tag is checked against the version, its changes and the SDK" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try bench.expect(&.{ "check", "fizzy/v0.1.0" }, "0.1.0 can be released");
    try bench.expect(&.{"check"}, "0.1.0 can be released");
    try bench.expect(&.{ "check", "fizzy/v0.2.0" }, "error: the tag is 'fizzy/v0.2.0', " ++
        "but plugin.zig.zon has version 0.1.0, whose tag is 'fizzy/v0.1.0'");
    try bench.expect(&.{ "check", "v0.1.0" }, "error: the tag is 'v0.1.0', " ++
        "but plugin.zig.zon has version 0.1.0, whose tag is 'fizzy/v0.1.0'");

    try bench.pin("0.2.0");
    const undated = "CHANGELOG.md has '## 0.2.0 (not released yet)', " ++
        "without the day of the release as (YYYY-MM-DD)";
    try bench.expect(&.{ "check", "fizzy/v0.2.0" }, "error: " ++ undated);
    try bench.expect(&.{"check"}, "0.2.0 can't be released yet: " ++ undated);
    try bench.pin("0.2.1");
    try bench.expect(
        &.{"check"},
        "0.2.1 can't be released yet: CHANGELOG.md has no '## 0.2.1 (YYYY-MM-DD)'",
    );

    try bench.write("plugin.zig.zon",
        \\.{ .id = "kreate", .name = "kreate", .version = "0.1.0", .min_sdk_version = "0.2.31" }
    );
    try bench.expect(&.{"check"}, "error: plugin.zig.zon has min_sdk_version 0.2.31, " ++
        "but build.zig.zon has 0.2.32");
}

test "a release has each library, its checksum, and a manifest with every release before" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const said = "for fizzy's SDK 0.2.32 (0xb2a8), after";
    try bench.expect(
        &.{ "gather", "in", "first", "o/r", "2027-01-31" },
        "kreate 0.1.0 " ++ said ++ " 0 earlier releases",
    );
    try testing.expectEqualStrings("- All of it.", try bench.read("first/notes.md"));
    const library = try bench.read("first/kreate-macos-aarch64.dylib");
    try testing.expectEqualStrings("\xcf\xfa\xed\xfe", library[0..4]);

    const first = try bench.manifest("first/manifest.json");
    try testing.expectEqualStrings("Write \"stories\".", first.description);
    const download = first.releases[0].downloads.map.get("windows-x86_64").?;
    try testing.expectEqualStrings(
        "https://github.com/o/r/releases/download/fizzy/v0.1.0/kreate-windows-x86_64.dll",
        download.url,
    );
    const line = try bench.format("{s}  kreate-windows-x86_64.dll\n", .{download.sha256});
    const checksums = try bench.read("first/checksums.txt");
    try testing.expect(std.mem.endsWith(u8, checksums, line));
    try testing.expectEqual(release.systems.len, std.mem.count(u8, checksums, "\n"));

    // Once more, on another day: the release that is out stays.
    try bench.expect(
        &.{ "gather", "in", "again", "o/r", "2027-02-01", "first/manifest.json" },
        "kreate 0.1.0 " ++ said ++ " 1 earlier releases",
    );
    try testing.expectEqualStrings(
        try bench.read("first/manifest.json"),
        try bench.read("again/manifest.json"),
    );

    try bench.pin("0.2.0");
    try bench.expect(
        &.{ "gather", "in", "second", "o/r", "2027-02-02", "first/manifest.json" },
        "kreate 0.2.0 " ++ said ++ " 1 earlier releases",
    );
    const second = try bench.manifest("second/manifest.json");
    try testing.expectEqual(2, second.releases.len);
    try testing.expectEqualStrings("0.1.0", second.releases[0].version);
    try testing.expectEqualStrings("2027-02-02", second.releases[1].published);
}

test "a release refuses files that don't belong to it" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const words = [_][:0]const u8{ "gather", "in", "out", "o/r", "2027-01-31" };
    try bench.build("macos-x86_64", "0.1.0", "0xffff");
    try bench.expect(
        &words,
        "error: macos-x86_64 was built with another SDK than linux-aarch64",
    );
    try bench.build("macos-x86_64", "0.0.9", "0xb2a8");
    try bench.expect(&words, "error: macos-x86_64/sdk-meta.json is of another plugin, " ++
        "or another version of it");
    try bench.build("macos-x86_64", "0.1.0", "0xb2a8");

    const wrong = header_of(release.systems[2]);
    try bench.write("in/macos-x86_64/kreate.dylib", &wrong);
    try bench.expect(&words, "error: the library for macos-x86_64 is for another system");
    try bench.write("in/macos-x86_64/kreate.dylib", &header_of(release.systems[3]));
    try bench.expect(&words, "kreate 0.1.0 for fizzy's SDK 0.2.32 (0xb2a8), " ++
        "after 0 earlier releases");

    // The same version with another library: who has the first would be told it is broken.
    var other = header_of(release.systems[3]);
    other[4095] = 1;
    try bench.write("in/macos-x86_64/kreate.dylib", &other);
    try bench.expect(
        &(words ++ .{"out/manifest.json"}),
        "error: 0.1.0 is out with other files: a fix is a new version",
    );
    try bench.write("empty.json", "{}");
    try bench.expect(
        &(words ++ .{"empty.json"}),
        "error: the manifest that is out isn't as it should be: MissingField",
    );
}

test "fizzy's store takes the plugin's icon from the repository's root" {
    const arena = testing.allocator;
    const cwd = std.Io.Dir.cwd();
    const own = try cwd.readFileAlloc(testing.io, "ICON.png", arena, .limited(1 << 20));
    defer arena.free(own);
    const shown = try cwd.readFileAlloc(testing.io, "../ICON.png", arena, .limited(1 << 20));
    defer arena.free(shown);
    try testing.expectEqualSlices(u8, own, shown);
}

test "the plugin's own files are as a release needs them" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var run: release.Run = .{ .arena = arena.allocator(), .io = testing.io };
    // Whether it has a day yet doesn't matter here, but a wrong pin does.
    const answer = try release.command(&run, std.Io.Dir.cwd(), &.{"check"});
    try testing.expect(std.mem.indexOf(u8, answer.?, "released") != null);
}
