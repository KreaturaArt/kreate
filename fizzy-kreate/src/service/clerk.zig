//! The one who works at the desk (desk.zig), on a thread of the service's: it takes what fizzy
//! left there, says it to the language server as an editor would (wire.zig), and lays down what
//! the server answers. The server is made when there is a file for it, and goes when fizzy's
//! folder closes, with all its memory.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const cli = @import("kreate_cli");
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");
const Board = @import("board.zig").Board;
const Census = @import("census.zig").Census;
const Counter = @import("counter.zig").Counter;
const counter_module = @import("counter.zig");
const desk_module = @import("desk.zig");
const errands = @import("errands.zig");
const Guide = @import("guide.zig").Guide;
const outbox_module = @import("outbox.zig");
const Player = @import("player.zig").Player;
const Stand = @import("stand.zig").Stand;
const test_script = @import("test_script.zig");
const Tester = @import("tester.zig").Tester;
const wire = @import("wire.zig");

const Desk = desk_module.Desk;
const FixedBufferAllocator = std.heap.FixedBufferAllocator;
const Job = desk_module.Job;
const LogWriter = outbox_module.LogWriter;
const Outbox = outbox_module.Outbox;
const Reserved = lsp_server.Reserved;
const Server = lsp_server.Server;
const Timestamp = std.Io.Timestamp;
const Writer = std.Io.Writer;
const limits = lsp_server.limits;
/// A script is no longer than a story test.
const file_bytes_max = kreate.krtest_read.source_bytes_max;

/// Reading an answer of the server's: the longest is a file laid out, with its JSON.
const answer_arena_bytes = 16 * 1024 * 1024;

/// How a turn of the clerk's ended.
pub const Turn = union(enum) {
    worked,
    /// There was nothing to do, and there is nothing for that long, or until something is left.
    idle: ?std.Io.Duration,
    stopped,
};

/// It must stay where it is.
pub const Clerk = struct {
    desk: *Desk,
    counter: *Counter,
    stand: *Stand,
    host: *const boundary.Host,
    io: std.Io,
    /// Whether there is a server.
    is_serving: bool,
    reserved: Reserved,
    server: Server,
    /// Off in tests, whose clock is their own.
    has_file_events: bool,
    /// How much the server may take for a story.
    story_mebibytes: u32,
    outbox: Outbox,
    log: LogWriter,
    requests_count: u32,
    version: i32,
    links_count: u64,
    /// The result of the last request, until the next.
    result: ?std.json.Value,
    /// Why it was refused, or what the server said beside its result.
    said: []const u8,
    said_memory: [1024]u8,
    /// What is wrong with the stories.
    board: Board,
    player: Player,
    tester: Tester,
    census: Census,
    guide: Guide,
    job: counter_module.Job,

    room: desk_module.Room,
    message: [limits.message_bytes_max]u8,
    uri: [limits.uri_bytes_max]u8,
    news_uris: [desk_module.news_bytes_max]u8,
    answer: [desk_module.answer_bytes_max]u8 align(8),
    arena_memory: [answer_arena_bytes]u8,
    arena: FixedBufferAllocator,

    /// The memory isn't filled, as the desk's isn't.
    pub fn init(
        clerk: *Clerk,
        desk: *Desk,
        counter: *Counter,
        stand: *Stand,
        host: *const boundary.Host,
    ) void {
        clerk.desk = desk;
        clerk.counter = counter;
        clerk.stand = stand;
        clerk.said = "";
        clerk.board.init();
        clerk.host = host;
        clerk.io = desk.io;
        clerk.player.init(desk.io);
        clerk.tester.init(desk.io);
        clerk.census.init(desk.io);
        clerk.guide.init(desk.io);
        clerk.is_serving = false;
        clerk.has_file_events = true;
        clerk.story_mebibytes = limits.story_mebibytes_default;
        clerk.log.init(host);
        clerk.requests_count = 0;
        clerk.version = 0;
        clerk.links_count = 0;
        clerk.result = null;
        clerk.arena = .init(&clerk.arena_memory);
    }

    pub fn deinit(clerk: *Clerk) void {
        clerk.close_server();
        clerk.player.deinit();
        clerk.tester.deinit();
    }

    /// Works until the desk says to stop: what the service's thread does.
    pub fn work(clerk: *Clerk) void {
        const io = clerk.io;
        while (true) {
            clerk.desk.left.reset();
            switch (clerk.take_turn(.now(io, .awake))) {
                .worked => {},
                .stopped => return,
                .idle => |patience| {
                    const timeout: std.Io.Timeout = if (patience) |duration|
                        .{ .duration = .{ .raw = duration, .clock = .awake } }
                    else
                        .none;
                    // Either way there is something to do.
                    clerk.desk.left.waitTimeout(io, timeout) catch {};
                },
            }
        }
    }

    /// Does the next thing there is to do.
    pub fn take_turn(clerk: *Clerk, now: Timestamp) Turn {
        clerk.arena.reset();
        switch (clerk.desk.take(&clerk.room)) {
            .stop => return .stopped,
            .nothing => return clerk.take_errand(now),
            .leave => clerk.close_server(),
            .close => |path| if (clerk.is_serving) clerk.close_file(path, now),
            .text => |*text| if (clerk.open_server(now)) clerk.send_text(text, now),
            .news => |*news| {
                // The lessons are on the disk, whether a file of theirs is open or not.
                clerk.guide.hear();
                if (clerk.is_serving) clerk.send_news(news, now);
            },
            .question => |*question| {
                // Only what the server knows is asked about.
                assert(clerk.is_serving);
                if (clerk.answer_to(question, now)) |bytes| {
                    clerk.desk.answer_taken(.found, bytes);
                } else clerk.desk.answer_taken(.nothing, "");
                clerk.host.wake();
            },
        }
        clerk.note_links();
        return .worked;
    }

    /// Does what waits on the stand and at the counter, now that the server knows every text
    /// there is.
    fn take_errand(clerk: *Clerk, now: Timestamp) Turn {
        if (clerk.stand.take()) |play| {
            if (play.order.is_of_tests()) {
                clerk.tester.obey(play);
            } else if (play.order == .count) {
                clerk.census.obey(play);
            } else if (play.order == .guide) {
                clerk.guide.obey(play);
            } else if (play.order == .open and test_script.is_test(play.words.slice())) {
                clerk.open_by_test(play, now);
            } else clerk.player.take_order(clerk, play);
            clerk.host.wake();
            return .worked;
        }
        if (clerk.counter.take(&clerk.job)) |errand| {
            errands.run(clerk, errand, &clerk.job, now);
            clerk.note_links();
            clerk.host.wake();
            return .worked;
        }
        if (!clerk.is_serving) {
            return if (clerk.guide_lesson() or clerk.test_story()) .worked else .{ .idle = null };
        }
        clerk.server.tick(now) catch unreachable;
        clerk.read_messages();
        clerk.note_links();
        if (clerk.player.follow(clerk)) {
            clerk.host.wake();
            return .worked;
        }
        if (clerk.board.is_new) {
            clerk.board.show(clerk, now);
            clerk.host.wake();
            return .worked;
        }
        if (clerk.guide_lesson() or clerk.count_story() or clerk.test_story()) return .worked;
        return .{ .idle = clerk.server.wait(now) };
    }

    /// Has the player play the story of a story test, by one of its scripts. The server knows a
    /// story by an open file, and keeps it when that is closed: the script is open for that long,
    /// unless the writer has it open.
    fn open_by_test(clerk: *Clerk, play: *const boundary.Play, now: Timestamp) void {
        assert(play.order == .open);
        if (!clerk.open_server(now)) return;
        var buffer: test_script.Buffer = undefined;
        const path = test_script.find(clerk.io, play.words.slice(), &buffer) orelse
            return clerk.player.take_order(clerk, play);
        const script: boundary.Play = .{ .order = .open, .words = .of(path) };
        const uri = clerk.uri_of(path) orelse return;
        if (clerk.server.documents.find(uri) != null) {
            return clerk.player.take_order(clerk, &script);
        }
        const gpa = std.heap.smp_allocator;
        const limit: std.Io.Limit = .limited(file_bytes_max);
        const text = std.Io.Dir.cwd().readFileAlloc(clerk.io, path, gpa, limit) catch
            return clerk.player.take_order(clerk, play);
        defer gpa.free(text);
        clerk.send_text(&.{ .path = path, .text = text, .is_first = true }, now);
        clerk.player.take_order(clerk, &script);
        clerk.close_file(path, now);
    }

    /// Runs one of the story's tests, if one is to run; whether there was something to do.
    fn test_story(clerk: *Clerk) bool {
        const tester = &clerk.tester;
        const player = &clerk.player;
        const link = if (player.is_up_to_date(clerk)) player.link else null;
        const has_stepped = tester.take_step(player.story_path(), link);
        if (!tester.is_new) return has_stepped;
        const tests = tester.show(clerk.stand.start_tests());
        clerk.stand.finish_tests(&tests);
        clerk.host.wake();
        return true;
    }

    /// Counts the story's words, if somebody looks at them and they changed; whether it did.
    fn count_story(clerk: *Clerk) bool {
        const census = &clerk.census;
        const player = &clerk.player;
        const code = player.language();
        const link = if (player.is_up_to_date(clerk)) player.link else null;
        if (!census.is_due(link, code)) return false;
        const memory = clerk.stand.start_numbers();
        const numbers = census.count(player.story_path(), link.?, code, memory);
        clerk.stand.finish_numbers(&numbers);
        clerk.host.wake();
        return true;
    }

    /// Checks the tour's lesson, if something changed since; whether it did.
    fn guide_lesson(clerk: *Clerk) bool {
        const links_count = if (clerk.is_serving) clerk.server.links_count else 0;
        if (!clerk.guide.is_due(links_count)) return false;
        const memory = clerk.stand.start_lesson();
        const lesson = clerk.guide.check(clerk.open_files(), links_count, memory);
        clerk.stand.finish_lesson(&lesson);
        clerk.host.wake();
        return true;
    }

    /// The texts that fizzy has open, by their paths on the disk, for the turn.
    fn open_files(clerk: *Clerk) []const cli.OpenFile {
        if (!clerk.is_serving) return &.{};
        const documents = &clerk.server.documents;
        const files = clerk.arena.allocator().alloc(cli.OpenFile, documents.count()) catch
            return &.{};
        var count: u32 = 0;
        for (documents.documents, 0..) |document, index| {
            if (!document.is_open) continue;
            const slot: u32 = @intCast(index);
            const path = documents.path_of(slot) orelse continue;
            const text = documents.text_of(slot) orelse continue;
            files[count] = .{ .path = path, .bytes = text };
            count += 1;
        }
        assert(count <= files.len);
        return files[0..count];
    }

    /// Whether there is a server now.
    fn open_server(clerk: *Clerk, now: Timestamp) bool {
        if (clerk.is_serving) return true;
        clerk.reserved = clerk.reserve() orelse {
            clerk.desk.give_up();
            return false;
        };
        const budget = clerk.reserved.budget();
        clerk.outbox.init(clerk);
        clerk.server = .init(
            &budget,
            .of_process(clerk.io),
            &clerk.outbox.writer,
            &clerk.log.writer,
        );
        clerk.server.stories.watch_options.events = clerk.has_file_events;
        clerk.links_count = 0;
        clerk.is_serving = true;
        const id = clerk.next_id();
        clerk.send(wire.write_initialize, .{id}, now);
        clerk.send(wire.write_initialized, .{}, now);
        return true;
    }

    /// The server's memory, with less for a story where the system refuses more: Windows counts
    /// all of it, used or not.
    fn reserve(clerk: *Clerk) ?Reserved {
        var mebibytes = clerk.story_mebibytes;
        while (mebibytes >= limits.story_mebibytes_min) : (mebibytes /= 2) {
            const reserved = Reserved.init(mebibytes) catch continue;
            if (mebibytes < clerk.story_mebibytes) {
                clerk.say("the system gives no more than {d} MiB for a story", .{mebibytes});
            }
            return reserved;
        }
        clerk.say("the system doesn't give the language server its memory", .{});
        return null;
    }

    fn close_server(clerk: *Clerk) void {
        if (!clerk.is_serving) return;
        clerk.server.deinit();
        clerk.reserved.deinit();
        clerk.is_serving = false;
        clerk.board.init();
        clerk.board.show_nothing(clerk);
        clerk.player.lose_server(clerk);
    }

    fn say(clerk: *Clerk, comptime format: []const u8, arguments: anytype) void {
        clerk.log.writer.print(format ++ "\n", arguments) catch unreachable;
        clerk.log.writer.flush() catch unreachable;
    }

    pub fn next_id(clerk: *Clerk) u32 {
        clerk.requests_count +%= 1;
        return clerk.requests_count;
    }

    /// Has the server take a message that `write` writes, and reads what it sends.
    pub fn send(clerk: *Clerk, comptime write: anytype, arguments: anytype, now: Timestamp) void {
        assert(clerk.is_serving);
        var writer: Writer = .fixed(&clerk.message);
        @call(.auto, write, .{&writer} ++ arguments) catch {
            return clerk.say("a message is too long for the language server", .{});
        };
        clerk.result = null;
        clerk.said = "";
        // Neither the outbox nor the log ever fails.
        clerk.server.receive(writer.buffered(), now) catch unreachable;
        clerk.read_messages();
    }

    fn read_messages(clerk: *Clerk) void {
        clerk.outbox.read_all();
        assert(clerk.outbox.writer.end == 0);
    }

    /// Takes a message of the server's.
    pub fn hear(clerk: *Clerk, json: []const u8) void {
        const arena = clerk.arena.allocator();
        // What it sends of itself is read, and gone.
        const before = clerk.arena.end_index;
        const head = wire.read_head(arena, json) orelse return;
        if (head.id != null and head.method == null) {
            if (head.id != clerk.requests_count) return;
            clerk.result = head.result;
            if (head.@"error") |refusal| clerk.keep_said(refusal.message);
            return;
        }
        defer clerk.arena.end_index = before;
        const method = head.method orelse return;
        if (std.mem.eql(u8, method, "window/showMessage")) {
            const params = head.params orelse return;
            const text = wire.read_message(arena, params) orelse return;
            clerk.keep_said(text);
            clerk.say("{s}", .{text});
        } else if (std.mem.eql(u8, method, "textDocument/publishDiagnostics")) {
            const params = head.params orelse return;
            const list = wire.read(wire.Published, arena, params) orelse return;
            clerk.board.put(list.uri, list.diagnostics.len > 0, json);
        }
    }

    fn keep_said(clerk: *Clerk, text: []const u8) void {
        const len = @min(text.len, clerk.said_memory.len);
        @memcpy(clerk.said_memory[0..len], text[0..len]);
        clerk.said = clerk.said_memory[0..len];
    }

    /// Tells fizzy's thread that a story linked, as there may be more to say now.
    fn note_links(clerk: *Clerk) void {
        if (!clerk.is_serving or clerk.server.links_count == clerk.links_count) return;
        clerk.links_count = clerk.server.links_count;
        clerk.board.is_new = true;
        clerk.desk.count_link();
        clerk.host.wake();
    }

    /// The URI of `path`, until the next. Null for a path that has none.
    pub fn uri_of(clerk: *Clerk, path: []const u8) ?[]const u8 {
        var writer: Writer = .fixed(&clerk.uri);
        wire.write_uri(&writer, path) catch return null;
        return writer.buffered();
    }

    fn send_text(clerk: *Clerk, text: *const Job.Text, now: Timestamp) void {
        const uri = clerk.uri_of(text.path) orelse return;
        clerk.version +%= 1;
        const version = clerk.version;
        if (text.is_first) {
            clerk.send(wire.write_open, .{ uri, version, text.text }, now);
        } else clerk.send(wire.write_change, .{ uri, version, text.text }, now);
    }

    fn close_file(clerk: *Clerk, path: []const u8, now: Timestamp) void {
        const uri = clerk.uri_of(path) orelse return;
        clerk.send(wire.write_close, .{uri}, now);
    }

    /// Says which files changed. For any at all the server looks everywhere by itself, once a
    /// second.
    fn send_news(clerk: *Clerk, news: *const Job.News, now: Timestamp) void {
        const changes_max = limits.watched_files_max;
        var changes: [changes_max]wire.Change = undefined;
        var count: u32 = 0;
        var uris: Writer = .fixed(&clerk.news_uris);
        clerk.census.hear();
        var paths = std.mem.splitScalar(u8, news.paths, '\n');
        while (paths.next()) |path| {
            if (path.len == 0 or count == changes_max) break;
            clerk.player.hear(path);
            clerk.tester.hear(path);
            const start = uris.end;
            wire.write_uri(&uris, path) catch break;
            changes[count] = .{ .uri = uris.buffered()[start..] };
            count += 1;
        }
        if (count == 0) clerk.tester.hear_any();
        const named: []const wire.Change = changes[0..count];
        if (count > 0) clerk.send(wire.write_changes, .{named}, now);
    }

    /// What there is to say to a question, as the bytes for the desk.
    fn answer_to(clerk: *Clerk, question: *const Job.Question, now: Timestamp) ?[]const u8 {
        const uri = clerk.uri_of(question.path) orelse return null;
        // The desk only has questions about the text that was sent last.
        const slot = clerk.server.documents.find(uri) orelse return null;
        const text = clerk.server.documents.text_of(slot) orelse return null;
        assert(std.hash.Wyhash.hash(0, text) == question.key.hash);
        const offset = question.key.offset;
        const position = wire.position_of(text, name_meant(text, offset));
        const arena = clerk.arena.allocator();
        const id = clerk.next_id();
        switch (question.kind) {
            .hover => {
                const method = "textDocument/hover";
                clerk.send(wire.write_question, .{ id, method, uri, position }, now);
                return wire.read_hover(arena, clerk.result orelse return null);
            },
            .definition => {
                const method = "textDocument/definition";
                clerk.send(wire.write_question, .{ id, method, uri, position }, now);
                const result = clerk.result orelse return null;
                const location = wire.read_location(arena, result) orelse return null;
                return wire.pack_location(&location, &clerk.answer);
            },
            .layout => {
                clerk.send(wire.write_formatting, .{ id, uri }, now);
                return wire.read_layout(arena, clerk.result orelse return null);
            },
            .completion => return clerk.complete(id, uri, text, offset, now),
        }
    }

    fn complete(
        clerk: *Clerk,
        id: u32,
        uri: []const u8,
        text: []const u8,
        offset: u32,
        now: Timestamp,
    ) ?[]const u8 {
        const reason = reason_at(text, offset) orelse return null;
        const trigger: ?[]const u8 = switch (reason) {
            .word => null,
            .sign => text[offset - 1 ..][0..1],
        };
        const position = wire.position_of(text, offset);
        clerk.send(wire.write_completion, .{ id, uri, position, trigger }, now);
        const arena = clerk.arena.allocator();
        const all = wire.read_items(arena, clerk.result orelse return null) orelse return null;
        const chosen = choose(all, text, offset);
        if (chosen.len == 0) return null;
        // fizzy shows what an item means beside the list, so all of them are asked for at once.
        for (chosen) |*item| {
            if (item.documentation != null or item.data == null) continue;
            clerk.send(wire.write_resolve, .{ clerk.next_id(), item }, now);
            const result = clerk.result orelse continue;
            const documentation = wire.read_documentation(arena, result) orelse continue;
            item.documentation = .{ .value = documentation };
        }
        const bytes = clerk.answer[0..desk_module.completion_bytes_max];
        return wire.pack_items(chosen, text, bytes);
    }
};

/// The name in `text` that a question at `offset` is about. fizzy asks at the start of what has
/// one colour, which a path is, and one points at a path for what it leads to: for `trust` in
/// `mara.trust`, not for `mara`.
pub fn name_meant(text: []const u8, offset: u32) u32 {
    assert(offset <= text.len);
    if (offset > 0 and is_in_path(text[offset - 1])) return offset;
    var name = offset;
    for (text[offset..], offset..) |byte, position| {
        if (!is_in_path(byte)) break;
        const follows = position + 1 < text.len and text[position + 1] != '.';
        if (byte == '.' and follows and is_in_path(text[position + 1])) {
            name = @intCast(position + 1);
        }
    }
    return name;
}

fn is_in_path(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_' or byte == '.';
}

const Reason = enum { word, sign };

/// Why an editor would ask for a completion once the cursor is at `offset`: a word goes on
/// there, or one of the signs was typed after which the server has something to offer. fizzy
/// asks at every place, and a list over a finished line would take the Enter key.
fn reason_at(text: []const u8, offset: u32) ?Reason {
    assert(offset <= text.len);
    if (offset == 0) return null;
    return switch (text[offset - 1]) {
        'a'...'z', 'A'...'Z', '0'...'9', '_' => .word,
        '.', ':', '=', '@', '(', '#', '"', ' ', '{' => .sign,
        else => null,
    };
}

/// The items that what is typed could become, those that start with it before the others,
/// otherwise in the server's order. None once all of the only one is there.
fn choose(items: []wire.Item, text: []const u8, offset: u32) []wire.Item {
    if (items.len == 0) return items;
    const start = wire.offset_of(text, items[0].textEdit.range.start) orelse return items[0..0];
    if (start > offset) return items[0..0];
    const typed = text[start..offset];
    var kept: u32 = 0;
    for (items) |item| {
        if (!lsp_server.matches(item.label, typed)) continue;
        items[kept] = item;
        kept += 1;
    }
    std.mem.sort(wire.Item, items[0..kept], typed, starts_sooner);
    if (kept == 1 and std.mem.eql(u8, items[0].label, typed)) return items[0..0];
    return items[0..@min(kept, boundary.items_max)];
}

fn starts_sooner(typed: []const u8, a: wire.Item, b: wire.Item) bool {
    const a_starts = std.ascii.startsWithIgnoreCase(a.label, typed);
    const b_starts = std.ascii.startsWithIgnoreCase(b.label, typed);
    return a_starts and !b_starts;
}

test "a path's start means its last name" {
    const text = "if mara.trust > 1: harbour. a";
    const cases = [_]struct { u32, u32 }{
        .{ 3, 8 },   .{ 4, 4 },   .{ 8, 8 },   .{ 0, 0 },
        .{ 2, 2 },   .{ 19, 19 }, .{ 26, 26 }, .{ 29, 29 },
        .{ 28, 28 },
    };
    for (cases) |case| try std.testing.expectEqual(case[1], name_meant(text, case[0]));
}

test "a completion is asked for in a word and after a sign" {
    const text = "-> har\nTide. ";
    try std.testing.expectEqual(null, reason_at(text, 0));
    try std.testing.expectEqual(null, reason_at(text, 2));
    try std.testing.expectEqual(.sign, reason_at(text, 3));
    try std.testing.expectEqual(.word, reason_at(text, 6));
    try std.testing.expectEqual(null, reason_at(text, 7));
    try std.testing.expectEqual(.sign, reason_at(text, 12));
}

test "what starts with the typed letters comes first" {
    const place: wire.Position = .{ .line = 0, .character = 0 };
    const text = "ar";
    const edit: @FieldType(wire.Item, "textEdit") = .{
        .range = .{ .start = place, .end = .{ .line = 0, .character = 2 } },
        .newText = "",
    };
    var items = [_]wire.Item{
        .{ .label = "harbour", .textEdit = edit },
        .{ .label = "Ark", .textEdit = edit },
        .{ .label = "fair", .textEdit = edit },
        .{ .label = "arch", .textEdit = edit },
        .{ .label = "bay", .textEdit = edit },
    };
    const chosen = choose(&items, text, 2);
    const expected = [_][]const u8{ "Ark", "arch", "harbour", "fair" };
    try std.testing.expectEqual(expected.len, chosen.len);
    for (expected, chosen) |label, item| {
        try std.testing.expectEqualStrings(label, item.label);
    }
    var alone = [_]wire.Item{.{ .label = "ar", .textEdit = edit }};
    try std.testing.expectEqual(0, choose(&alone, text, 2).len);
}
