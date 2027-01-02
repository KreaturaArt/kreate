//! A story's files (spec §3.1): from the paths and bytes the caller gives, the scripts, Ziggy
//! documents and schemas that are the story's, in path order, and the diagnostics of a layout
//! outside its rules. It reads no file system: story_walk.zig lists a folder's files.
//!
//! A story is a folder whose root holds `story.krt`, or one script with the Ziggy files beside
//! it. Hidden files, `l10n/` and `tests/` folders and files of other kinds are not the story's,
//! but for the lock file of line IDs, so a caller may give every file of a folder.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const unit_module = @import("unit.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_templates = @import("story_templates.zig");

const Sink = story_diagnostics.Sink;

/// A file the caller gives: its path in the story, folders joined with `/`, and its bytes.
pub const Entry = struct {
    path: []const u8,
    bytes: []const u8,
};

pub const Kind = enum(u8) {
    /// A `.krt` or `.kreate` file.
    script,
    /// A `.ziggy` file: a data file or a tool file (spec §3.6, §3.7).
    document,
    /// A `.ziggy-schema` file.
    schema,
};

pub const File = struct {
    path: []const u8,
    bytes: []const u8,
    kind: Kind,
};

pub const Shape = enum(u8) {
    /// A folder whose root holds `story.krt`.
    folder,
    /// One script, with the Ziggy files beside it.
    single_file,
};

pub const Listing = struct {
    shape: Shape,
    /// The story's files, sorted by path.
    files: []const File,
    /// The bytes of the lock file of line IDs (spec §3.7.4), which is none of `files`, or null.
    lock: ?[]const u8,
    /// Whether its layout or a limit broke a rule: such a story doesn't link.
    failed: bool,
};

/// Where the lock file stands in a story (line_lock.zig).
pub const lock_path = story_templates.lines.path;
const root_scripts = [_][]const u8{ "story.krt", "story.kreate" };

/// The story's files among `entries`, into `files`, which is at least as long. Each path is
/// relative, `/` between its parts, none of them empty, `.` or `..`, and no two the same.
pub fn list(entries: []const Entry, files: []File, sink: *Sink) Listing {
    assert(files.len >= entries.len);
    const total_before = sink.total();
    var count: u32 = 0;
    var lock: ?[]const u8 = null;
    for (entries) |entry| {
        assert_story_path(entry.path);
        if (is_lock(entry.path)) lock = entry.bytes;
        const kind = kind_of(entry.path) orelse continue;
        files[count] = .{ .path = entry.path, .bytes = entry.bytes, .kind = kind };
        count += 1;
    }
    const sorted = files[0..count];
    std.mem.sort(File, sorted, {}, path_less);
    for (sorted[0..count -| 1], sorted[@min(1, count)..]) |file, next| {
        assert(!std.mem.eql(u8, file.path, next.path));
    }
    const shape: Shape = if (root_script_count(sorted) > 0) .folder else .single_file;
    check_limits(sorted, sink);
    check_folder_names(sorted, sink);
    switch (shape) {
        .folder => check_folder(sorted, sink),
        .single_file => check_single_file(sorted, sink),
    }
    if (lock) |bytes| {
        if (bytes.len > limits.lock_file_bytes_max) {
            const message = std.fmt.comptimePrint("a lock file is at most {d} bytes long", .{
                limits.lock_file_bytes_max,
            });
            sink.add(lock_path, .limit, null, message);
        }
    }
    return .{
        .shape = shape,
        .files = sorted,
        .lock = lock,
        .failed = sink.total() > total_before,
    };
}

/// Where `kreate preview` writes, a folder for each language: nothing reads it.
pub const preview_folder = "l10n/preview/";

/// Whether the file at `path` is the lock file of line IDs, the one file of `l10n/` that the
/// link reads.
pub fn is_lock(path: []const u8) bool {
    return std.mem.eql(u8, path, lock_path);
}

/// Whether the file at `path` is a language's catalog, `l10n/CODE.po`, which the link doesn't
/// read, but a language pack is made from.
pub fn is_catalog(path: []const u8) bool {
    const folder = "l10n/";
    if (!std.mem.startsWith(u8, path, folder)) return false;
    const name = path[folder.len..];
    if (name.len <= ".po".len or is_skipped(name)) return false;
    return std.mem.endsWith(u8, name, ".po") and std.mem.indexOfScalar(u8, name, '/') == null;
}

/// Whether the file at `path` is one of the story's tests, `tests/NAME.krtest` (spec §11.2.1),
/// which the link doesn't read.
pub fn is_test(path: []const u8) bool {
    const folder = "tests/";
    if (!std.mem.startsWith(u8, path, folder)) return false;
    const name = path[folder.len..];
    if (name.len <= test_extension.len or is_skipped(name)) return false;
    if (std.mem.indexOfScalar(u8, name, '/') != null) return false;
    return std.mem.endsWith(u8, name, test_extension);
}

/// The ending of a story test's file.
pub const test_extension = ".krtest";

/// The path of the data file that the file at `path` stands over for the language `code`
/// (spec §10.1.7): `table/nouns.ziggy` for `l10n/de/table/nouns.ziggy`. Null for another file.
pub fn overlaid_by(path: []const u8, code: []const u8) ?[]const u8 {
    assert(code.len > 0);
    const own = path_in_language(path) orelse return null;
    const folder = path[0 .. path.len - own.len - 1];
    if (!std.mem.eql(u8, std.fs.path.basenamePosix(folder), code)) return null;
    return own;
}

/// Whether the file at `path` stands over a data file for some language. The link doesn't
/// read it, but a language pack is made from it.
pub fn is_overlay(path: []const u8) bool {
    return path_in_language(path) != null;
}

/// What stands after `l10n/CODE/` in the path of a language's data file, or null.
fn path_in_language(path: []const u8) ?[]const u8 {
    const folder = "l10n/";
    if (!std.mem.startsWith(u8, path, folder)) return null;
    const slash = std.mem.indexOfScalarPos(u8, path, folder.len, '/') orelse return null;
    if (slash == folder.len or path[folder.len] == '.') return null;
    if (std.mem.startsWith(u8, path, preview_folder)) return null;
    const own = path[slash + 1 ..];
    if (own.len == 0) return null;
    return if (kind_of(own) == .document) own else null;
}

fn path_less(_: void, a: File, b: File) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn assert_story_path(path: []const u8) void {
    assert(path.len > 0);
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        assert(part.len > 0);
        assert(!std.mem.eql(u8, part, ".") and !std.mem.eql(u8, part, ".."));
    }
}

/// What a file is in a story, or null when it isn't the story's.
pub fn kind_of(path: []const u8) ?Kind {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (is_skipped(part)) return null;
    }
    if (std.mem.endsWith(u8, path, ".krt")) return .script;
    if (std.mem.endsWith(u8, path, ".kreate")) return .script;
    if (std.mem.endsWith(u8, path, ".ziggy")) return .document;
    if (std.mem.endsWith(u8, path, ".ziggy-schema")) return .schema;
    return null;
}

/// Whether a file or folder of this name, and all in it, is not the story's: a hidden one,
/// and the translations' and tests' folders (spec §3.1.4). A file's own name has a kind's
/// ending, so only a folder is called `l10n` or `tests`.
pub fn is_skipped(name: []const u8) bool {
    assert(name.len > 0);
    return name[0] == '.' or std.mem.eql(u8, name, "l10n") or std.mem.eql(u8, name, "tests");
}

fn root_script_count(files: []const File) u32 {
    var count: u32 = 0;
    for (files) |file| {
        for (root_scripts) |name| {
            if (std.mem.eql(u8, file.path, name)) count += 1;
        }
    }
    assert(count <= root_scripts.len);
    return count;
}

/// How many folders a path is in: `a/b/c.krt` is in two.
pub fn depth_of(path: []const u8) u32 {
    assert(path.len > 0);
    return @intCast(std.mem.count(u8, path, "/"));
}

/// The limits of spec §13.1 that the layout shows: files per story, folder depth and file
/// size, and the length of a path a unit keeps.
fn check_limits(files: []const File, sink: *Sink) void {
    if (files.len > limits.files_per_story_max) {
        const message = std.fmt.comptimePrint(
            "a story holds at most {d} files",
            .{limits.files_per_story_max},
        );
        sink.add(story_diagnostics.story_path, .limit, null, message);
    }
    for (files) |file| {
        if (depth_of(file.path) > limits.folder_depth_max) {
            const message = std.fmt.comptimePrint(
                "folders nest at most {d} deep in a story",
                .{limits.folder_depth_max},
            );
            sink.add(file.path, .limit, null, message);
        }
        if (file.path.len > unit_module.path_bytes_max) {
            const message = std.fmt.comptimePrint(
                "a path in a story is at most {d} bytes long",
                .{unit_module.path_bytes_max},
            );
            sink.add(file.path, .limit, null, message);
        }
        if (file.bytes.len > limits.file_bytes_max) {
            sink.add(file.path, .limit, null, "a file of a story is at most 1 MiB");
        }
    }
}

/// Each folder is a namespace named after it (spec §3.1.2), so its name is an identifier and
/// no keyword. Said once for each folder, at the folder: sorted paths keep a folder's files
/// together.
fn check_folder_names(files: []const File, sink: *Sink) void {
    var previous: []const u8 = "";
    for (files) |file| {
        var end: usize = 0;
        while (std.mem.indexOfScalarPos(u8, file.path, end, '/')) |slash| : (end = slash + 1) {
            assert(slash > end);
            const folder = file.path[0..slash];
            const seen = previous.len > slash and std.mem.startsWith(u8, previous, folder) and
                previous[slash] == '/';
            if (seen) continue;
            if (!is_name(file.path[end..slash])) {
                const message = "a folder's name is its namespace's: an identifier, and no keyword";
                sink.add(folder, .layout, null, message);
            }
        }
        previous = file.path;
    }
}

/// An identifier (spec §2.4) that is no keyword.
pub fn is_name(word: []const u8) bool {
    assert(word.len > 0);
    if (std.ascii.isDigit(word[0])) return false;
    for (word) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    }
    return !core.keywords.is_keyword(word);
}

fn check_folder(files: []const File, sink: *Sink) void {
    assert(root_script_count(files) > 0);
    if (root_script_count(files) > 1) {
        const message = "a story's root holds 'story.krt' or 'story.kreate', not both";
        sink.add("story.kreate", .layout, null, message);
    }
}

/// One script, and Ziggy files beside it only (spec §3.1.1). A folder of several scripts
/// without `story.krt` is no story; a single-file story's data files are those of its folder,
/// so a second script beside them is an error of its own.
fn check_single_file(files: []const File, sink: *Sink) void {
    assert(root_script_count(files) == 0);
    var scripts: u32 = 0;
    var data_files: u32 = 0;
    var nested: u32 = 0;
    for (files) |file| {
        if (depth_of(file.path) > 0) nested += 1;
        switch (file.kind) {
            .script => scripts += 1,
            .document => data_files += @intFromBool(!is_tool_document(file.path)),
            .schema => {},
        }
    }
    if (scripts == 0) {
        const message = "a story is a '.krt' file, or a folder whose root holds 'story.krt'";
        return sink.add(story_diagnostics.story_path, .layout, null, message);
    }
    if (nested > 0 or (scripts > 1 and data_files == 0)) {
        const message = "a story of several files is a folder whose root holds 'story.krt'";
        return sink.add(story_diagnostics.story_path, .layout, null, message);
    }
    if (scripts == 1) return;
    for (files) |file| {
        if (file.kind != .script) continue;
        const message = "a folder with data files holds one '.krt' file: the story whose " ++
            "data they are";
        sink.add(file.path, .layout, null, message);
    }
}

test "a story's test is a .krtest file in its tests folder" {
    const testing = std.testing;
    try testing.expect(is_test("tests/fair.krtest"));
    try testing.expect(is_test("tests/01_first_light.again.krtest"));
    const others = [_][]const u8{
        "tests/.krtest",         "tests/.fair.krtest", "tests/fair/a.krtest",
        "fair.krtest",           "tests/fair.krt",     "fair/tests/a.krtest",
        "tests/fair.krtest.bak",
    };
    for (others) |path| try testing.expect(!is_test(path));
}

/// Whether a root file is a tool file that is a document (spec §3.7), not a data file.
pub fn is_tool_document(path: []const u8) bool {
    for (story_templates.all) |template| {
        if (std.mem.eql(u8, path, template.path)) return true;
    }
    return false;
}

test "a language's data file stands over the one at its path" {
    const testing = std.testing;
    const path = "l10n/de/table/nouns.ziggy";
    try testing.expectEqualStrings("table/nouns.ziggy", overlaid_by(path, "de").?);
    try testing.expectEqual(null, overlaid_by(path, "de_AT"));
    try testing.expectEqual(null, overlaid_by("l10n/de_AT/nouns.ziggy", "de"));
    try testing.expect(is_overlay(path));
    const others = [_][]const u8{
        "l10n/de.po",              "l10n/lines.ziggy",
        "l10n/de/",                "l10n/de/nouns.ziggy-schema",
        "l10n/.x/nouns.ziggy",     "l10n//nouns.ziggy",
        "nouns.ziggy",             "table/l10n/de/nouns.ziggy",
        "l10n/preview/de/a.ziggy",
    };
    for (others) |other| try testing.expect(!is_overlay(other));
}
