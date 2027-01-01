const std = @import("std");
const testing = std.testing;
const Bench = @import("bench.zig").Bench;
const gather = @import("gather.zig");
const plugin = @import("plugin.zig");

const words = [_][:0]const u8{ "gather", "in", "out", "o/r", "2027-01-31" };

test "a release has every part under its public name, with its checksum" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try bench.write_parts("0.1.0");
    try bench.expect(&words, "0.1.0 has 27 files");
    for ([_][]const u8{
        "kreate_windows_x86_64.exe",    "kreate_macos_arm64.pkg",
        "kreate_linux_x86_64.AppImage", "kreate-0.1.0-arm64-windows-full.nupkg",
        "releases.x86-64-macos.json",   "vscode-kreate.vsix",
        "godot-kreate.zip",             "fizzy-kreate-linux-aarch64.so",
        "fizzy-manifest.json",
    }) |name| _ = try bench.read(try bench.format("out/{s}", .{name}));
    const checksums = try bench.read("out/checksums.txt");
    try testing.expectEqual(27, std.mem.count(u8, checksums, "\n"));
    try testing.expectEqualStrings("  ", checksums[64..66]);

    const notes = try bench.read("out/notes.md");
    try testing.expect(std.mem.startsWith(u8, notes, "- All of it.\n\n## Which file\n"));
    // Each name that the notes have is one of a file, or the beginning of several.
    var names = std.mem.splitScalar(u8, notes, '`');
    _ = names.next();
    for (0..64) |_| {
        const name = names.next() orelse break;
        _ = names.next();
        if (std.mem.endsWith(u8, name, "…") or name[0] == '.') continue;
        if (std.mem.eql(u8, name, "checksums.txt")) continue;
        try testing.expect(std.mem.indexOf(u8, checksums, name) != null);
    }
}

test "fizzy's store learns of each library, and keeps every release before" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try bench.write_parts("0.1.0");
    try bench.expect(&words, "0.1.0 has 27 files");
    const first = try bench.manifest("out/fizzy-manifest.json");
    try testing.expectEqualStrings("Write \"stories\".", first.description);
    const download = first.releases[0].downloads.map.get("windows-x86_64").?;
    try testing.expectEqualStrings(
        "https://github.com/o/r/releases/download/v0.1.0/fizzy-kreate-windows-x86_64.dll",
        download.url,
    );
    const line = try bench.format("{s}  fizzy-kreate-windows-x86_64.dll\n", .{download.sha256});
    const checksums = try bench.read("out/checksums.txt");
    try testing.expect(std.mem.indexOf(u8, checksums, line) != null);

    // Once more, on another day: the release that is out stays.
    try bench.expect(
        &.{ "gather", "in", "again", "o/r", "2027-02-01", "out/fizzy-manifest.json" },
        "0.1.0 has 27 files",
    );
    try testing.expectEqualStrings(
        try bench.read("out/fizzy-manifest.json"),
        try bench.read("again/fizzy-manifest.json"),
    );

    try bench.write_manifests("0.2.0", "0.2.32");
    try bench.write_parts("0.2.0");
    try bench.expect(
        &.{ "gather", "in", "second", "o/r", "2027-02-02", "out/fizzy-manifest.json" },
        "0.2.0 has 27 files",
    );
    const second = try bench.manifest("second/fizzy-manifest.json");
    try testing.expectEqual(2, second.releases.len);
    try testing.expectEqualStrings("0.1.0", second.releases[0].version);
    try testing.expectEqualStrings("2027-02-02", second.releases[1].published);
}

test "a release refuses a library that doesn't belong to it" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try bench.write_parts("0.1.0");
    const system = plugin.systems[3];
    try bench.write_built(system, "0.1.0", "0xffff");
    try bench.expect(&words, "error: macos-x86_64 was built with another SDK than linux-aarch64");
    try bench.write_built(system, "0.0.9", "0xb2a8");
    try bench.expect(&words, "error: fizzy-kreate-macos-x86_64/sdk-meta.json is of another " ++
        "plugin, or another version of it");
    try bench.write_built(system, "0.1.0", "0xb2a8");
    try bench.write_library(system, plugin.systems[2]);
    try bench.expect(&words, "error: the library for macos-x86_64 is for another system");

    // The same version with another library: who has the first would be told it is broken.
    try bench.write_library(system, system);
    try bench.expect(&words, "0.1.0 has 27 files");
    const path = "in/fizzy-kreate-macos-x86_64/kreate.dylib";
    try bench.write(path, try bench.format("{s}!", .{try bench.read(path)}));
    try bench.expect(
        &(words ++ .{"out/fizzy-manifest.json"}),
        "error: 0.1.0 is out with other files: a fix is a new version",
    );
    try bench.write("empty.json", "{}");
    try bench.expect(
        &(words ++ .{"empty.json"}),
        "error: the manifest that is out isn't as it should be: MissingField",
    );
}

test "a release refuses an app or an addon that isn't whole" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    try bench.write_parts("0.1.0");
    try bench.write("in/kreate-app-arm64-macos/Other.pkg", "another installer");
    const answer = try bench.answer_to(&words);
    const expected = "error: kreate-app-arm64-macos has two installers, ";
    try testing.expectEqualStrings(expected, answer[0..expected.len]);
    try bench.folder.dir.deleteFile(testing.io, "in/kreate-app-arm64-macos/Other.pkg");
    try bench.folder.dir.deleteFile(testing.io, "in/kreate-app-arm64-macos/Kreate.pkg");
    try bench.expect(&words, "error: kreate-app-arm64-macos has no installer");
    try bench.write_parts("0.1.0");
    try bench.write("in/kreate-app-x86-64-linux/releases.x86-64-linux.json", "{}");
    try bench.expect(&words, "error: kreate-app-x86-64-linux/releases.x86-64-linux.json " ++
        "doesn't have kreate-0.1.0-x86-64-linux-full.nupkg");

    try bench.write_parts("0.1.0");
    const addon = "in/godot-kreate.zip/godot-kreate.zip";
    try bench.write(addon, "PK\x03\x04 addons/kreate/bin/" ++ gather.addon_libraries[0]);
    try bench.expect(
        &words,
        "error: godot-kreate.zip has no addons/kreate/bin/kreate.windows.x86_64.dll",
    );
    try bench.write(addon, "<html>");
    try bench.expect(&words, "error: godot-kreate.zip is no archive");
}

test "the addon's libraries are those that its .gdextension file names" {
    const file = try std.Io.Dir.cwd().readFileAlloc(
        testing.io,
        "../godot-kreate/addon/kreate.gdextension",
        testing.allocator,
        .limited(1 << 16),
    );
    defer testing.allocator.free(file);
    for (gather.addon_libraries) |library| {
        try testing.expect(std.mem.indexOf(u8, file, library) != null);
    }
    // Each is there for debug and for release.
    try testing.expectEqual(2 * gather.addon_libraries.len, std.mem.count(u8, file, "\"bin/"));
}
