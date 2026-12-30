//! What a completion offers at the places of a small story; and every name that a sample's
//! script refers to is among what it offers where it stands, with its documentation.

const std = @import("std");
const testing = std.testing;
const completions = @import("completions.zig");
const definitions = @import("definitions.zig");
const limits = @import("limits.zig");
const lsp = @import("lsp");
const names = @import("names.zig");
const ranges = @import("ranges.zig");
const Session = @import("test_session.zig").Session;

const types = lsp.types;

const samples = "../samples";
/// Of a card of the small story, those that a story reads.
const fields = "counted labels next price title";
const file_bytes_max = 64 * 1024;

const story_files = [_][2][]const u8{
    .{
        "story.krt",
        \\var coins = 3
        \\enum Side: .left, .right
        \\
        \\function price(card: .Card) = 2
        \\extern routine ring(loud: bool)
        \\
        \\character mara
        \\    | Mara
        \\    actor "Mara"
        \\    var trust = 0
        \\end character
        \\
        \\actor gate "Gate"
        \\on enter(gate): fair.stall
        \\
        \\area road
        \\    var steps = 0
        \\
        \\    cue walk again
        \\        needs steps < 3
        \\        mara: (dry) | Here is the road.
        \\        # mood: dim
        \\        steps + 1
        \\        do on_foot ? On
        \\            go fair.stall(offer = 2)
        \\        with fair.jon.greets
        \\    end cue
        \\end area
        \\
    },
    .{ "empty/notes.krt", "" },
    .{
        "cast.ziggy-schema",
        \\/// kreate: character
        \\$ = {:}Member
        \\
        \\struct Member {
        \\    portrait: ?bytes,
        \\    color: ?bytes,
        \\    voice: ?bytes,
        \\    tones: []bytes,
        \\}
        \\
    },
    .{
        "cast.ziggy",
        \\{
        \\    "mara": .{ .tones = ["warm", "dry"] },
        \\    "fair.jon": .{ .tones = ["hushed"] },
        \\}
        \\
    },
    .{
        "tags.ziggy-schema",
        \\$ = Tags
        \\
        \\struct Tags {
        \\    title: bytes,
        \\    length_max: int,
        \\    mood: Mood,
        \\
        \\    union Mood { warm, dim }
        \\}
        \\
    },
    .{
        "fair/fair.krt",
        \\character jon
        \\    | Jon
        \\    actor "Jon"
        \\
        \\    cue greets side
        \\        jon: | Hello.
        \\    end cue
        \\end character
        \\
        \\area stall
        \\    var offer = 1
        \\    var held = .moth
        \\
        \\    cue sell
        \\        jon: | For {offer}.
        \\        do ? Buy it
        \\            coins - cards.moth.price
        \\            coins - price(.owl)
        \\    end cue
        \\end area
        \\
    },
    .{
        "fair/cards.ziggy-schema",
        \\/// kreate: enum Card
        \\$ = {:}Entry
        \\
        \\struct Entry {
        \\    price: int,
        \\    /// kreate: area
        \\    place: bytes,
        \\    /// kreate: item Card
        \\    next: any,
        \\    labels: {:}int,
        \\    /// kreate: text
        \\    title: ?bytes,
        \\    /// kreate: plural
        \\    counted: ?[]bytes,
        \\    /// kreate: template Slots
        \\    rules: ?bytes,
        \\
        \\    struct Slots {
        \\        damage: int,
        \\        burns: bool,
        \\        /// kreate: item Card
        \\        summons: any,
        \\    }
        \\}
        \\
    },
    .{
        "fair/cards.ziggy",
        \\{
        \\    "moth": .{
        \\        .price = 2,
        \\        .place = "road",
        \\        .next = .owl,
        \\        .labels = { "good": 1, "end": 2, "so so": 3 },
        \\        .rules = "Deal {damage}.\nThen \"rest\".",
        \\    },
        \\    "owl": .{ .price = 3, .place = "road", .next = .moth, .labels = {} },
        \\}
        \\
    },
};

test "a completion offers what fits, and what leads there" {
    // The file, a place in it, what is written there instead of the word at the mark, and the
    // list.
    const cases = [_][4][]const u8{
        // After `go`, areas, and the folders that have some.
        .{ "story.krt", "go ¦fair", "", "fair road" },
        .{ "story.krt", "go fair.¦stall", "", "stall" },
        .{ "story.krt", "with ¦fair", "", "fair" },
        .{ "story.krt", "with fair.jon.¦greets", "", "greets" },
        // What a value may be, and what has some: not a character without one, as `jon` has a
        // cue, nor what starts with a sign that wasn't typed.
        .{ "story.krt", "needs ¦steps", "s", "on_foot steps walk coins fair " ++
            "mara price road false not true" },
        .{ "fair/fair.krt", "coins - ¦cards", "c", "held offer sell cards jon stall " ++
            "coins fair mara price road false not true" },
        .{ "fair/fair.krt", "coins - cards.¦moth", "", "moth owl" },
        // Not the place, which is the host's.
        .{ "fair/fair.krt", "coins - cards.moth.¦price", "", fields },
        .{ "fair/fair.krt", "coins - ¦cards.moth.price", "cards.moth.next.", fields },
        .{
            "fair/fair.krt",
            "coins - ¦cards.moth.price",
            "cards.moth.labels.",
            "@\"end\" @\"so so\" good",
        },
        .{ "fair/fair.krt", "coins - ¦cards.moth.price", ".moth.", fields },
        // A variable that holds an item has its fields, though not its entries' keys.
        .{ "fair/fair.krt", "coins - ¦cards.moth.price", "held.", fields },
        .{ "fair/fair.krt", "coins - ¦cards.moth.price", "held.labels.", "-" },
        // Items, then the items of one enum.
        .{ "fair/fair.krt", "price(.¦owl)", "", "Card Side left moth owl right" },
        .{ "fair/fair.krt", "price(¦.owl)", ".Side.", "left right" },
        .{ "story.krt", "card: .¦Card", "", "Card Side" },
        .{ "story.krt", "loud: ¦bool", "", "bool float int text .Card .Side" },
        // The parts of an `on` line.
        .{ "story.krt", "on ¦enter", "", "enter happen near talk use" },
        .{ "story.krt", "enter(¦gate", "", "fair gate mara .Card .Side .left .moth .owl .right" },
        .{ "story.krt", "gate): ¦fair", "", "fair road" },
        // What a `go` sets, and what a built-in counts.
        .{ "story.krt", "stall(¦offer", "", "held offer" },
        .{ "story.krt", "¦steps < 3", "@times(", "on_foot walk fair road" },
        .{ "story.krt", "¦steps < 3", "@cou", "@choice_count @count" },
        // In an inline form, and in the words around it.
        .{ "fair/fair.krt", "{¦offer}", "o", "held offer sell cards jon stall coins " ++
            "fair mara price road false if not true" },
        .{ "fair/fair.krt", "F¦or", "", "-" },
        // The tones of who speaks, by the cast.
        .{ "story.krt", "mara: (¦dry", "", "dry warm" },
        .{ "story.krt", "mara: (¦dry", "w", "dry warm" },
        .{ "fair/fair.krt", "¦jon: | For", "jon: (", "hushed" },
        .{ "story.krt", "¦mara: (dry", "fair.jon: (", "hushed" },
        .{ "story.krt", "¦mara: (dry", "coins: (", "-" },
        .{ "story.krt", "¦mara: (dry", "nobody: (", "-" },
        // The keys of a tag, and the cases of the one that holds a union.
        .{ "story.krt", "#¦ mood", "", "length_max mood title" },
        .{ "story.krt", "# ¦mood", "ti", "length_max mood title" },
        .{ "story.krt", "# mood: ¦dim", "", "dim warm" },
        .{ "story.krt", "# ¦mood", "title: ", "-" },
        .{ "story.krt", "# ¦mood", "length_max: ", "-" },
        .{ "story.krt", "# ¦mood", "nothing: ", "-" },
        .{ "story.krt", "#¦ mood", " mood: dim, ", "-" },
        // In data: a path for the host, a step at a time, and an item.
        .{ "fair/cards.ziggy", "\"¦road\", .next", "", "fair road" },
        .{ "fair/cards.ziggy", "\"¦road\", .next", "ro", "fair road" },
        .{ "fair/cards.ziggy", "\"¦road\", .next", "fair.", "stall" },
        .{ "fair/cards.ziggy", "\"¦road\", .next", "fair.stall.", "-" },
        .{ "fair/cards.ziggy", "\"¦road\", .next", ".", "-" },
        .{ "fair/cards.ziggy", ".next = ¦.moth", "", ".moth .owl" },
        .{ "fair/cards.ziggy", ".next = .¦moth", "o", "moth owl" },
        .{ "fair/cards.ziggy", "\"¦so so", "", "-" },
        .{ "cast.ziggy", "\"¦mara", "", "fair mara" },
        .{ "cast.ziggy", "\"¦fair.jon", "fair.", "jon" },
        .{ "cast.ziggy", "[\"¦hushed", "", "-" },
        // In a text template: the slots and forms, and what each takes.
        .{ "fair/cards.ziggy", "{¦damage", "", "burns damage summons if" },
        .{ "fair/cards.ziggy", "{¦damage", "@p", "@plural @plural_of" },
        .{ "fair/cards.ziggy", "{¦damage", "summons.", "title" },
        .{ "fair/cards.ziggy", "{¦damage", "summons.ti", "title" },
        .{ "fair/cards.ziggy", "{¦damage", "damage.", "-" },
        .{ "fair/cards.ziggy", "{¦damage", "if ", "burns not" },
        .{ "fair/cards.ziggy", "{¦damage", "if not b", "burns" },
        .{ "fair/cards.ziggy", "{¦damage", "if burns ", "-" },
        .{ "fair/cards.ziggy", "{¦damage", "if burns: a / {", "burns damage summons if" },
        .{ "fair/cards.ziggy", "{¦damage", "if burns: a", "-" },
        .{ "fair/cards.ziggy", "{¦damage", "@plural(", "damage" },
        .{ "fair/cards.ziggy", "{¦damage", "@plural_of(damage, ", "summons" },
        .{ "fair/cards.ziggy", "{¦damage", "@plural_of(damage, summons.", "counted" },
        .{ "fair/cards.ziggy", "{¦damage", "@style(", ".left .moth .owl .right" },
        .{ "fair/cards.ziggy", "{¦damage", "@style(.", "left moth owl right" },
        .{ "fair/cards.ziggy", "¦Deal", "wo", "-" },
        .{ "fair/cards.ziggy", "¦Deal", "A line.\\n{", "burns damage summons if" },
        .{ "fair/cards.ziggy", "¦Deal", "\\\\{", "-" },
        // In a schema, what a marker takes: the enums of the whole story.
        .{ "fair/cards.ziggy-schema", "enum ¦Card", "", "Card Side" },
        .{ "fair/cards.ziggy-schema", "item ¦Card", "C", "Card Side" },
        .{ "tags.ziggy-schema", "¦$ = Tags", "/// kreate: ", "-" },
    };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    for (story_files) |file| {
        const path, const text = file;
        try folder.dir.createDirPath(testing.io, std.fs.path.dirname(path) orelse ".");
        try folder.dir.writeFile(testing.io, .{ .sub_path = path, .data = text });
    }
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    for (cases) |case| {
        const path, const mark, const typed, const expected = case;
        errdefer std.debug.print("at {s}, with '{s}'\n", .{ mark, typed });
        const text = for (story_files) |file| {
            if (std.mem.eql(u8, file[0], path)) break file[1];
        } else unreachable;
        const absolute = try folder.dir.realPathFileAlloc(testing.io, path, arena);
        const uri = try std.fmt.allocPrint(arena, "file://{s}", .{absolute});
        try open(&session, arena, uri, text);
        const labels = try complete(&session, arena, uri, text, mark, typed);
        try testing.expectEqualStrings(expected, labels);
    }
}

test "a completion at any place of a script answers" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const text = story_files[0][1];
    try folder.dir.writeFile(testing.io, .{ .sub_path = "story.krt", .data = text });
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const path = try folder.dir.realPathFileAlloc(testing.io, "story.krt", arena);
    const uri = try std.fmt.allocPrint(arena, "file://{s}", .{path});
    const server = &session.server;
    var offered: u32 = 0;
    // The file as it is, and as if nothing were written after the cursor.
    for (0..text.len + 1) |end| for ([_][]const u8{ text, text[0..end] }) |now| {
        try open(&session, arena, uri, now);
        const slot = server.documents.find(uri).?;
        const index = server.stories.find(&server.documents, slot).?;
        const position = ranges.position_of(now, @intCast(end), server.encoding);
        const list = try completions.find(server, index, slot, position);
        offered += @intFromBool(list != null);
    };
    try testing.expect(offered > text.len);
}

test "of too many names, those come that match what is typed" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    var text: std.Io.Writer.Allocating = .init(arena);
    for (0..limits.completions_max + 50) |number| {
        try text.writer.print("var name_{d} = 1\n", .{number});
    }
    try text.writer.writeAll("var last = 1\n");
    const story = text.written();
    try folder.dir.writeFile(testing.io, .{ .sub_path = "story.krt", .data = story });
    var session: Session = undefined;
    try session.init();
    defer session.deinit();
    try session.start();
    const path = try folder.dir.realPathFileAlloc(testing.io, "story.krt", arena);
    const uri = try std.fmt.allocPrint(arena, "file://{s}", .{path});
    try open(&session, arena, uri, story);
    const labels = try complete(&session, arena, uri, story, "last = ¦1", "nm_30");
    try testing.expectEqualStrings("name_130 name_230 name_30 name_300 name_301 name_302 " ++
        "name_303 name_304 name_305", labels);
    const server = &session.server;
    const slot = server.documents.find(uri).?;
    const index = server.stories.find(&server.documents, slot).?;
    const position: types.Position = .{ .line = limits.completions_max + 50, .character = 11 };
    const list = (try completions.find(server, index, slot, position)).?;
    try testing.expect(list.isIncomplete);
    try testing.expectEqual(limits.completions_max, list.items.len);
}

/// The labels offered at the `¦` of `mark`, a place in `text`, once `typed` stands there
/// instead of the word after it, and nothing after that on its line.
fn complete(
    session: *Session,
    arena: std.mem.Allocator,
    uri: []const u8,
    text: []const u8,
    mark: []const u8,
    typed: []const u8,
) ![]const u8 {
    const server = &session.server;
    const at = std.mem.find(u8, mark, "¦").?;
    const place = try std.mem.concat(arena, u8, &.{ mark[0..at], mark[at + "¦".len ..] });
    const start = std.mem.find(u8, text, place).? + at;
    const line_end = std.mem.findScalarPos(u8, text, start, '\n').?;
    const parts = [_][]const u8{ text[0..start], typed, text[line_end..] };
    const changed = try std.mem.concat(arena, u8, &parts);
    const message = try std.json.Stringify.valueAlloc(arena, .{
        .jsonrpc = "2.0",
        .method = "textDocument/didChange",
        .params = .{
            .textDocument = .{ .uri = uri, .version = 2 },
            .contentChanges = &.{.{ .text = changed }},
        },
    }, .{});
    try session.receive(message);
    const slot = server.documents.find(uri).?;
    const index = server.stories.find(&server.documents, slot).?;
    const offset: u32 = @intCast(start + typed.len);
    const position = ranges.position_of(changed, offset, server.encoding);
    const list = try completions.find(server, index, slot, position) orelse return "-";
    var labels: std.Io.Writer.Allocating = .init(arena);
    for (list.items) |item| {
        // Of the built-ins, those that are asked for.
        const is_builtin = item.label[0] == '@' and item.label[1] != '"';
        const is_asked = typed.len > 1 and std.mem.find(u8, item.label, typed[1..]) != null;
        if (is_builtin and !is_asked) continue;
        if (labels.written().len > 0) try labels.writer.writeByte(' ');
        try labels.writer.writeAll(item.label);
    }
    return labels.written();
}

test "a completion offers what the samples have there" {
    const io = testing.io;
    const stories = [_][]const u8{ "story", "cabin", "road", "stair", "cardgame-workflow" };
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var scripts_checked: u32 = 0;
    var data_checked: u32 = 0;
    for (stories) |name| {
        const path = try std.fs.path.join(arena, &.{ samples, name });
        var folder = try std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
        defer folder.close(io);
        var session: Session = undefined;
        try session.init();
        defer session.deinit();
        try session.start();
        var walker = try folder.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            const extension = std.fs.path.extension(entry.basename);
            const is_script = std.mem.eql(u8, extension, ".krt");
            if (!is_script and !std.mem.eql(u8, extension, ".ziggy")) continue;
            const absolute = try folder.realPathFileAlloc(io, entry.path, arena);
            const text = try folder.readFileAlloc(io, entry.path, arena, .limited(file_bytes_max));
            const uri = try std.fmt.allocPrint(arena, "file://{s}", .{absolute});
            const count = try check_file(&session, arena, uri, text, is_script);
            if (is_script) scripts_checked += count else data_checked += count;
        }
    }
    try testing.expect(scripts_checked > 600);
    try testing.expect(data_checked > 25);
}

fn open(session: *Session, arena: std.mem.Allocator, uri: []const u8, text: []const u8) !void {
    const extension = std.fs.path.extension(uri);
    const language = if (std.mem.eql(u8, extension, ".krt"))
        "kreate"
    else if (std.mem.eql(u8, extension, ".ziggy")) "ziggy" else "ziggy_schema";
    try session.receive(try std.json.Stringify.valueAlloc(arena, .{
        .jsonrpc = "2.0",
        .method = "textDocument/didOpen",
        .params = .{ .textDocument = .{
            .uri = uri,
            .languageId = language,
            .version = 1,
            .text = text,
        } },
    }, .{}));
    try session.wait(200);
}

/// How many names of the file were found.
fn check_file(
    session: *Session,
    arena: std.mem.Allocator,
    uri: []const u8,
    text: []const u8,
    is_script: bool,
) !u32 {
    const server = &session.server;
    try open(session, arena, uri, text);
    const slot = server.documents.find(uri).?;
    // A language's overlay is read by a build, not by the link.
    const index = server.stories.find(&server.documents, slot) orelse return 0;
    try testing.expect(server.stories.stories[index].linked != null);
    var count: u32 = 0;
    var end: u32 = 0;
    for (0..text.len) |_| {
        const start = next_word(text, end, is_script) orelse return count;
        end = start;
        while (end < text.len and ranges.is_word_byte(text[end])) end += 1;
        server.request.reset();
        const position = ranges.position_of(text, end, server.encoding);
        const story, const name = definitions.name_at(server, index, slot, position) orelse
            continue;
        if (is_script and is_declared_at(&story, &name, text, start)) continue;
        // In a document, the fields and the cases are Ziggy's, and a key declares its item.
        if (!is_script and !is_kreates(&story, &name, text, start)) continue;
        const word = text[start..end];
        const list = try completions.find(server, index, slot, position) orelse
            return report(text, start, word, "nothing");
        const item = for (list.items) |*item| {
            if (std.mem.eql(u8, item.label, word)) break item;
        } else return report(text, start, word, "others");
        const resolved = try completions.resolve(server, item);
        // An `on` line's event is kreate's own.
        if (resolved.documentation == null and name.meaning != .answer) {
            return report(text, start, word, "no documentation");
        }
        count += 1;
    }
    unreachable;
}

/// Where the next word starts from byte `from` on, in code or in a line's text, but for the
/// handle of an actor, a string.
fn next_word(text: []const u8, from: u32, is_script: bool) ?u32 {
    for (text[from..], from..) |byte, position| {
        if (!ranges.is_word_byte(byte)) continue;
        if (is_script and position > 0 and text[position - 1] == '"') continue;
        if (position > 0 and ranges.is_word_byte(text[position - 1])) continue;
        return @intCast(position);
    }
    return null;
}

/// Whether a completion of a document has the name at `start`: a step of a path, or an item
/// that is used.
fn is_kreates(
    story: *const names.Story,
    name: *const names.Name,
    text: []const u8,
    start: u32,
) bool {
    const index = switch (name.meaning) {
        .folder => return true,
        .declaration => |index| index,
        else => return false,
    };
    // Slots are in templates.
    const is_item = story.linking.tree.declarations[index].kind == .item;
    return !is_item or (text[start - 1] == '.' and text[start - 2] == ' ');
}

/// Whether the name is the one its declaration stands at.
fn is_declared_at(
    story: *const names.Story,
    name: *const names.Name,
    text: []const u8,
    start: u32,
) bool {
    if (name.meaning != .declaration) return false;
    const declaration = story.linking.tree.declarations[name.meaning.declaration];
    if (declaration.origin != .script) return false;
    const file = story.files()[declaration.file];
    if (!std.mem.eql(u8, file.bytes, text)) return false;
    const place = declaration.place;
    const at = ranges.offset_of(text, .{ .line = place.line, .column = place.column });
    // An item is declared with its `.`.
    return at + @intFromBool(text[at] == '.') == start;
}

fn report(text: []const u8, start: u32, word: []const u8, offered: []const u8) error{Missing} {
    std.debug.print("'{s}' gets {s} after\n{s}\n", .{ word, offered, text[start -| 200..start] });
    return error.Missing;
}
