//! kreatelings' manifest, `lessons.ziggy` at the tutorial's root (spec §11.4.9): its lessons
//! in the order `kreate learn` checks them, each with its path, its title, its hint and how it
//! is checked. The schema is kreate's own, embedded here, and the tutorial has a copy of it
//! beside the manifest, `lessons.ziggy-schema`, for the editors.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const keywords = @import("core").keywords;

const Diagnostic = kreate_data.Diagnostic;
const Document = kreate_data.document.Document;

pub const path = "lessons.ziggy";
pub const schema_path = "lessons.ziggy-schema";
/// The folder of the lessons, and that of their solutions, laid out alike.
pub const lessons_folder = "lessons/";
pub const solutions_folder = "solutions/";
/// The most lessons a tutorial has.
pub const lessons_max = 128;
/// A tool file's limit (spec §13.1).
pub const bytes_max = limits.file_bytes_max;

pub const schema =
    \\$ = Tutorial
    \\
    \\/// kreatelings' manifest, lessons.ziggy at the tutorial's root (spec §11.4.9): its
    \\/// lessons, in the order `kreate learn` checks them.
    \\struct Tutorial {
    \\    lessons: []Lesson,
    \\}
    \\
    \\/// A story with something missing or wrong, for the writer to mend.
    \\struct Lesson {
    \\    /// Its story in lessons/, a .krt file or a folder: "lessons/01_first_light.krt".
    \\    /// Its solution has the same path in solutions/.
    \\    path: bytes,
    \\    /// Its name in `kreate learn --list`: "First light".
    \\    title: bytes,
    \\    /// One sentence more than its comments say, shown from its second failure on.
    \\    hint: bytes,
    \\    /// Whether its tests must also play every cue and pick every option, as
    \\    /// `kreate test --cover` has them: for a lesson where the writer writes the tests.
    \\    cover: bool = false,
    \\    /// The keywords it is the first to use: "area", "cue", "end". A lesson, and its
    \\    /// solution, use no other keyword than those of the lessons up to it.
    \\    introduces: []bytes,
    \\    /// What the editor's tour points to while this lesson is the one to do.
    \\    /// `kreate learn` doesn't read it.
    \\    pointer: ?Pointer,
    \\}
    \\
    \\/// A sentence in the tour's view, and a button beside it that opens a part of Kreate.
    \\struct Pointer {
    \\    /// "Open Variables and watch `coins` change as you pick."
    \\    text: bytes,
    \\    /// What the button opens: "player", "problems", "outline", "events", "variables",
    \\    /// "tests", "word_count", "go_to_anything" or "build". Without it, there is no
    \\    /// button: for what has no view, such as completion.
    \\    view: ?bytes,
    \\}
    \\
;

pub const Lesson = struct {
    path: []const u8,
    title: []const u8,
    hint: []const u8,
    cover: bool,
    introduces: []const []const u8,
    pointer: ?Pointer,

    pub const Pointer = struct { text: []const u8, view: ?[]const u8 };

    /// The path of its solution: the same in `solutions/`.
    pub fn solution_path(lesson: *const Lesson, arena: std.mem.Allocator) ![]const u8 {
        assert(std.mem.startsWith(u8, lesson.path, lessons_folder));
        const rest = lesson.path[lessons_folder.len..];
        return std.mem.concat(arena, u8, &.{ solutions_folder, rest });
    }
};

const Written = struct { lessons: []const Lesson };

pub const Manifest = struct {
    lessons: []const Lesson,
    /// Of each lesson, where its path is written in the manifest: a byte of `source`.
    path_offsets: []const u32,
    source: []const u8,

    /// Sets `diagnostic` to an error at the path of lesson `index`.
    pub fn fail_at_path(
        manifest: *const Manifest,
        index: u32,
        diagnostic: *Diagnostic,
        comptime format: []const u8,
        arguments: anytype,
    ) void {
        assert(index < manifest.lessons.len);
        const offset = manifest.path_offsets[index];
        diagnostic.set(path, manifest.source, offset, format, arguments);
    }
};

pub const Error = error{ ManifestInvalid, OutOfMemory };

/// The manifest `source`, read and checked; a fault in it is set in `diagnostic`, and gives
/// `ManifestInvalid`. What it returns is allocated from `arena`.
pub fn read(arena: std.mem.Allocator, source: []const u8, diagnostic: *Diagnostic) Error!Manifest {
    if (source.len > bytes_max) {
        diagnostic.set(path, "", 0, "larger than {d} bytes", .{bytes_max});
        return error.ManifestInvalid;
    }
    var tables: Tables = undefined;
    const parsed_schema = kreate_data.schema.parse(schema, .{
        .declarations = &tables.declarations,
        .members = &tables.members,
        .types = &tables.types,
        .default_nodes = &tables.default_nodes,
    }, schema_path, true, diagnostic) catch unreachable;
    // Each node takes a byte of the source.
    const nodes = try arena.alloc(kreate_data.document.Node, source.len + 2);
    const document = kreate_data.document.parse(source, nodes, path, diagnostic) catch
        return error.ManifestInvalid;
    kreate_data.check(&document, &parsed_schema, path, diagnostic) catch
        return error.ManifestInvalid;
    const output = try arena.alloc(u8, @intCast(kreate_data.output_bytes_max(Written, &document)));
    const written = kreate_data.decode_checked(Written, .{
        .document_path = path,
        .document = &document,
        .schema_path = schema_path,
        .schema = &parsed_schema,
    }, output, diagnostic) catch |failure| switch (failure) {
        error.DocumentInvalid => return error.ManifestInvalid,
        else => unreachable,
    };
    const manifest: Manifest = .{
        .lessons = written.lessons,
        .path_offsets = try path_offsets(arena, &document, written.lessons.len),
        .source = source,
    };
    try check_lessons(&manifest, diagnostic);
    assert(manifest.lessons.len <= lessons_max);
    return manifest;
}

/// The room the schema takes, with some to spare.
const Tables = struct {
    declarations: [8]kreate_data.schema.Declaration,
    members: [16]kreate_data.schema.Member,
    types: [32]kreate_data.schema.Type,
    default_nodes: [8]kreate_data.document.Node,
};

/// Where each lesson's path stands in the document: the lessons are the root's `lessons`, an
/// array of structs that each have a `path`, as the check found.
fn path_offsets(arena: std.mem.Allocator, document: *const Document, count: usize) ![]const u32 {
    const none = kreate_data.document.none;
    const offsets = try arena.alloc(u32, count);
    @memset(offsets, 0);
    const root = document.node(Document.root);
    if (root.tag != .@"struct") return offsets;
    const array = document.find_field(Document.root, "lessons");
    if (array == none) return offsets;
    var child = document.node(array).first_child;
    var index: u32 = 0;
    while (child != none and index < count) : (child = document.node(child).next_sibling) {
        const value = document.find_field(child, "path");
        if (value != none) offsets[index] = document.node(value).start;
        index += 1;
    }
    return offsets;
}

/// What a pointer's button may open, in each editor that has the tour.
pub const views = [_][]const u8{
    "player", "problems",   "outline",        "events", "variables",
    "tests",  "word_count", "go_to_anything", "build",
};

/// A lesson's rules that the schema doesn't have: how many, and where their paths lead.
fn check_lessons(manifest: *const Manifest, diagnostic: *Diagnostic) Error!void {
    const lessons = manifest.lessons;
    if (lessons.len == 0) {
        diagnostic.set(path, manifest.source, 0, "a tutorial has at least one lesson", .{});
        return error.ManifestInvalid;
    }
    if (lessons.len > lessons_max) {
        manifest.fail_at_path(lessons_max, diagnostic, "a tutorial has at most {d} lessons", .{
            lessons_max,
        });
        return error.ManifestInvalid;
    }
    for (lessons, 0..) |lesson, index| {
        const at: u32 = @intCast(index);
        if (!is_lesson_path(lesson.path)) {
            const message = "a lesson's path is in '{s}': '{s}01_name.krt'";
            manifest.fail_at_path(at, diagnostic, message, .{ lessons_folder, lessons_folder });
            return error.ManifestInvalid;
        }
        for (lessons[0..index]) |earlier| {
            if (!std.mem.eql(u8, earlier.path, lesson.path)) continue;
            manifest.fail_at_path(at, diagnostic, "'{s}' is a lesson already", .{lesson.path});
            return error.ManifestInvalid;
        }
        try check_introduced(manifest, at, diagnostic);
        const pointer = lesson.pointer orelse continue;
        const view = pointer.view orelse continue;
        if (!is_view(view)) {
            manifest.fail_at_path(at, diagnostic, "'{s}' is no view of the tour's", .{view});
            return error.ManifestInvalid;
        }
    }
}

pub fn is_view(name: []const u8) bool {
    for (views) |view| {
        if (std.mem.eql(u8, view, name)) return true;
    }
    return false;
}

/// That what lesson `index` introduces are keywords, each introduced once.
fn check_introduced(manifest: *const Manifest, index: u32, diagnostic: *Diagnostic) Error!void {
    const lessons = manifest.lessons;
    assert(index < lessons.len);
    for (lessons[index].introduces) |word| {
        if (!keywords.is_keyword(word)) {
            manifest.fail_at_path(index, diagnostic, "'{s}' is no keyword", .{word});
            return error.ManifestInvalid;
        }
        if (introducer(lessons[0..index], word) != null) {
            manifest.fail_at_path(index, diagnostic, "'{s}' is introduced already", .{word});
            return error.ManifestInvalid;
        }
    }
}

/// The first of `lessons` that introduces the keyword `word`, or null.
pub fn introducer(lessons: []const Lesson, word: []const u8) ?u32 {
    assert(lessons.len <= lessons_max);
    for (lessons, 0..) |lesson, index| {
        for (lesson.introduces) |introduced| {
            if (std.mem.eql(u8, introduced, word)) return @intCast(index);
        }
    }
    return null;
}

/// Whether `lesson_path` names a file or folder in `lessons/`, with no part empty, hidden, or
/// `..`, and no `\`.
fn is_lesson_path(lesson_path: []const u8) bool {
    if (!std.mem.startsWith(u8, lesson_path, lessons_folder)) return false;
    const rest = lesson_path[lessons_folder.len..];
    if (rest.len == 0 or std.mem.indexOfScalar(u8, rest, '\\') != null) return false;
    var parts = std.mem.splitScalar(u8, rest, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or part[0] == '.') return false;
    }
    return true;
}

const testing = std.testing;

const example =
    \\.lessons = [
    \\    .{
    \\        .path = "lessons/01_first_light.krt",
    \\        .title = "First light",
    \\        .hint = "Put '| ' before the sentence.",
    \\        .introduces = ["area", "cue", "end"],
    \\    },
    \\    .{
    \\        .path = "lessons/49_the_keepers_log.krt",
    \\        .title = "The keeper's log",
    \\        .hint = "Each `expect` is one line the story prints.",
    \\        .cover = true,
    \\        .pointer = .{ .text = "Open Tests and run yours.", .view = "tests" },
    \\    },
    \\],
    \\
;

test "a manifest's lessons, in order, with their places and their solutions" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var diagnostic: Diagnostic = .{};
    const manifest = try read(arena, example, &diagnostic);
    try testing.expectEqual(2, manifest.lessons.len);
    const first = manifest.lessons[0];
    try testing.expectEqualStrings("First light", first.title);
    try testing.expect(!first.cover);
    try testing.expectEqual(null, first.pointer);
    try testing.expectEqual(3, first.introduces.len);
    try testing.expectEqual(0, introducer(manifest.lessons, "cue"));
    try testing.expectEqual(null, introducer(manifest.lessons, "ask"));
    try testing.expect(manifest.lessons[1].cover);
    try testing.expectEqualStrings("tests", manifest.lessons[1].pointer.?.view.?);
    const solution = try first.solution_path(arena);
    try testing.expectEqualStrings("solutions/01_first_light.krt", solution);
    manifest.fail_at_path(1, &diagnostic, "no lesson at '{s}'", .{manifest.lessons[1].path});
    try testing.expectEqual(9, diagnostic.line);
    try testing.expectEqual(17, diagnostic.column);
}

test "a manifest that breaks a rule is an error at its place" {
    const Case = struct { source: []const u8, line: u32, message: []const u8 };
    const a = ".{ .path = \"lessons/a.krt\", .title = \"A\", .hint = \"B\" }";
    const cases = [_]Case{
        .{ .source = ".lessons = [],\n", .line = 1, .message = "at least one lesson" },
        .{
            .source = ".lessons = [.{ .path = \"01.krt\", .title = \"A\", .hint = \"B\" }],\n",
            .line = 1,
            .message = "a lesson's path is in 'lessons/'",
        },
        .{
            .source = ".lessons = [\n" ++ a ++ ",\n" ++ a ++ ",\n],\n",
            .line = 3,
            .message = "'lessons/a.krt' is a lesson already",
        },
        .{ .source = ".lessons = [.{ .path = \"lessons/a.krt\" }],\n", .line = 1, .message = "" },
        .{
            .source = ".lessons = [.{ .path = \"lessons/a.krt\", .title = \"A\", .hint = \"B\", " ++
                ".introduces = [\"lamp\"] }],\n",
            .line = 1,
            .message = "'lamp' is no keyword",
        },
        .{
            .source = ".lessons = [.{ .path = \"lessons/a.krt\", .title = \"A\", .hint = \"B\", " ++
                ".pointer = .{ .text = \"C\", .view = \"inspector\" } }],\n",
            .line = 1,
            .message = "'inspector' is no view of the tour's",
        },
        .{
            .source = ".lessons = [.{ .path = \"lessons/../a.krt\", " ++
                ".title = \"A\", .hint = \"B\" }],\n",
            .line = 1,
            .message = "'lessons/'",
        },
    };
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        var diagnostic: Diagnostic = .{};
        const result = read(arena_state.allocator(), case.source, &diagnostic);
        try testing.expectError(error.ManifestInvalid, result);
        try testing.expectEqualStrings(path, diagnostic.path);
        try testing.expectEqual(case.line, diagnostic.line);
        try testing.expect(std.mem.indexOf(u8, diagnostic.message(), case.message) != null);
    }
}
