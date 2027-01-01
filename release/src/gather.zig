//! Puts together what the workflows built for each part: the release's files under their public
//! names, `checksums.txt`, and `notes.md`, the text of its page.

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const app = @import("app.zig");
const changelog = @import("changelog.zig");
const Output = @import("output.zig").Output;
const plugin = @import("plugin.zig");
const Run = @import("run.zig").Run;
const versions = @import("versions.zig");

pub const Request = struct {
    /// A folder for each artifact of the workflow's.
    parts_path: []const u8,
    release_path: []const u8,
    repository: []const u8,
    day: []const u8,
    /// The manifest for fizzy's store that is out now. None only for the first release.
    manifest_path: ?[]const u8,
};

/// What the addon for Godot has in `addons/kreate/bin/`, as its .gdextension file names them.
pub const addon_libraries = [_][]const u8{
    "kreate.windows.arm64.dll",
    "kreate.windows.x86_64.dll",
    "libkreate.linux.arm64.so",
    "libkreate.linux.x86_64.so",
    "libkreate.macos.dylib",
};

const downloads = @embedFile("downloads.md");

pub fn gather(run: *Run, root: Io.Dir, request: Request) ![]const u8 {
    if (!changelog.is_day(request.day)) return run.refuse("'{s}' is no day", .{request.day});
    const version = try versions.current(run, root);
    const parts = root.openDir(run.io, request.parts_path, .{}) catch |failure| {
        return run.refuse("can't open {s}: {t}", .{ request.parts_path, failure });
    };
    const path = request.release_path;
    var output: Output = .{
        .run = run,
        .folder = root.createDirPathOpen(run.io, path, .{}) catch |failure| {
            return run.refuse("can't make {s}: {t}", .{ path, failure });
        },
        .repository = request.repository,
        .version = version,
        .day = request.day,
    };

    try app.gather(run, parts, &output);
    try output.add("vscode-kreate.vsix", try read_archive(run, parts, "kreate.vsix"));
    const addon = try read_archive(run, parts, "godot-kreate.zip");
    for (addon_libraries) |library| {
        const name = try run.print("addons/kreate/bin/{s}", .{library});
        if (std.mem.indexOf(u8, addon, name) != null) continue;
        return run.refuse("godot-kreate.zip has no {s}", .{name});
    }
    try output.add("godot-kreate.zip", addon);
    const before = if (request.manifest_path) |out| try run.read(root, out) else null;
    try plugin.gather(run, parts, root, &output, before);

    try run.write(output.folder, "checksums.txt", try output.checksums());
    try run.write(output.folder, "notes.md", try notes(run, root, version));
    assert(output.files.items.len > app.systems.len + plugin.systems.len);
    return run.print("{s} has {d} files", .{ version, output.files.items.len });
}

/// An artifact of one file has a folder of the same name.
fn read_archive(run: *Run, parts: Io.Dir, name: []const u8) ![]const u8 {
    const bytes = try run.read(parts, try run.print("{s}/{s}", .{ name, name }));
    if (std.mem.startsWith(u8, bytes, "PK\x03\x04")) return bytes;
    return run.refuse("{s} is no archive", .{name});
}

fn notes(run: *Run, root: Io.Dir, version: []const u8) ![]const u8 {
    const changes = try run.read(root, changelog.path);
    const text = if (changelog.section_of(changes, version)) |section| section.text else "";
    return run.print("{s}\n\n{s}", .{ std.mem.trim(u8, text, "\n"), downloads });
}
