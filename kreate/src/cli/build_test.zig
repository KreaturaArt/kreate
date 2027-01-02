//! `kreate build` (build.zig): each sample's bundle loads, and holds what `kreate.link` and
//! `kreate.Packs` give; without `-o` it stands beside the story, named after it, and nothing
//! else does.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate = @import("kreate");
const cli = @import("root.zig");

const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);
var err_buffer: [16 * 1024]u8 = undefined;

fn run_build(arena: std.mem.Allocator, cwd: std.Io.Dir, arguments: []const []const u8) !void {
    var out_buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&out_buffer);
    var err: std.Io.Writer = .fixed(&err_buffer);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = cwd,
        .out = &out,
        .err = &err,
    };
    try testing.expectEqual(cli.Status.ok, cli.run(&context, arguments));
    try testing.expectEqualStrings("", err.buffered());
}

/// The story of `files`, linked by `kreate.link`.
fn link(arena: std.mem.Allocator, files: []const kreate.File) !kreate.Linking {
    var needed = kreate.link_memory_bytes_before_link(files);
    var memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    _ = kreate.link(files, memory, &needed) catch {
        memory = try arena.alignedAlloc(u8, alignment, @intCast(needed));
    };
    return kreate.link(files, memory, &needed);
}

/// The bundle that `kreate.Packs` gives for the story at `path` under `samples`, in memory.
fn bundle_of(arena: std.mem.Allocator, samples: std.Io.Dir, path: []const u8) !kreate.Bundle {
    const io = testing.io;
    const source: compiler.story_walk.Source = try .open(io, samples, path);
    defer source.close(io);
    const listed = try source.list_translations(io, arena);
    const translations = try arena.alloc(kreate.File, listed.len);
    for (translations, listed) |*file, *found| {
        file.* = .{ .path = found.path, .bytes = try source.read(io, arena, found.path) };
    }
    const files = try compiler.story_walk.walk(io, arena, samples, path);
    const linking = try arena.create(kreate.Linking);
    linking.* = try link(arena, files);
    const packs = try arena.create(kreate.Packs);
    try packs.init(testing.allocator, arena, translations, linking);
    return packs.bundle();
}

fn load_bundle(arena: std.mem.Allocator, bytes: []const u8) !kreate.Bundle {
    const size = try kreate.Bundle.memory_bytes(bytes, null);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(size));
    return kreate.Bundle.load(bytes, memory, null);
}

/// Both hold the same story, packs and files, byte for byte.
fn expect_same(
    arena: std.mem.Allocator,
    expected: *const kreate.Bundle,
    found: *const kreate.Bundle,
) !void {
    const stories = .{ expected.linked, found.linked };
    try expect_same_image(arena, compiler.linked_image, stories);
    try testing.expectEqual(expected.packs.len, found.packs.len);
    for (expected.packs, found.packs) |*own, *other| {
        try expect_same_image(arena, compiler.pack_image, .{ &own.parts, &other.parts });
    }
    try testing.expectEqual(expected.files.len, found.files.len);
    for (expected.files, found.files) |*own, *other| {
        try testing.expectEqualStrings(own.path, other.path);
        try testing.expectEqualStrings(own.bytes, other.bytes);
    }
}

fn expect_same_image(arena: std.mem.Allocator, comptime image: type, both: anytype) !void {
    var bytes: [2][]const u8 = undefined;
    inline for (both, &bytes) |own, *slot| {
        const buffer = try arena.alloc(u8, @intCast(image.image_bytes(own)));
        var writer: std.Io.Writer = .fixed(buffer);
        try image.write(own, &writer);
        try testing.expectEqual(buffer.len, writer.end);
        slot.* = buffer;
    }
    try testing.expectEqualSlices(u8, bytes[0], bytes[1]);
}

test "kreate build: each sample's bundle is what is made in memory, also with --compress" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    var temporary = testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    const folder = try temporary.dir.realPathFileAlloc(io, ".", arena);
    var packs: usize = 0;
    for (compiler.sample_testing.sample_stories) |sample| {
        const path, const stem = sample;
        const name = try std.fmt.allocPrint(arena, "{s}.kreate.bin", .{stem});
        const output = try std.fs.path.join(arena, &.{ folder, name });
        try run_build(arena, samples, &.{ "build", path, "-o", output, "--strict" });
        const stored = try temporary.dir.readFileAlloc(io, name, arena, .unlimited);
        const expected = try bundle_of(arena, samples, path);
        try expect_same(arena, &expected, &try load_bundle(arena, stored));
        packs += expected.packs.len;
        try run_build(arena, samples, &.{ "build", path, "-o", output, "--compress" });
        const deflated = try temporary.dir.readFileAlloc(io, name, arena, .unlimited);
        try testing.expect(deflated.len < stored.len);
        try expect_same(arena, &expected, &try load_bundle(arena, deflated));
    }
    try testing.expect(packs > 0);
    const samples_count = compiler.sample_testing.sample_stories.len;
    try testing.expectEqual(samples_count, try count_of(temporary.dir));
}

/// How many files and folders are in `folder`.
fn count_of(folder: std.Io.Dir) !usize {
    var count: usize = 0;
    var entries = folder.iterate();
    while (try entries.next(testing.io)) |_| count += 1;
    return count;
}

test "kreate build: without -o, the bundle stands beside the story, named after it, alone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    const folder = temporary.dir;
    const story = "area a\ncue c\n    | Hello.\nend cue\nend area\n";
    try folder.createDir(io, "tale", .default_dir);
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = story });
    try folder.writeFile(io, .{ .sub_path = "short.krt", .data = story });
    try folder.writeFile(io, .{ .sub_path = "long.kreate", .data = story });
    for ([_][]const u8{ "tale", "short.krt", "long.kreate" }) |path| {
        try run_build(arena, folder, &.{ "build", path });
    }
    for ([_][]const u8{ "tale", "short", "long" }) |stem| {
        const name = try std.fmt.allocPrint(arena, "{s}.kreate.bin", .{stem});
        const bytes = try folder.readFileAlloc(io, name, arena, .unlimited);
        const bundle = try load_bundle(arena, bytes);
        try testing.expectEqual(0, bundle.packs.len);
        try testing.expectEqual(0, bundle.files.len);
    }
    // The script stays what it was.
    const script = try folder.readFileAlloc(io, "long.kreate", arena, .unlimited);
    try testing.expectEqualStrings(story, script);
    try testing.expectEqual(6, try count_of(folder));
}

test "kreate build --strict refuses an event area no data names, and writes nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    const script =
        \\area ferry @event
        \\cue c
        \\    do ? Cross
        \\        | Over.
        \\end cue
        \\end area
        \\area lost @event
        \\cue c
        \\    do ? Wander
        \\        | On.
        \\end cue
        \\end area
        \\
    ;
    try folder.createDir(io, "tale", .default_dir);
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = script });
    try folder.writeFile(io, .{ .sub_path = "tale/town.ziggy", .data = "{ \"ferry\": 1 }\n" });
    try folder.writeFile(io, .{
        .sub_path = "tale/town.ziggy-schema",
        .data = "/// kreate: area\n$ = {:}int\n",
    });
    var out_buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&out_buffer);
    var err: std.Io.Writer = .fixed(&err_buffer);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = folder,
        .out = &out,
        .err = &err,
    };
    try testing.expectEqual(.failed, cli.run(&context, &.{ "build", "tale", "--strict" }));
    try testing.expectEqualStrings(
        "story.krt:7:6: a strict build refuses the event area lost: " ++
            "no 'kreate: area' field or key names it\n",
        err.buffered(),
    );
    try testing.expectError(error.FileNotFound, folder.statFile(io, "tale.kreate.bin", .{}));
    try run_build(arena, folder, &.{ "build", "tale" });
    const written = try folder.readFileAlloc(io, "tale.kreate.bin", arena, .unlimited);
    // The same for a program that keeps the bytes, which also hears what is refused.
    err = .fixed(&err_buffer);
    try testing.expectEqual(null, cli.story_bundle(&context, "tale", true));
    try testing.expectStringStartsWith(err.buffered(), "story.krt:7:6: a strict build refuses");
    try testing.expectEqualSlices(u8, written, cli.story_bundle(&context, "tale", false).?);
}

test "§10.2.6: kreate build --strict refuses a text the lock file doesn't have" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    const script = "# title: T\narea a\n    cue c\n        | A gull.\n        do ? Go\n" ++
        "    end cue\nend area\n";
    const cards = "{\n    \"moth\": .{ .name = \"Moth\" },\n" ++
        "    \"hare\": .{ .name = \"Hare\" },\n}\n";
    const schema = "$ = {:}Card\n\nstruct Card {\n    /// kreate: text\n    name: bytes,\n}\n";
    try folder.createDir(io, "tale", .default_dir);
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = script });
    try folder.writeFile(io, .{ .sub_path = "tale/cards.ziggy", .data = cards });
    try folder.writeFile(io, .{ .sub_path = "tale/cards.ziggy-schema", .data = schema });
    // Without a lock file the story isn't translated yet.
    const strict = [_][]const u8{ "build", "tale", "--strict" };
    try run_build(arena, folder, &strict);
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = folder,
        .out = &out.writer,
        .err = &err.writer,
    };
    try testing.expectEqual(.ok, cli.run(&context, &.{ "lines", "tale" }));
    try run_build(arena, folder, &strict);

    const edited = try std.mem.replaceOwned(u8, arena, script, "A gull", "A heron");
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = edited });
    const renamed = try std.mem.replaceOwned(u8, arena, cards, "\"Hare\"", "\"Rabbit\"");
    try folder.writeFile(io, .{ .sub_path = "tale/cards.ziggy", .data = renamed });
    try testing.expectEqual(.failed, cli.run(&context, &strict));
    try testing.expectEqualStrings(
        \\story.krt:4:9: a strict build refuses a text without a line ID: run 'kreate lines'
        \\cards.ziggy:3:24: a strict build refuses a text without a line ID: run 'kreate lines'
        \\
    , err.written());
    // A dev build takes it, and so does a strict one after the next run.
    try run_build(arena, folder, &.{ "build", "tale" });
    try testing.expectEqual(.ok, cli.run(&context, &.{ "lines", "tale" }));
    try run_build(arena, folder, &strict);
}

/// A story in `de` and `de_AT`, with its lock file, run by `kreate lines`.
const Translated = struct {
    arena: std.mem.Allocator,
    folder: std.Io.Dir,
    err: std.Io.Writer.Allocating,
    out: std.Io.Writer.Allocating,

    const script = "area a\n    cue c\n        | A gull.\n        | A fox.\n" ++
        "        do ? Go\n    end cue\nend area\n";

    fn init(arena: std.mem.Allocator, folder: std.Io.Dir) !Translated {
        var made: Translated = .{
            .arena = arena,
            .folder = folder,
            .err = .init(arena),
            .out = .init(arena),
        };
        try made.write("tale/story.krt", script);
        try made.write("tale/story.ziggy", ".{ .languages = [\"en\", \"de\", \"de_AT\"] }\n");
        const manifest = compiler.story_templates.manifest;
        try made.write("tale/story.ziggy-schema", manifest.schema);
        try made.expect(.ok, &.{ "lines", "tale" }, "");
        return made;
    }

    fn write(made: *Translated, path: []const u8, bytes: []const u8) !void {
        const parent = std.fs.path.dirname(path).?;
        try made.folder.createDirPath(testing.io, parent);
        try made.folder.writeFile(testing.io, .{ .sub_path = path, .data = bytes });
    }

    /// The catalog of `code`, each of `pairs` a text and its translation, as an import of
    /// what an export gave writes it.
    fn translate(made: *Translated, code: []const u8, pairs: []const [2][]const u8) !void {
        const arena = made.arena;
        const file = try std.fmt.allocPrint(arena, "{s}.po", .{code});
        try made.expect(.ok, &.{ "export", code, "tale", "-o", file }, "");
        var text: []const u8 = try made.folder.readFileAlloc(testing.io, file, arena, .unlimited);
        for (pairs) |pair| {
            const before = try std.fmt.allocPrint(arena, "msgid \"{s}\"\nmsgstr \"\"", .{pair[0]});
            const after = try std.fmt.allocPrint(arena, "msgid \"{s}\"\nmsgstr \"{s}\"", .{
                pair[0], pair[1],
            });
            try testing.expect(std.mem.find(u8, text, before) != null);
            text = try std.mem.replaceOwned(u8, arena, text, before, after);
        }
        try made.folder.writeFile(testing.io, .{ .sub_path = file, .data = text });
        try made.expect(.ok, &.{ "import", code, file, "tale" }, "");
    }

    /// Runs a command, which ends as `status` and writes `said` to its errors.
    fn expect(
        made: *Translated,
        status: cli.Status,
        arguments: []const []const u8,
        said: []const u8,
    ) !void {
        made.err.clearRetainingCapacity();
        const context: cli.Context = .{
            .io = testing.io,
            .arena = made.arena,
            .gpa = testing.allocator,
            .cwd = made.folder,
            .out = &made.out.writer,
            .err = &made.err.writer,
        };
        const ended = cli.run(&context, arguments);
        try testing.expectEqualStrings(said, made.err.written());
        try testing.expectEqual(status, ended);
    }

    /// The pack of the language `code` in the bundle `file`.
    fn load_pack(made: *Translated, file: []const u8, code: []const u8) !*const kreate.Pack {
        const bytes = try made.folder.readFileAlloc(testing.io, file, made.arena, .unlimited);
        const bundle = try load_bundle(made.arena, bytes);
        return bundle.pack(code) orelse error.TestUnexpectedResult;
    }

    /// The texts of the lines of the pack of `code` in `file`, each with its language.
    fn lines_of(made: *Translated, file: []const u8, code: []const u8) ![]const u8 {
        const arena = made.arena;
        const pack_image = compiler.pack_image;
        const pack = try made.load_pack(file, code);
        var written: std.Io.Writer.Allocating = .init(arena);
        const tables = &pack.linked.tables;
        for (tables.messages, pack.parts.lines) |message, line| {
            const is_own = line.language == pack_image.none;
            const own = if (is_own) "-" else pack.parts.languages[line.language].text();
            const text = tables.message_pieces[message.pieces.start].text;
            try written.writer.print("{s}: {s}\n", .{ own, pack.linked.strings.get(text) });
        }
        return written.written();
    }
};

test "§10.5: a story's bundle has a pack for each language but its own" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    var made: Translated = try .init(arena_state.allocator(), temporary.dir);
    try made.translate("de", &.{ .{ "A gull.", "Eine Möwe." }, .{ "Go", "Geh" } });
    try made.translate("de_AT", &.{.{ "Go", "Geh ma" }});
    try made.expect(.ok, &.{ "build", "tale", "--strict" }, "");
    const german = "de: Eine Möwe.\n-: A fox.\nde: Geh\n";
    try testing.expectEqualStrings(german, try made.lines_of("tale.kreate.bin", "de"));
    const austrian = "de: Eine Möwe.\n-: A fox.\nde_AT: Geh ma\n";
    try testing.expectEqualStrings(austrian, try made.lines_of("tale.kreate.bin", "de_AT"));
    // The file it is told to write, whatever that is called, and no other.
    try made.expect(.ok, &.{ "build", "tale", "-o", "game.bin" }, "");
    try testing.expectEqualStrings(austrian, try made.lines_of("game.bin", "de_AT"));
    const pack = made.folder.statFile(testing.io, "tale.de.kreate", .{});
    try testing.expectError(error.FileNotFound, pack);
}

test "§10.3.2: a changed line keeps its old translation, and --strict refuses it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    var made: Translated = try .init(arena, temporary.dir);
    try made.translate("de", &.{
        .{ "A gull.", "Eine Möwe." },
        .{ "A fox.", "Ein Fuchs." },
        .{ "Go", "Geh" },
    });
    const edited = try std.mem.replaceOwned(u8, arena, Translated.script, "A gull", "One gull");
    try made.write("tale/story.krt", edited);
    try made.expect(.ok, &.{ "lines", "tale" }, "");
    // And one that a hand broke.
    const path = "tale/l10n/de.po";
    const before = try made.folder.readFileAlloc(testing.io, path, arena, .unlimited);
    const broken = try std.mem.replaceOwned(u8, arena, before, "Ein Fuchs.", "Ein {fuchs}.");
    try made.write(path, broken);
    const refused = "l10n/de.po:17: WZPAB: 'fuchs' is not declared\n";
    try made.expect(.ok, &.{ "build", "tale" }, refused);
    const lines = "de: Eine Möwe.\n-: A fox.\nde: Geh\n";
    try testing.expectEqualStrings(lines, try made.lines_of("tale.kreate.bin", "de"));
    const strict = [_][]const u8{ "build", "tale", "--strict", "-o", "release.kreate.bin" };
    try made.expect(.failed, &strict, refused ++
        "l10n/de.po:13: a strict build refuses XF6TR: the text has changed since\n");
    const file = made.folder.statFile(testing.io, "release.kreate.bin", .{});
    try testing.expectError(error.FileNotFound, file);
    // A file that can't be read gives no story, in any build.
    try made.write(path, "msgid\n");
    const release = [_][]const u8{ "build", "tale", "-o", "release.kreate.bin" };
    try made.expect(.failed, &release, "l10n/de.po:1:1: no string follows 'msgid'\n");
}

test "§10.1.7: a language's data files go into its pack, and a broken one gives none" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    var made: Translated = try .init(arena_state.allocator(), temporary.dir);
    try made.write("tale/words/nouns.ziggy-schema",
        \\$ = Nouns
        \\struct Nouns { gull: bytes, fox: bytes }
        \\
    );
    try made.write("tale/words/nouns.ziggy", ".gull = \"gull\",\n.fox = \"fox\",\n");
    try made.write("tale/l10n/de/words/nouns.ziggy", ".gull = \"Möwe\",\n");
    try made.write("tale/l10n/de_AT/words/nouns.ziggy", ".fox = \"Fuchs\",\n");
    // One of a language that the story isn't in stays unread.
    try made.write("tale/l10n/fr/words/nouns.ziggy", ".gull = 3,\n");
    try made.expect(.ok, &.{ "build", "tale", "--strict" }, "");
    const packs = [_][2][]const u8{
        .{ "de", ".{\n.gull = \"Möwe\",\n.fox = \"fox\",\n}\n" },
        .{ "de_AT", ".{\n.gull = \"Möwe\",\n.fox = \"Fuchs\",\n}\n" },
    };
    for (packs) |pack| {
        const loaded = try made.load_pack("tale.kreate.bin", pack[0]);
        try testing.expectEqualStrings(pack[1], loaded.parts.overlay_bytes);
    }

    try made.write("tale/l10n/de/words/nouns.ziggy", ".fox = \"Fuchs\",\n.gull = 3,\n");
    try made.expect(.failed, &.{ "build", "tale" }, "l10n/de/words/nouns.ziggy:2:9: " ++
        "expected a string, found an int\n");
    try made.write("tale/l10n/de/words/nouns.ziggy", ".fox = \"Fuchs\",\n");
    try made.write("tale/l10n/de/verbs.ziggy", ".see = \"sieht\",\n");
    try made.expect(.failed, &.{ "build", "tale" }, "l10n/de/verbs.ziggy:1:1: " ++
        "the story has no data file 'verbs.ziggy' for it to stand over\n");
}
