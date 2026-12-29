//! A dev build that plays in another language while its story's files are saved (watcher.zig,
//! spec §10.5, §11.3.7): the watcher gives the catalogs too, and after a reload the game makes
//! its language's pack again from the same files, so the story goes on in that language.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const packs_module = @import("packs.zig");
const story_module = @import("story.zig");
const watcher_module = @import("watcher.zig");

const Allocator = std.mem.Allocator;
const Change = watcher_module.Change;
const Fixture = compiler.pack_testing.Fixture;
const Pack = compiler.pack_image.Pack;
const Story = story_module.Story;
const Watcher = watcher_module.Watcher;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);
const io = testing.io;

const script =
    \\area gate
    \\    cue c again
    \\        | Halt!
    \\        do again ? Leave
    \\            finish
    \\
;
const script_end = "    end cue\nend area\n";

/// A game in German: its files, the watcher on them, and the story it plays.
const Game = struct {
    arena: Allocator,
    folder: std.Io.Dir,
    watcher: Watcher,
    now: std.Io.Timestamp,
    story: *Story,

    fn begin(game: *Game, arena: Allocator, folder: std.Io.Dir) !void {
        game.arena = arena;
        game.folder = folder;
        var fixture: Fixture = try .init_files(arena, &.{
            .{ .path = "story.krt", .bytes = script ++ script_end },
            .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
            .{
                .path = "story.ziggy-schema",
                .bytes = compiler.story_templates.manifest.schema,
            },
        });
        try fixture.translate("de", &.{ .{ "Halt!", &.{"Halt da!"} }, .{ "Leave", &.{"Gehen"} } });
        try folder.createDirPath(io, "l10n");
        for (fixture.entries) |*entry| try game.save(entry.path, entry.bytes);
        for (fixture.catalogs.items) |*entry| try game.save(entry.path, entry.bytes);
        game.watcher = try .init(testing.allocator, io, folder, ".", .{
            .events = false,
            .catalogs = true,
        });
        errdefer game.watcher.deinit();
        game.now = .now(io, .awake);
        const files = game.watcher.files();
        const linking = try kreate_testing.linking_of(arena, files);
        game.story = try kreate_testing.story_of(arena, linking.linked.?, .unbound);
        try game.story.set_language(try game.german(files));
    }

    fn save(game: *Game, path: []const u8, bytes: []const u8) !void {
        try game.folder.writeFile(io, .{ .sub_path = path, .data = bytes });
    }

    /// The German pack of the story of `files`, its catalog among them.
    fn german(game: *Game, files: []const compiler.story_files.Entry) !*const Pack {
        const arena = game.arena;
        const linking = try kreate_testing.linking_of(arena, files);
        const packs = try arena.create(packs_module.Packs);
        try packs.init(testing.allocator, arena, files, &linking);
        return kreate_testing.load_pack(arena, linking.linked.?, try packs.pack_bytes("de"));
    }

    /// The change that a save gives, once it is quiet.
    fn settle(game: *Game) !Change {
        for (0..8) |_| {
            game.now = game.now.addDuration(.fromMilliseconds(100));
            if (try game.watcher.poll_at(game.now)) |change| return change;
        }
        return error.TestUnexpectedResult;
    }

    /// Reloads the story from the files of `change`, and goes on in its language.
    fn follow(game: *Game, change: *const Change) !void {
        const story = game.story;
        const linked = (try kreate_testing.linking_of(game.arena, change.files)).linked.?;
        const bytes: usize = @intCast(try story.reload_memory_bytes(linked));
        const memory = try game.arena.alignedAlloc(u8, alignment, bytes);
        const reloaded = try story.reload(linked, memory, &.{});
        try testing.expect(reloaded.dropped_language);
        try testing.expectEqual(null, story.language());
        try story.set_language(try game.german(change.files));
        try testing.expectEqualStrings("de", story.language().?);
    }

    fn title(game: *const Game, place: u32) []const u8 {
        const menu = &game.story.run.menu;
        return menu.text_of(menu.lines[game.story.offered()[place].title].text);
    }
};

test "a dev build keeps its language while a script and a translation are saved" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var temporary = testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    var game: Game = undefined;
    try game.begin(arena_state.allocator(), temporary.dir);
    defer game.watcher.deinit();
    const story = game.story;
    try story.start(story.find_area("gate").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    try testing.expectEqualStrings("Gehen", game.title(0));

    // A new option has no translation yet; the old one keeps its own.
    try game.save("story.krt", script ++ "        do ? Wait\n" ++ script_end);
    const saved = try game.settle();
    try testing.expectEqual(1, saved.changed.len);
    try game.follow(&saved);
    try testing.expectEqual(2, story.offered().len);
    try testing.expectEqualStrings("Gehen", game.title(0));
    try testing.expectEqualStrings("Wait", game.title(1));

    // A translation is saved while the menu waits.
    const catalog = game.watcher.bytes_of("l10n/de.po").?;
    const bytes = try std.mem.replaceOwned(u8, game.arena, catalog, "Gehen", "Fort von hier");
    try game.save("l10n/de.po", bytes);
    const translated = try game.settle();
    try testing.expectEqual(1, translated.changed.len);
    try testing.expectEqualStrings("l10n/de.po", translated.changed[0]);
    try game.follow(&translated);
    try testing.expectEqualStrings("Fort von hier", game.title(0));
    try story.pick(0);
    _ = try story.step();
    try testing.expect(story.idle());
}
