//! The lists and the changes that the plugin sends the service for, without a window: on the
//! samples, and on a story of the test's own whose files change.

const std = @import("std");
const testing = std.testing;
const boundary = @import("../boundary.zig");
const service_test = @import("service_test.zig");

const Bench = service_test.Bench;
const Found = boundary.Found;
const Row = boundary.Row;
const place_in = service_test.place_in;

const harbour = "../samples/story/harbour/harbour.krt";

/// What comes of `errand` once the clerk did it.
fn fetch(
    bench: *Bench,
    errand: boundary.Errand,
    place: *const boundary.Place,
    words: []const u8,
) !Found {
    var found: Found = .empty;
    bench.service.send(errand, place, words);
    try testing.expectEqual(.pending, bench.service.counter.receive(errand, &found));
    try bench.work();
    try testing.expectEqual(.found, bench.service.counter.receive(errand, &found));
    // It comes once.
    var other: Found = .empty;
    try testing.expectEqual(.nothing, bench.service.counter.receive(errand, &other));
    return found;
}

/// What a build of the story of `place` says, its folder as `DIR`, and whether it wrote a file.
fn build_of(
    bench: *Bench,
    place: *const boundary.Place,
    folder: []const u8,
    words: []const u8,
) !struct { bool, []const u8 } {
    const found = try fetch(bench, .build, place, words);
    const arena = bench.arena.allocator();
    const message = found.message.slice();
    return .{
        found.rows.len == 1, try std.mem.replaceOwned(u8, arena, message, folder, "DIR"),
    };
}

/// Writes the rows as a test compares them: `kind path:line:column text [code] {fixes}`, the
/// text up to 50 bytes.
fn list_of(bench: *Bench, rows: []const Row) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(bench.arena.allocator());
    const out = &text.writer;
    for (rows) |*row| {
        const said = row.text.slice();
        for (0..row.depth) |_| try out.writeAll("  ");
        try out.print("{t} {s}:{d}:{d} {s}", .{
            row.kind,       std.fs.path.basename(row.path.slice()), row.line + 1,
            row.column + 1, said[0..@min(said.len, 50)],
        });
        if (row.code.len > 0) try out.print(" [{s}]", .{row.code.slice()});
        if (row.fixes.len > 0) try out.print(" {{{s}}}", .{
            std.mem.trimEnd(u8, row.fixes.slice(), "\n"),
        });
        try out.writeAll("\n");
    }
    return text.written();
}

test "an outline, the places that name something, and what a search finds" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const path = try bench.path_of(harbour);
    const text = try bench.text_of(harbour);
    bench.service.desk.put(path, text);
    try bench.rest();

    const place = try place_in(path, text, "on talk: ta");
    const outline = try fetch(&bench, .outline, &place, "");
    try testing.expectEqualStrings(
        \\constant harbour.krt:19:11 mara
        \\  variable harbour.krt:22:9 trust
        \\  cue harbour.krt:24:5 on talk
        \\area harbour.krt:27:6 talk_mara
        \\  cue harbour.krt:30:9 greeting
        \\  cue harbour.krt:39:9 chat
        \\    cue harbour.krt:41:12 ferry
        \\    cue harbour.krt:57:12 bought_ticket
        \\
    , try list_of(&bench, outline.rows.slice()));
    const references = try fetch(&bench, .references, &place, "");
    try testing.expectEqualStrings(
        \\text harbour.krt:24:14 on talk: talk_mara
        \\text harbour.krt:27:6 area talk_mara
        \\text harbour.krt:31:19 if @times(talk_mara) == 1: mara: (stern) | You're 
        \\text harbour.krt:32:24 else if @times(talk_mara) <= 3: mara: | Back again
        \\text harbour.krt:76:29 if @picks_since(talk_mara) > 2: mara: | Finally.
        \\text pip.krt:35:22 needs @times(talk_mara) > 1
        \\text story.ziggy:4:19 .start = "harbour.talk_mara",
        \\
    , try list_of(&bench, references.rows.slice()));
    const nowhere: boundary.Place = .{ .path = .empty, .text = .empty, .offset = 0 };
    const search = try fetch(&bench, .search, &nowhere, "trust");
    try testing.expectEqualStrings(
        \\variable harbour.krt:22:9 harbour.mara.trust
        \\text harbour.krt:13:48 // The text line is the name the player sees; `tru
        \\text harbour.krt:14:17 // story: `mara.trust`. Tones are free words after
        \\
    , try list_of(&bench, search.rows.slice()[0..3]));
    const files = try fetch(&bench, .search, &nowhere, "harb");
    try testing.expectEqualStrings(
        \\file harbour.krt:1:1 harbour/harbour.krt
        \\file pip.krt:1:1 harbour/pip.krt
        \\constant pip.krt:28:11 harbour.pip
        \\constant harbour.krt:19:11 harbour.mara
        \\
    , try list_of(&bench, files.rows.slice()[0..4]));
}

const broken =
    \\var gold = 1
    \\// TODO: a price
    \\area market
    \\    cue stall
    \\        | {gould} coins.
    \\    end cue
    \\end area
    \\
;

test "the problems of a story, their fixes, and a rename" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const io = testing.io;
    try temporary.dir.createDirPath(io, "hall");
    try temporary.dir.writeFile(io, .{ .sub_path = "story.krt", .data = broken });
    try temporary.dir.writeFile(io, .{
        .sub_path = "hall/hall.krt",
        .data = "area inn\n    cue door\n        | {gold}.\n    end cue\nend area\n",
    });
    const path = try temporary.dir.realPathFileAlloc(io, "story.krt", arena);
    bench.service.desk.put(path, broken);
    try bench.rest();
    const problems = bench.service.counter.receive_problems().?;
    try testing.expectEqualStrings(
        "failure story.krt:5:12 'gould' is not declared; did you mean 'gold'? " ++
            "[unresolved_name] {Change 'gould' to 'gold'}\n" ++
            "todo story.krt:2:4 TODO: a price\n",
        try list_of(&bench, problems.rows.slice()),
    );
    try testing.expectEqual(null, bench.service.counter.receive_problems());

    // The fix, by its title.
    const row = problems.rows.slice()[0];
    const start = std.mem.indexOf(u8, broken, "gould").?;
    const place: boundary.Place = .{ .path = .of(path), .text = .of(broken), .offset = start };
    const title = std.mem.trimEnd(u8, row.fixes.slice(), "\n");
    const fixed = try fetch(&bench, .fix, &place, title);
    try testing.expectEqualStrings("", fixed.message.slice());
    try testing.expectEqual(1, fixed.files.len);
    const file = fixed.files.slice()[0];
    try testing.expectEqualStrings(path, file.path.slice());
    try testing.expectEqual(boundary.hash_of(broken), file.hash);
    const mended = try arena.dupe(u8, file.text.slice());
    try testing.expect(std.mem.indexOf(u8, mended, "{gold} coins") != null);

    // Its text is there now, and the error is gone.
    bench.service.desk.put(path, mended);
    try bench.rest();
    const after = bench.service.counter.receive_problems().?;
    try testing.expectEqualStrings(
        \\information hall.krt:1:6 a run can end in hall.inn by running out: it has n [runs_out]
        \\information story.krt:3:6 a run can end in market by running out: it has no  [runs_out]
        \\todo story.krt:2:4 TODO: a price
        \\
    , try list_of(&bench, after.rows.slice()));

    // A rename changes the other file too, which isn't open.
    const gold = try place_in(path, mended, "var ");
    const renamed = try fetch(&bench, .rename, &gold, "coins");
    try testing.expectEqualStrings(
        "saves made before this rename drop the value of gold",
        renamed.message.slice(),
    );
    try testing.expectEqual(2, renamed.files.len);
    for (renamed.files.slice()) |*changed| {
        const new_text = changed.text.slice();
        try testing.expect(std.mem.indexOf(u8, new_text, "{coins}") != null);
        try testing.expect(std.mem.indexOf(u8, new_text, "gold") == null);
    }
    const refused = try fetch(&bench, .rename, &gold, "area");
    try testing.expectEqual(0, refused.files.len);
    try testing.expectEqualStrings("'area' is a keyword", refused.message.slice());

    // Of a text that the server doesn't have, or a closed folder, nothing comes.
    bench.service.desk.leave();
    try bench.work();
    try testing.expectEqual(0, bench.service.counter.receive_problems().?.rows.len);
}

test "the snippets that a story lists for its writers" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const io = testing.io;
    const script = "area pier\n    cue hail again\n        | Ahoy.\n    end cue\nend area\n";
    const files = [_][2][]const u8{
        .{ "story.krt", script },
        .{
            "snippets.ziggy-schema",
            "$ = []Snippet\nstruct Snippet {\n    title: bytes,\n    group: ?bytes,\n" ++
                "    text: bytes,\n}\n",
        },
        .{
            "snippets.ziggy",
            \\[
            \\    .{ .title = "Aside", .text = "| Hm." },
            \\    .{ .title = "Greeting", .group = "Talk", .text = "cue hi\n    | Hi.\nend cue\n" },
            \\]
            \\
        },
    };
    for (files) |file| {
        try temporary.dir.writeFile(io, .{ .sub_path = file[0], .data = file[1] });
    }
    const path = try temporary.dir.realPathFileAlloc(io, "story.krt", arena);
    bench.service.desk.put(path, script);
    try bench.rest();
    const place: boundary.Place = .{ .path = .of(path), .text = .of(script), .offset = 0 };
    const found = (try fetch(&bench, .snippets, &place, "")).snippets.slice();
    try testing.expectEqual(2, found.len);
    try testing.expectEqualStrings("Aside", found[0].title.slice());
    try testing.expectEqualStrings("", found[0].group.slice());
    try testing.expectEqualStrings("| Hm.", found[0].text.slice());
    try testing.expectEqualStrings("Talk", found[1].group.slice());
    try testing.expectEqualStrings("cue hi\n    | Hi.\nend cue", found[1].text.slice());

    // Another story has none.
    const other: boundary.Place = .{ .path = .of("/nowhere.krt"), .text = .of(""), .offset = 0 };
    const nothing = try fetch(&bench, .snippets, &other, "");
    try testing.expectEqual(0, nothing.snippets.len);
}

test "a build writes the story beside its folder, from the saved files" {
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const io = testing.io;
    const folder = try temporary.dir.realPathFileAlloc(io, ".", arena);
    const script = "area pier @event\n    cue hail\n        | Ahoy.\n    end cue\nend area\n";
    try temporary.dir.createDirPath(io, "tale");
    try temporary.dir.writeFile(io, .{ .sub_path = "tale/story.krt", .data = script });
    const path = try temporary.dir.realPathFileAlloc(io, "tale/story.krt", arena);
    bench.service.desk.put(path, script);
    try bench.rest();
    const place: boundary.Place = .{ .path = .of(path), .text = .of(script), .offset = 0 };

    // Nothing can begin the event, which a release may not have.
    const strict, const reason = try build_of(&bench, &place, folder, "strict");
    try testing.expect(!strict);
    try testing.expect(std.mem.startsWith(u8, reason, "Not built: "));
    const missing = temporary.dir.statFile(io, "tale.kreate.bin", .{});
    try testing.expectError(error.FileNotFound, missing);

    const made, const said = try build_of(&bench, &place, folder, "");
    try testing.expectEqualStrings("Built DIR/tale.kreate.bin.\n", said);
    try testing.expect(made);
    try testing.expect((try temporary.dir.statFile(io, "tale.kreate.bin", .{})).size > 0);

    const changed = "area pier\n    cue hail again\n        | Hi.\n    end cue\nend area\n";
    bench.service.desk.put(path, changed);
    try bench.rest();
    const other: boundary.Place = .{ .path = .of(path), .text = .of(changed), .offset = 0 };
    const unsaved, const why = try build_of(&bench, &other, folder, "");
    try testing.expect(!unsaved);
    try testing.expectEqualStrings("Not built: story.krt has changes that aren't saved.", why);

    const wrong = "area pier\n    cue hail again\n        | {moon}.\n    end cue\nend area\n";
    try temporary.dir.writeFile(io, .{ .sub_path = "tale/story.krt", .data = wrong });
    bench.service.desk.put(path, wrong);
    try bench.rest();
    const broken_place: boundary.Place = .{ .path = .of(path), .text = .of(wrong), .offset = 0 };
    _, const error_said = try build_of(&bench, &broken_place, folder, "");
    const expected = "Not built: story.krt:3:12: 'moon' is not declared\n";
    try testing.expectEqualStrings(expected, error_said);
}
