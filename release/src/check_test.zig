const std = @import("std");
const testing = std.testing;
const Bench = @import("bench.zig").Bench;
const check = @import("check.zig").check;
const Run = @import("run.zig").Run;

test "a tag is checked against the version and its changes" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try bench.expect(&.{ "check", "v0.1.0" }, "0.1.0 can be released");
    try bench.expect(&.{"check"}, "0.1.0 can be released");
    for ([_][:0]const u8{ "v0.2.0", "0.1.0", "vscode/v0.1.0" }) |tag| {
        try bench.expect(&.{ "check", tag }, try bench.format(
            "error: the tag is '{s}', but the version is 0.1.0, whose tag is 'v0.1.0'",
            .{tag},
        ));
    }

    try bench.write_manifests("0.2.0", "0.2.32");
    const undated = "CHANGELOG.md has '## 0.2.0 (not released yet)', " ++
        "without the day of the release as (YYYY-MM-DD)";
    try bench.expect(&.{ "check", "v0.2.0" }, "error: " ++ undated);
    try bench.expect(&.{"check"}, "0.2.0 can't be released yet: " ++ undated);
    try bench.write_manifests("0.2.1", "0.2.32");
    try bench.expect(
        &.{"check"},
        "0.2.1 can't be released yet: CHANGELOG.md has no '## 0.2.1 (YYYY-MM-DD)'",
    );
}

test "every part has the one version, and gets a new one at once" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const lock = "editors/vscode/package-lock.json";
    try bench.expect(&.{ "version", "1.0.0" }, "everything has version 1.0.0");
    const changed = try bench.read(lock);
    try testing.expectEqual(2, std.mem.count(u8, changed, "\"1.0.0\""));
    try testing.expectEqual(1, std.mem.count(u8, changed, "\"9.9.9\""));
    const package = try bench.read("fizzy-kreate/plugin.zig.zon");
    try testing.expectEqual(1, std.mem.count(u8, package, ".version = \"1.0.0\""));
    try testing.expectEqual(1, std.mem.count(u8, package, ".min_sdk_version = \"0.2.32\""));

    try bench.write(lock,
        \\{ "version": "1.0.0", "packages": { "": { "version": "0.9.0" } } }
    );
    try bench.expect(
        &.{"check"},
        "error: build.zig.zon has version 1.0.0, but editors/vscode/package-lock.json has 0.9.0",
    );
    try bench.write(lock,
        \\{ "version": "1.0.0" }
    );
    try bench.expect(&.{"check"}, "error: editors/vscode/package-lock.json has no version");
    // Ziggy's build would stop at the tag of such a version.
    try bench.expect(
        &.{ "version", "1.0.0-rc.1" },
        "error: '1.0.0-rc.1' is no version as 1.2.3",
    );
}

test "the plugin and the app have to have the same fizzy" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const app = try bench.read("kreate-app/build.zig.zon");
    try bench.write_manifests("0.1.0", "0.2.33");
    try bench.expect(&.{"check"}, "0.1.0 can be released");
    try bench.write("kreate-app/build.zig.zon", app);
    try bench.expect(&.{"check"}, "error: the plugin is made for fizzy's SDK 0.2.33, but " ++
        "kreate-app/build.zig.zon has fizzy from " ++
        "'git+https://example.org/fizzy?ref=sdk-v0.2.32#644f84c'");
    try bench.write("fizzy-kreate/plugin.zig.zon",
        \\.{ .version = "0.1.0", .min_sdk_version = "0.2.31" }
    );
    try bench.expect(&.{"check"}, "error: fizzy-kreate/plugin.zig.zon has min_sdk_version " ++
        "0.2.31, but build.zig.zon has 0.2.33");
}

test "the repository is as a release needs it, but for the day" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var run: Run = .{ .arena = arena.allocator(), .io = testing.io };
    var root = try std.Io.Dir.cwd().openDir(testing.io, "..", .{});
    defer root.close(testing.io);
    const answer = check(&run, root, null) catch |failure| {
        std.debug.print("{s}\n", .{run.problem});
        return failure;
    };
    try testing.expect(std.mem.indexOf(u8, answer, "released") != null);
}

test "the plugin has the icon that fizzy's store shows, which is the repository's" {
    const cwd = std.Io.Dir.cwd();
    const shown = try cwd.readFileAlloc(
        testing.io,
        "../ICON.png",
        testing.allocator,
        .limited(1 << 20),
    );
    defer testing.allocator.free(shown);
    const own = try cwd.readFileAlloc(
        testing.io,
        "../fizzy-kreate/ICON.png",
        testing.allocator,
        .limited(1 << 20),
    );
    defer testing.allocator.free(own);
    try testing.expectEqualSlices(u8, shown, own);
}
