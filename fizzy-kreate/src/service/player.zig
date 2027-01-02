//! Plays one session of a story (spec §11.4.5, §11.6.3), on the service's thread: after each
//! link of the language server's that worked, the files as it linked them are linked for the
//! player (stage.zig), and the session is played again on them. A story with errors leaves the
//! last good one, and its first error is told. It does what fizzy leaves on the stand
//! (stand.zig), and lays the scene (scene.zig) there.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const Asks = @import("asks.zig").Asks;
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const Clerk = @import("clerk.zig").Clerk;
const events = @import("events.zig");
const Marks = @import("marks.zig").Marks;
const scene_module = @import("scene.zig");
const stage = @import("stage.zig");
const path_bytes_max = @import("desk.zig").path_bytes_max;
const Watches = @import("watches.zig").Watches;

const Console = kreate.console.Console;
const Link = stage.Link;
const Play = boundary.Play;
const PlayState = boundary.PlayState;
const Take = stage.Take;
const Writer = std.Io.Writer;
const play_again = kreate.console_replay.play_again;

/// The longest code of a language.
const code_bytes_max = 16;
/// Of what there is to say of a language's files, the first lines.
const pack_remarks_max = 20;

const too_long_text = "the session is too long to be played again: begin anew";

/// Why the story that plays is an older one, or why none plays, and where that is.
const Trouble = struct {
    text_memory: [512]u8,
    text_len: u32,
    path_memory: [2 * path_bytes_max]u8,
    path_len: u32,
    line: u32,
    column: u32,

    fn clear(trouble: *Trouble) void {
        trouble.text_len = 0;
        trouble.path_len = 0;
        trouble.line = 0;
        trouble.column = 0;
    }

    /// Long ones are cut.
    fn set(trouble: *Trouble, said: []const u8) void {
        assert(said.len > 0);
        trouble.clear();
        var len = @min(said.len, trouble.text_memory.len);
        if (len < said.len) while (len > 0 and said[len] & 0xc0 == 0x80) : (len -= 1) {};
        @memcpy(trouble.text_memory[0..len], said[0..len]);
        trouble.text_len = @intCast(len);
    }

    /// Empty without one.
    pub fn text(trouble: *const Trouble) []const u8 {
        return trouble.text_memory[0..trouble.text_len];
    }

    /// Empty for what stands nowhere.
    pub fn path(trouble: *const Trouble) []const u8 {
        return trouble.path_memory[0..trouble.path_len];
    }
};

/// It must stay where it is.
pub const Player = struct {
    io: std.Io,
    /// The file whose story is to play; empty for none.
    asked_memory: [path_bytes_max]u8,
    asked_len: u32,
    /// The story's folder, once the server knows it, and after it the script of a story of one
    /// file. The server writes paths with `/`.
    place_memory: [2 * path_bytes_max]u8,
    root_len: u32,
    script_len: u32,
    /// The server's link that was looked at last.
    link_seen: ?u64,
    /// What plays: both or none.
    link: ?*Link,
    take: ?*Take,
    /// How many links it made, which numbers them.
    links_count: u64,
    asks: Asks,
    watches: Watches,
    trouble: Trouble,
    /// Of the last scene.
    number: u64,
    replays_count: u32,
    /// What each playing of the session begins with, and which isn't a part of it: the seed of
    /// the random numbers, and the language, empty for the one the story is written in.
    seed: ?i32,
    language_memory: [code_bytes_max]u8,
    language_len: u32,
    /// What to begin with once the story links for the first time: an order without its words,
    /// which are in the memory, or null for the story's start.
    opening: ?Play,
    opening_memory: [boundary.opening_bytes_max]u8,
    marks: Marks,
    session: kreate.session.Session,
    page: kreate.page.Page,
    /// The console's text, which the page has as rows.
    nowhere: Writer.Discarding,

    /// The memory isn't filled.
    pub fn init(player: *Player, io: std.Io) void {
        player.io = io;
        player.link = null;
        player.take = null;
        player.links_count = 0;
        player.asks.init();
        player.watches.init();
        player.number = 0;
        player.replays_count = 0;
        player.nowhere = .init(&.{});
        player.forget();
    }

    fn forget(player: *Player) void {
        player.asked_len = 0;
        player.root_len = 0;
        player.script_len = 0;
        player.link_seen = null;
        if (player.take) |take| take.strike();
        if (player.link) |link| link.close();
        player.take = null;
        player.link = null;
        player.asks.forget();
        player.watches.clear();
        player.trouble.clear();
        player.opening = null;
        player.seed = null;
        player.language_len = 0;
        player.marks.clear();
        player.session.init();
        player.page.clear();
    }

    pub fn deinit(player: *Player) void {
        player.forget();
        player.asks.deinit();
        player.watches.deinit();
    }

    /// Does an order of the writer's.
    pub fn take_order(player: *Player, clerk: *Clerk, play: *const Play) void {
        assert(!play.order.is_of_tests());
        player.obey(clerk, play);
        player.show(clerk);
    }

    /// Plays the session again if the story was linked, or says why it can't.
    pub fn follow(player: *Player, clerk: *Clerk) bool {
        if (!player.is_behind(clerk)) return false;
        player.show(clerk);
        return true;
    }

    /// Reads the languages' files again if the one at `path` is one of them, which changed.
    pub fn hear(player: *Player, path: []const u8) void {
        if (player.language_len == 0 or player.root_len == 0) return;
        var buffer: [2 * path_bytes_max]u8 = undefined;
        const folder = board.join(&buffer, player.root(), "l10n") orelse return;
        if (std.mem.startsWith(u8, path, folder)) player.link_seen = null;
    }

    /// Forgets the story, whose server is gone.
    pub fn lose_server(player: *Player, clerk: *Clerk) void {
        if (player.asked_len == 0) return;
        player.forget();
        player.show(clerk);
    }

    fn show(player: *Player, clerk: *Clerk) void {
        player.number += 1;
        if (player.take) |take| {
            player.asks.prepare(player.link.?, take.story_of());
            player.watches.read_all(player.link.?, take.story_of());
        }
        const scene = scene_module.make(player, clerk.stand.start());
        clerk.stand.finish(&scene);
    }

    fn obey(player: *Player, clerk: *Clerk, play: *const Play) void {
        const words = play.words.slice();
        if (play.order == .open) {
            player.open(clerk, words);
            _ = player.is_behind(clerk);
            return;
        }
        if (play.order == .close) return player.forget();
        if (play.order == .watch) return player.watch(words, play.number != 0);
        const take = player.take orelse return player.postpone(play);
        player.marks.clear();
        take.changes.remember(player.link.?.facts, take.story_of());
        defer if (player.take == take) {
            take.changes.compare(player.link.?.facts, take.story_of());
        };
        // The writer saw another scene than there is now.
        const is_late = play.seen != player.number;
        switch (play.order) {
            .open, .close, .watch, .run_tests, .run_tests_always, .count, .guide => unreachable,
            .restart => player.restart(),
            .back_to => if (!is_late) player.go_back(play.number),
            .pick => if (!is_late) {
                var buffer: [16]u8 = undefined;
                const line = std.fmt.bufPrint(&buffer, "pick {d}", .{play.number}) catch
                    unreachable;
                _ = take.console.run_line(line) catch unreachable;
            },
            .command => player.type_command(words),
            .begin => player.begin_with(words),
            .begin_at => player.begin_at(words, play.number),
            .begin_test => player.begin_test(words),
            .speak => player.speak(words),
            .seed => player.set_seed(@bitCast(play.number)),
        }
    }

    // Which story.

    /// Plays the story of the file at `path`, unless it does already.
    fn open(player: *Player, clerk: *Clerk, path: []const u8) void {
        if (path.len == 0 or path.len > path_bytes_max) return;
        if (std.mem.eql(u8, path, player.asked_memory[0..player.asked_len])) return;
        if (player.root_len > 0) {
            if (story_of(clerk, path)) |index| {
                const story = &clerk.server.stories.stories[index];
                if (story.place.equals(.{ .root = player.root(), .script = player.script() })) {
                    return;
                }
            }
        }
        player.forget();
        @memcpy(player.asked_memory[0..path.len], path);
        player.asked_len = @intCast(path.len);
    }

    /// The server's story of the open file at `path`.
    fn story_of(clerk: *Clerk, path: []const u8) ?u32 {
        if (!clerk.is_serving) return null;
        const server = &clerk.server;
        const uri = clerk.uri_of(path) orelse return null;
        const slot = server.documents.find(uri) orelse return null;
        return server.stories.find(&server.documents, slot);
    }

    /// The server's story that plays, if it is open.
    fn find_story(player: *Player, clerk: *Clerk) ?u32 {
        if (player.root_len == 0) {
            const index = story_of(clerk, player.asked_memory[0..player.asked_len]) orelse
                return null;
            const place = clerk.server.stories.stories[index].place;
            const name = place.script orelse "";
            if (place.root.len + name.len > player.place_memory.len) return null;
            @memcpy(player.place_memory[0..place.root.len], place.root);
            @memcpy(player.place_memory[place.root.len..][0..name.len], name);
            player.root_len = @intCast(place.root.len);
            player.script_len = @intCast(name.len);
            return index;
        }
        const stories = &clerk.server.stories;
        for (&stories.stories, stories.is_open, 0..) |*story, is_open, index| {
            if (!is_open) continue;
            if (story.place.equals(.{ .root = player.root(), .script = player.script() })) {
                return @intCast(index);
            }
        }
        return null;
    }

    /// The story's folder, with a `/` at its end.
    pub fn root(player: *const Player) []const u8 {
        return player.place_memory[0..player.root_len];
    }

    fn script(player: *const Player) ?[]const u8 {
        if (player.script_len == 0) return null;
        return player.place_memory[player.root_len..][0..player.script_len];
    }

    /// The story's folder or its one script; empty while it isn't known.
    pub fn story_path(player: *const Player) []const u8 {
        return player.place_memory[0 .. player.root_len + player.script_len];
    }

    pub fn state(player: *const Player) PlayState {
        if (player.asked_len == 0) return .closed;
        const take = player.take orelse return .waiting;
        const story = take.story_of();
        if (story.waiting_use() != null) return .use;
        return if (story.run.waiting) .menu else .idle;
    }

    // What the server linked.

    /// Whether the link is the story as it is written by now.
    pub fn is_up_to_date(player: *Player, clerk: *Clerk) bool {
        if (player.link == null or player.trouble.text_len > 0) return false;
        if (!clerk.is_serving) return false;
        const index = player.find_story(clerk) orelse return false;
        return clerk.server.stories.stories[index].changed_at == null;
    }

    /// Whether there is another link to play or another trouble to tell, which is done.
    fn is_behind(player: *Player, clerk: *Clerk) bool {
        if (player.asked_len == 0 or !clerk.is_serving) return false;
        const index = player.find_story(clerk) orelse {
            if (player.root_len > 0) return false;
            return player.tell("the file isn't one of a story's");
        };
        const story = &clerk.server.stories.stories[index];
        const last = story.last orelse {
            if (!story.is_said_too_big) return false;
            return player.tell("the story needs more memory than the language server gives it");
        };
        if (player.link_seen == last.number) return false;
        player.link_seen = last.number;
        if (last.worked()) {
            player.play_files(last.entries);
        } else player.tell_error(last);
        return true;
    }

    /// Whether that is news.
    fn tell(player: *Player, text: []const u8) bool {
        if (std.mem.eql(u8, player.trouble.text(), text)) return false;
        player.trouble.set(text);
        return true;
    }

    /// Tells the first error of the server's link.
    fn tell_error(player: *Player, last: anytype) void {
        assert(!last.worked());
        const trouble = &player.trouble;
        const first = &last.imported.sink.list()[0];
        trouble.set(first.message);
        for (last.entries) |entry| {
            if (!std.mem.eql(u8, entry.path, first.path)) continue;
            const path = board.join(&trouble.path_memory, player.root(), entry.path) orelse
                return;
            trouble.path_len = @intCast(path.len);
            const place = first.place orelse return;
            trouble.line = place.line - 1;
            const line = @import("files.zig").line_of(entry.bytes, trouble.line);
            trouble.column = stage.byte_of_column(line, place.column);
            return;
        }
    }

    fn tell_failure(player: *Player, failure: stage.Error) void {
        player.trouble.set(switch (failure) {
            error.OutOfMemory => "there is no memory to play the story",
            error.StoryBroken => "the story can't begin: one of its starting values fails",
        });
    }

    /// Plays the session again on the story of `files`, or begins one.
    fn play_files(player: *Player, files: []const kreate.File) void {
        if (player.session.full) return player.trouble.set(too_long_text);
        const link = Link.link_files(
            player.io,
            player.story_path(),
            files,
            player.links_count + 1,
        ) catch |failure| {
            return player.tell_failure(failure);
        };
        const take = player.new_take(link) catch |failure| {
            link.close();
            return player.tell_failure(failure);
        };
        player.links_count += 1;
        player.trouble.clear();
        if (player.take) |old| {
            player.marks.remember(&player.page, old.story_of());
            old.strike();
            player.link.?.close();
            player.link = link;
            player.take = take;
            const is_replay = player.commands_count() > 0;
            player.replay(0);
            if (!is_replay) return;
            player.marks.is_fresh = true;
            player.replays_count +%= 1;
        } else {
            player.link = link;
            player.take = take;
            player.page.clear();
            player.dress();
            player.open_session();
        }
    }

    /// Keeps the order of where to begin for when there is a story to play.
    fn postpone(player: *Player, play: *const Play) void {
        if (player.asked_len == 0) return;
        switch (play.order) {
            .begin, .begin_at, .begin_test => {},
            else => return,
        }
        const words = play.words.slice();
        @memcpy(player.opening_memory[0..words.len], words);
        player.opening = play.*;
        player.opening.?.words = .of(player.opening_memory[0..words.len]);
    }

    fn open_session(player: *Player) void {
        const play = player.opening orelse return player.begin();
        player.opening = null;
        switch (play.order) {
            .begin => player.begin_with(play.words.slice()),
            .begin_at => player.begin_at(play.words.slice(), play.number),
            .begin_test => player.begin_test(play.words.slice()),
            else => unreachable,
        }
    }

    /// Plays the session on the fresh story, but for its last turns, or begins one where there
    /// is none, as there may have been no area to start in.
    fn replay(player: *Player, turns_fewer: u32) void {
        player.page.clear();
        player.dress();
        if (player.commands_count() == 0) return player.begin();
        play_again(player.take.?.console, turns_fewer, .all) catch unreachable;
    }

    /// Of the session, with those that wait.
    fn commands_count(player: *const Player) u32 {
        return player.session.played + player.session.waiting_count();
    }

    /// Gives the fresh story its seed and its language.
    fn dress(player: *Player) void {
        const console = player.take.?.console;
        assert(player.page.rows_count == 0);
        {
            console.session = null;
            console.page = null;
            defer console.session = &player.session;
            defer console.page = &player.page;
            var buffer: [32]u8 = undefined;
            if (player.seed) |seed| {
                const line = std.fmt.bufPrint(&buffer, "seed {d}", .{seed}) catch unreachable;
                _ = console.run_line(line) catch unreachable;
            }
            const code = player.language();
            if (code.len > 0) {
                const line = std.fmt.bufPrint(&buffer, "language {s}", .{code}) catch
                    unreachable;
                _ = console.run_line(line) catch unreachable;
            }
        }
        if (player.language_len == 0) return;
        var said = std.mem.tokenizeScalar(u8, player.link.?.said.written(), '\n');
        for (0..pack_remarks_max) |_| console.remark(said.next() orelse return);
    }

    pub fn language(player: *const Player) []const u8 {
        return player.language_memory[0..player.language_len];
    }

    fn new_take(player: *Player, link: *Link) stage.Error!*Take {
        player.watches.is_fresh = true;
        return Take.set_up(link, &.{
            .io = player.io,
            .path = player.story_path(),
            .session = &player.session,
            .page = &player.page,
            .follower = .{ .context = player, .acted = follow_command },
            .out = &player.nowhere.writer,
        });
    }

    // What the writer does.

    /// A fresh story of the same link; false if there is none.
    fn renew(player: *Player) bool {
        const take = player.new_take(player.link.?) catch |failure| {
            player.tell_failure(failure);
            return false;
        };
        player.take.?.strike();
        player.take = take;
        return true;
    }

    /// Begins anew at the story's start; where it has none, at the session's own.
    fn restart(player: *Player) void {
        var buffer: [kreate.console.start_command_bytes_max]u8 = undefined;
        const story = player.take.?.console.runner.story;
        const has_start = kreate.console.start_command(story, &buffer) != null;
        if (!has_start and !player.session.full and player.session.turns_count() > 1) {
            return player.go_back(1);
        }
        if (player.clear_session()) player.begin();
    }

    /// Whether there is a fresh story, and a session without commands.
    fn clear_session(player: *Player) bool {
        // A change may have waited for a session that can be played again.
        if (player.session.full) player.link_seen = null;
        if (!player.renew()) return false;
        player.session.init();
        player.page.clear();
        player.dress();
        return true;
    }

    /// Begins anew with the commands `lines`, a line each.
    fn begin_with(player: *Player, lines: []const u8) void {
        if (!player.clear_session()) return;
        var commands = std.mem.tokenizeScalar(u8, lines, '\n');
        while (commands.next()) |line| _ = player.type_line(line);
    }

    /// Begins anew with the commands `lines` of a story test, up to one that can't be done. A test
    /// begins with a fresh story, so without the writer's seed and language.
    fn begin_test(player: *Player, lines: []const u8) void {
        player.seed = null;
        player.language_len = 0;
        var commands = std.mem.tokenizeScalar(u8, lines, '\n');
        while (commands.peek()) |line| {
            // Later ones are for what comes after them, and not the whole session's.
            if (!player.take_setting(line)) break;
            _ = commands.next();
        }
        if (!player.clear_session()) return;
        while (commands.next()) |line| {
            if (player.type_line(line) != .refused) continue;
            return player.take.?.console.remark("the test is played up to here");
        }
    }

    /// Whether `line` is a seed or a language of the story's, which the session has from now on.
    fn take_setting(player: *Player, line: []const u8) bool {
        var words = std.mem.tokenizeAny(u8, line, " \t");
        const name = words.next() orelse return false;
        const argument = words.next() orelse return false;
        if (words.next() != null) return false;
        if (std.mem.eql(u8, name, "seed")) {
            player.seed = std.fmt.parseInt(i32, argument, 10) catch return false;
            return true;
        }
        const linked = player.take.?.story_of().linked;
        if (!std.mem.eql(u8, name, "language") or argument.len > code_bytes_max) return false;
        if (!kreate.languages.has(linked, argument)) return false;
        player.set_language(argument);
        return true;
    }

    /// Begins anew with what the line of a script stands for.
    fn begin_at(player: *Player, path: []const u8, line: u32) void {
        const console = player.take.?.console;
        const story = player.take.?.story_of();
        const file = for (story.linked.files, 0..) |*file, index| {
            var buffer: [2 * path_bytes_max]u8 = undefined;
            const joined = board.join(&buffer, player.root(), file.path) orelse continue;
            if (std.mem.eql(u8, joined, path)) break @as(u32, @intCast(index));
        } else return console.remark("the file isn't one of the story that plays");
        var opening: events.Opening = .empty;
        switch (events.opening_at(story, file, line + 1, &opening)) {
            .found => player.begin_with(opening.lines()),
            .nothing => |why| console.remark(why),
        }
    }

    /// Plays the session again in the language `code`, one of the story's.
    fn speak(player: *Player, code: []const u8) void {
        const linked = player.take.?.story_of().linked;
        if (code.len > code_bytes_max or !kreate.languages.has(linked, code)) return;
        const len_before = player.language_len;
        const memory_before = player.language_memory;
        player.set_language(code);
        if (player.play_over()) return;
        player.language_memory = memory_before;
        player.language_len = len_before;
    }

    fn set_language(player: *Player, code: []const u8) void {
        const linked = player.take.?.story_of().linked;
        assert(code.len <= code_bytes_max and kreate.languages.has(linked, code));
        const is_source = std.mem.eql(u8, code, kreate.languages.source_code(linked));
        player.language_len = if (is_source) 0 else @intCast(code.len);
        @memcpy(player.language_memory[0..player.language_len], code[0..player.language_len]);
    }

    fn set_seed(player: *Player, seed: i32) void {
        const seed_before = player.seed;
        player.seed = seed;
        if (!player.play_over()) player.seed = seed_before;
    }

    /// Watches the expressions `words`, a line each, and has them below each turn that was
    /// played, or takes those there were away.
    fn watch(player: *Player, words: []const u8, are_below: bool) void {
        const were_below = player.watches.are_below;
        player.watches.set(words, are_below);
        if (!are_below and !were_below) return;
        if (player.take == null or player.session.full) return;
        player.marks.clear();
        _ = player.play_over();
    }

    fn follow_command(context: *anyopaque, console: *Console, is_turn: bool) void {
        const player: *Player = @ptrCast(@alignCast(context));
        // What only dresses the story has no page.
        const page = console.page orelse return;
        if (is_turn) player.watches.add_below(page, player.link.?, console.runner.story);
    }

    /// Plays the whole session again on a fresh story of the same link; whether it could.
    fn play_over(player: *Player) bool {
        if (player.session.full) {
            player.take.?.console.remark(too_long_text);
            return false;
        }
        if (!player.renew()) return false;
        player.replay(0);
        return true;
    }

    /// Starts the fresh story where a reader starts it.
    fn begin(player: *Player) void {
        const console = player.take.?.console;
        assert(player.session.played == 0);
        var buffer: [kreate.console.start_command_bytes_max]u8 = undefined;
        const line = kreate.console.start_command(console.runner.story, &buffer) orelse {
            return console.remark("the story has no area to start in");
        };
        // The text goes nowhere, which never fails.
        _ = console.run_line(line) catch unreachable;
        player.session.begins_at_start = player.session.turns_count() > 0;
    }

    fn go_back(player: *Player, turns_count: u32) void {
        const console = player.take.?.console;
        if (player.session.full) return console.remark(too_long_text);
        const played = player.session.turns_count();
        if (turns_count >= played or !player.renew()) return;
        player.replay(played - turns_count);
        assert(player.session.turns_count() <= turns_count);
    }

    /// Does what the writer typed. The seed and the language are the whole session's.
    fn type_command(player: *Player, line: []const u8) void {
        var words = std.mem.tokenizeAny(u8, line, " \t");
        const name = words.next() orelse return;
        const argument = words.next() orelse {
            _ = player.type_line(line);
            return;
        };
        const is_alone = words.next() == null;
        if (is_alone and std.mem.eql(u8, name, "seed")) {
            if (std.fmt.parseInt(i32, argument, 10)) |seed| return player.set_seed(seed) else |_| {}
        }
        const linked = player.take.?.story_of().linked;
        if (is_alone and std.mem.eql(u8, name, "language")) {
            if (kreate.languages.has(linked, argument)) return player.speak(argument);
        }
        _ = player.type_line(line);
    }

    /// Does a line of the console's. What it only says as text is told too: as remarks where it
    /// refuses, or else as its answer.
    fn type_line(player: *Player, line: []const u8) kreate.console.Did {
        const console = player.take.?.console;
        const rows_before = player.page.rows_count;
        var text: Writer.Allocating = .init(std.heap.page_allocator);
        defer text.deinit();
        console.out = &text.writer;
        defer console.out = &player.nowhere.writer;
        const did = console.run_line(line) catch {
            console.remark("there is no memory for what it says");
            return .refused;
        };
        if (player.page.rows_count != rows_before) return did;
        const said = std.mem.trimEnd(u8, text.written(), "\n");
        if (std.mem.eql(u8, said, "ok")) return did;
        var lines = std.mem.splitScalar(u8, said, '\n');
        while (lines.next()) |said_line| {
            if (said_line.len == 0) continue;
            const kind: kreate.page.Kind = if (did == .refused) .remark else .answer;
            player.page.add(kind, null, &.{ .text = said_line });
        }
        return did;
    }
};
