//! The plugin for fizzy in a release: a library for each system, and the manifest that fizzy's
//! plugin store reads, which has every release there was.

const std = @import("std");
const assert = std.debug.assert;
const Io = std.Io;
const Output = @import("output.zig").Output;
const Run = @import("run.zig").Run;

/// Under which name a release has it. The store has the address of the latest release's.
pub const manifest_name = "fizzy-manifest.json";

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

/// Takes the libraries from `parts`, which has a folder for each system, and gives `output` them
/// and the manifest. `before` is the manifest that is out now.
pub fn gather(run: *Run, parts: Io.Dir, root: Io.Dir, output: *Output, before: ?[]const u8) !void {
    const plugin = try run.read_zon(Plugin, root, "fizzy-kreate/plugin.zig.zon");
    assert(std.mem.eql(u8, plugin.version, output.version));
    const earlier: []const Release = if (before) |text|
        try releases_before(run, plugin.id, text)
    else
        &.{};
    const release = try collect(run, parts, output, plugin);
    try output.add(manifest_name, try manifest_text(run, plugin, earlier, release));
}

fn collect(run: *Run, parts: Io.Dir, output: *Output, plugin: Plugin) !Release {
    var downloads: std.json.ArrayHashMap(Download) = .{};
    var first: ?Built = null;
    for (systems) |system| {
        const built = try read_built(run, parts, system, plugin);
        if (first) |one| {
            if (!same_fields(Built, one, built)) {
                return run.refuse("{s} was built with another SDK than {s}", .{
                    system.name, systems[0].name,
                });
            }
        } else first = built;

        const library = try run.read(parts, try run.print("fizzy-kreate-{s}/{s}.{s}", .{
            system.name, plugin.id, system.extension,
        }));
        if (!is_library_of(system, library)) {
            return run.refuse("the library for {s} is for another system", .{system.name});
        }
        const name = try run.print("fizzy-kreate-{s}.{s}", .{ system.name, system.extension });
        try output.add(name, library);
        try downloads.map.put(run.arena, system.name, .{
            .url = try output.url_of(name),
            .sha256 = output.checksum_of_last(),
        });
    }
    assert(downloads.map.count() == systems.len);
    return .{
        .version = plugin.version,
        .min_sdk_version = plugin.min_sdk_version,
        .abi_fingerprint = first.?.abi_fingerprint,
        .fizzy_sdk_version = first.?.fizzy_sdk_version,
        .published = output.day,
        .downloads = downloads,
    };
}

fn read_built(run: *Run, parts: Io.Dir, system: System, plugin: Plugin) !Built {
    const path = try run.print("fizzy-kreate-{s}/sdk-meta.json", .{system.name});
    const text = try run.read(parts, path);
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
    return run.print("{s}\n", .{text});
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
