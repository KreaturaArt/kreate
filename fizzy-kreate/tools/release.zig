//! What a release of the plugin needs beside its six libraries. The release workflow runs it from
//! fizzy-kreate/, and so can anyone; it fetches and sends nothing. DEVELOPMENT.md has the steps.
//!
//!     zig run tools/release.zig -- check [TAG]
//!     zig run tools/release.zig -- gather LIBRARIES RELEASE REPOSITORY DAY [MANIFEST]
//!
//! `check` says what the tag can't be released for. Without a tag it says what is still to do,
//! and fails at nothing but a wrong pin.
//!
//! `gather` takes the folder LIBRARIES, which has one for each system (`linux-x86_64/`) with the
//! library and its `sdk-meta.json`, and writes the folder RELEASE: the libraries under the names
//! they are downloaded by, `checksums.txt`, `notes.md` and `manifest.json`. fizzy's store reads
//! the last. It has every release there was, from the MANIFEST that is out now.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Io = std.Io;

const tag_start = "fizzy/v";
const file_bytes_max = 256 * 1024 * 1024;
const releases_max = 4096;

/// plugin.zig.zon, of which fizzy takes the rest.
const Plugin = struct {
    id: []const u8,
    name: []const u8,
    version: []const u8,
    min_sdk_version: []const u8,
    description: []const u8 = "",
    tags: []const []const u8 = &.{},
    author: []const u8 = "",
    author_url: []const u8 = "",
};

/// What build.zig.zon has to say here: which SDK the plugin is built with.
const Package = struct {
    dependencies: struct { fizzy: struct { url: []const u8 } },
};

/// What a build writes as sdk-meta.json.
const Built = struct {
    id: []const u8,
    version: []const u8,
    abi_fingerprint: []const u8,
    fizzy_sdk_version: []const u8,
    min_sdk_version: []const u8,
};

pub const Download = struct { url: []const u8, sha256: []const u8 };

pub const Release = struct {
    version: []const u8,
    min_sdk_version: []const u8,
    abi_fingerprint: []const u8,
    fizzy_sdk_version: []const u8,
    published: []const u8,
    downloads: std.json.ArrayHashMap(Download),
};

/// What fizzy's store reads, as fizzy's docs/PLUGINS.md §6.3 has it.
pub const Manifest = struct {
    id: []const u8,
    name: []const u8,
    description: []const u8,
    tags: []const []const u8,
    author: []const u8,
    author_url: []const u8,
    releases: []const Release,
};

const Format = enum { elf, mach_o, pe };

pub const System = struct {
    /// fizzy's word for it.
    name: []const u8,
    extension: []const u8,
    format: Format,
    /// The processor, as the library's own header has it.
    machine: u32,
};

pub const systems = [_]System{
    .{ .name = "linux-aarch64", .extension = "so", .format = .elf, .machine = 183 },
    .{ .name = "linux-x86_64", .extension = "so", .format = .elf, .machine = 62 },
    .{ .name = "macos-aarch64", .extension = "dylib", .format = .mach_o, .machine = 0x0100_000c },
    .{ .name = "macos-x86_64", .extension = "dylib", .format = .mach_o, .machine = 0x0100_0007 },
    .{ .name = "windows-aarch64", .extension = "dll", .format = .pe, .machine = 0xaa64 },
    .{ .name = "windows-x86_64", .extension = "dll", .format = .pe, .machine = 0x8664 },
};

/// Everything one run needs. Its memory is the process's arena, which nothing gives back.
pub const Run = struct {
    arena: Allocator,
    io: Io,
    /// Why it ended with `error.Refused`.
    problem: []const u8 = "",

    fn refuse(run: *Run, comptime format: []const u8, arguments: anytype) error{
        Refused,
        OutOfMemory,
    } {
        assert(run.problem.len == 0);
        run.problem = try std.fmt.allocPrint(run.arena, format, arguments);
        return error.Refused;
    }

    fn read(run: *Run, folder: Io.Dir, path: []const u8) ![:0]const u8 {
        return folder.readFileAllocOptions(
            run.io,
            path,
            run.arena,
            .limited(file_bytes_max),
            .of(u8),
            0,
        ) catch |failure| run.refuse("can't read {s}: {t}", .{ path, failure });
    }

    fn write(run: *Run, folder: Io.Dir, path: []const u8, bytes: []const u8) !void {
        folder.writeFile(run.io, .{ .sub_path = path, .data = bytes }) catch |failure| {
            return run.refuse("can't write {s}: {t}", .{ path, failure });
        };
    }
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var run: Run = .{ .arena = arena, .io = init.io };
    const folder = Io.Dir.cwd();
    const words = arguments[1..];
    const done = command(&run, folder, words) catch |failure| switch (failure) {
        error.Refused => {
            std.debug.print("error: {s}\n", .{run.problem});
            return 1;
        },
        else => return failure,
    };
    if (done) |text| std.debug.print("{s}\n", .{text});
    return 0;
}

/// Gives what to say of it.
pub fn command(run: *Run, folder: Io.Dir, words: []const [:0]const u8) !?[]const u8 {
    if (words.len >= 1 and words.len <= 2 and std.mem.eql(u8, words[0], "check")) {
        return try check(run, folder, if (words.len == 2) words[1] else null);
    }
    if (words.len >= 5 and words.len <= 6 and std.mem.eql(u8, words[0], "gather")) {
        return try gather(run, folder, .{
            .libraries_path = words[1],
            .release_path = words[2],
            .repository = words[3],
            .day = words[4],
            .manifest_path = if (words.len == 6) words[5] else null,
        });
    }
    return run.refuse("say `check [TAG]`, or " ++
        "`gather LIBRARIES RELEASE REPOSITORY DAY [MANIFEST]`", .{});
}

fn check(run: *Run, folder: Io.Dir, tag: ?[]const u8) ![]const u8 {
    const plugin = try read_plugin(run, folder);
    const package = try read_zon(Package, run, folder, "build.zig.zon");
    const sdk = sdk_of(package.dependencies.fizzy.url) orelse {
        return run.refuse("build.zig.zon takes fizzy from '{s}', which is no release of its SDK", .{
            package.dependencies.fizzy.url,
        });
    };
    if (!std.mem.eql(u8, sdk, plugin.min_sdk_version)) {
        return run.refuse("plugin.zig.zon has min_sdk_version {s}, but build.zig.zon has {s}", .{
            plugin.min_sdk_version, sdk,
        });
    }
    const changes = try run.read(folder, "CHANGELOG.md");
    const problem = try tag_problem(run.arena, tag, plugin.version, changes);
    if (problem) |reason| {
        if (tag != null) return run.refuse("{s}", .{reason});
        return std.fmt.allocPrint(run.arena, "{s} can't be released yet: {s}", .{
            plugin.version, reason,
        });
    }
    return std.fmt.allocPrint(run.arena, "{s} can be released", .{plugin.version});
}

fn read_plugin(run: *Run, folder: Io.Dir) !Plugin {
    const plugin = try read_zon(Plugin, run, folder, "plugin.zig.zon");
    _ = std.SemanticVersion.parse(plugin.version) catch {
        return run.refuse("plugin.zig.zon has the version '{s}', not one as 1.2.3", .{
            plugin.version,
        });
    };
    return plugin;
}

fn read_zon(comptime T: type, run: *Run, folder: Io.Dir, path: []const u8) !T {
    const source = try run.read(folder, path);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(T, .{
        .gpa = run.arena,
        .arena = run.arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    }) catch |failure| run.refuse("{s} isn't as it should be: {t}", .{ path, failure });
}

/// The version in `https://…/sdk-v0.2.32/fizzy-sdk-v0.2.32.tar.gz`.
fn sdk_of(url: []const u8) ?[]const u8 {
    const name = std.fs.path.basenamePosix(url);
    const version = std.mem.cutPrefix(u8, name, "fizzy-sdk-v") orelse return null;
    return std.mem.cutSuffix(u8, version, ".tar.gz");
}

/// Why `tag` can't release `version` with this changelog, or null if it can. Without a tag: what
/// is missing for the right one.
fn tag_problem(
    arena: Allocator,
    tag: ?[]const u8,
    version: []const u8,
    changes: []const u8,
) !?[]const u8 {
    if (tag) |name| {
        const named = std.mem.cutPrefix(u8, name, tag_start) orelse "";
        if (!std.mem.eql(u8, named, version)) {
            return try std.fmt.allocPrint(
                arena,
                "the tag is '{s}', but plugin.zig.zon has version {s}, whose tag is '{s}{s}'",
                .{ name, version, tag_start, version },
            );
        }
    }
    const section = section_of(changes, version) orelse {
        return try std.fmt.allocPrint(arena, "CHANGELOG.md has no '## {s} (YYYY-MM-DD)'", .{
            version,
        });
    };
    const day = std.mem.trim(u8, section.heading["## ".len + version.len ..], " ()");
    if (!is_day(day)) {
        return try std.fmt.allocPrint(
            arena,
            "CHANGELOG.md has '{s}', without the day of the release as (YYYY-MM-DD)",
            .{section.heading},
        );
    }
    return null;
}

const Section = struct { heading: []const u8, text: []const u8 };

/// What the changelog says of a version: its heading, and the text below up to the next one.
fn section_of(changes: []const u8, version: []const u8) ?Section {
    assert(version.len > 0);
    var from: u64 = 0;
    while (std.mem.indexOfPos(u8, changes, from, "\n## ")) |line_end| {
        const start = line_end + 1;
        const heading_end = std.mem.indexOfScalarPos(u8, changes, start, '\n') orelse changes.len;
        const heading = changes[start..heading_end];
        const rest = heading["## ".len..];
        if (std.mem.startsWith(u8, rest, version) and
            std.mem.startsWith(u8, rest[version.len..], " "))
        {
            const end = std.mem.indexOfPos(u8, changes, heading_end, "\n## ") orelse changes.len;
            return .{ .heading = heading, .text = changes[heading_end..end] };
        }
        from = heading_end;
    }
    return null;
}

fn is_day(text: []const u8) bool {
    if (text.len != "YYYY-MM-DD".len) return false;
    for (text, "dddd-dd-dd") |character, expected| {
        const fits = if (expected == 'd') std.ascii.isDigit(character) else character == '-';
        if (!fits) return false;
    }
    return true;
}

const Gathering = struct {
    libraries_path: []const u8,
    release_path: []const u8,
    /// `OWNER/NAME` on GitHub, whose release has the files.
    repository: []const u8,
    day: []const u8,
    manifest_path: ?[]const u8,
};

fn gather(run: *Run, folder: Io.Dir, gathering: Gathering) ![]const u8 {
    if (!is_day(gathering.day)) return run.refuse("'{s}' is no day", .{gathering.day});
    const plugin = try read_plugin(run, folder);
    const changes = try run.read(folder, "CHANGELOG.md");
    const before: []const Release = if (gathering.manifest_path) |path|
        try releases_before(run, plugin.id, try run.read(folder, path))
    else
        &.{};

    const libraries = folder.openDir(run.io, gathering.libraries_path, .{}) catch |failure| {
        return run.refuse("can't open {s}: {t}", .{ gathering.libraries_path, failure });
    };
    const release_path = gathering.release_path;
    const release_folder = folder.createDirPathOpen(run.io, release_path, .{}) catch |failure| {
        return run.refuse("can't make {s}: {t}", .{ release_path, failure });
    };
    const release = try collect(run, libraries, release_folder, plugin, gathering);
    const notes = if (section_of(changes, plugin.version)) |section| section.text else "";
    try run.write(release_folder, "notes.md", std.mem.trim(u8, notes, "\n"));
    try run.write(release_folder, "manifest.json", try manifest_text(run, plugin, before, release));
    return std.fmt.allocPrint(
        run.arena,
        "{s} {s} for fizzy's SDK {s} ({s}), after {d} earlier releases",
        .{
            plugin.id,               plugin.version, release.fizzy_sdk_version,
            release.abi_fingerprint, before.len,
        },
    );
}

/// The releases that are out, oldest first.
fn releases_before(run: *Run, id: []const u8, text: []const u8) ![]const Release {
    const manifest = std.json.parseFromSliceLeaky(Manifest, run.arena, text, .{}) catch |failure| {
        return run.refuse("the manifest that is out isn't as it should be: {t}", .{failure});
    };
    if (!std.mem.eql(u8, manifest.id, id)) {
        return run.refuse("the manifest that is out is of '{s}', not of '{s}'", .{
            manifest.id, id,
        });
    }
    if (manifest.releases.len > releases_max) return run.refuse("too many releases", .{});
    return manifest.releases;
}

/// Copies the libraries to where the release takes them from, with their checksums.
fn collect(
    run: *Run,
    libraries: Io.Dir,
    release_folder: Io.Dir,
    plugin: Plugin,
    gathering: Gathering,
) !Release {
    var downloads: std.json.ArrayHashMap(Download) = .{};
    var checksums: std.ArrayList(u8) = .empty;
    var first: ?Built = null;
    for (systems) |system| {
        const built = try read_built(run, libraries, system, plugin);
        if (first) |one| {
            if (!same_fields(Built, one, built)) {
                return run.refuse("{s} was built with another SDK than {s}", .{
                    system.name, systems[0].name,
                });
            }
        } else first = built;

        const library = try run.read(libraries, try std.fmt.allocPrint(run.arena, "{s}/{s}.{s}", .{
            system.name, plugin.id, system.extension,
        }));
        if (!is_library_of(system, library)) {
            return run.refuse("the library for {s} is for another system", .{system.name});
        }
        const name = try std.fmt.allocPrint(run.arena, "{s}-{s}.{s}", .{
            plugin.id, system.name, system.extension,
        });
        try run.write(release_folder, name, library);
        var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(library, &digest, .{});
        const sha256 = try std.fmt.allocPrint(run.arena, "{x}", .{&digest});
        try checksums.print(run.arena, "{s}  {s}\n", .{ sha256, name });
        try downloads.map.put(run.arena, system.name, .{
            .url = try std.fmt.allocPrint(
                run.arena,
                "https://github.com/{s}/releases/download/{s}{s}/{s}",
                .{ gathering.repository, tag_start, plugin.version, name },
            ),
            .sha256 = sha256,
        });
    }
    try run.write(release_folder, "checksums.txt", checksums.items);
    assert(downloads.map.count() == systems.len);
    return .{
        .version = plugin.version,
        .min_sdk_version = plugin.min_sdk_version,
        .abi_fingerprint = first.?.abi_fingerprint,
        .fizzy_sdk_version = first.?.fizzy_sdk_version,
        .published = gathering.day,
        .downloads = downloads,
    };
}

fn read_built(run: *Run, libraries: Io.Dir, system: System, plugin: Plugin) !Built {
    const path = try std.fmt.allocPrint(run.arena, "{s}/sdk-meta.json", .{system.name});
    const text = try run.read(libraries, path);
    const built = std.json.parseFromSliceLeaky(Built, run.arena, text, .{
        .ignore_unknown_fields = true,
    }) catch |failure| return run.refuse("{s} isn't as it should be: {t}", .{ path, failure });
    if (!std.mem.eql(u8, built.id, plugin.id) or
        !std.mem.eql(u8, built.version, plugin.version) or
        !std.mem.eql(u8, built.min_sdk_version, plugin.min_sdk_version))
    {
        return run.refuse("{s} is of another plugin, or another version of it", .{path});
    }
    return built;
}

/// Of a struct of texts.
fn same_fields(comptime T: type, one: T, other: T) bool {
    inline for (comptime std.meta.fieldNames(T)) |name| {
        if (!std.mem.eql(u8, @field(one, name), @field(other, name))) return false;
    }
    return true;
}

/// Whether the library's header says that it is for this system and processor.
fn is_library_of(system: System, library: []const u8) bool {
    if (library.len < 4096) return false;
    switch (system.format) {
        .elf => {
            if (!std.mem.startsWith(u8, library, "\x7fELF")) return false;
            return std.mem.readInt(u16, library[18..20], .little) == system.machine;
        },
        .mach_o => {
            if (!std.mem.startsWith(u8, library, "\xcf\xfa\xed\xfe")) return false;
            return std.mem.readInt(u32, library[4..8], .little) == system.machine;
        },
        .pe => {
            if (!std.mem.startsWith(u8, library, "MZ")) return false;
            const header: u64 = std.mem.readInt(u32, library[0x3c..0x40], .little);
            if (header + 6 > library.len) return false;
            if (!std.mem.startsWith(u8, library[header..], "PE\x00\x00")) return false;
            return std.mem.readInt(u16, library[header + 4 ..][0..2], .little) == system.machine;
        },
    }
}

fn manifest_text(
    run: *Run,
    plugin: Plugin,
    before: []const Release,
    release: Release,
) ![]const u8 {
    const text = try std.json.Stringify.valueAlloc(run.arena, Manifest{
        .id = plugin.id,
        .name = plugin.name,
        .description = plugin.description,
        .tags = plugin.tags,
        .author = plugin.author,
        .author_url = plugin.author_url,
        .releases = try releases_with(run, before, release),
    }, .{ .whitespace = .indent_2 });
    return std.fmt.allocPrint(run.arena, "{s}\n", .{text});
}

/// One that is out stays as it is, if its files are the same: a workflow that is run again
/// changes nothing.
fn releases_with(run: *Run, before: []const Release, release: Release) ![]const Release {
    assert(before.len <= releases_max);
    for (before) |earlier| {
        if (!std.mem.eql(u8, earlier.version, release.version)) continue;
        if (same_downloads(earlier, release)) return before;
        return run.refuse("{s} is out with other files: a fix is a new version", .{
            release.version,
        });
    }
    return std.mem.concat(run.arena, Release, &.{ before, &.{release} });
}

fn same_downloads(one: Release, other: Release) bool {
    if (one.downloads.map.count() != other.downloads.map.count()) return false;
    for (one.downloads.map.keys(), one.downloads.map.values()) |name, download| {
        const same = other.downloads.map.get(name) orelse return false;
        if (!same_fields(Download, download, same)) return false;
    }
    return true;
}

test {
    _ = @import("release_test.zig");
}
