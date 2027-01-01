//! Plays one session of a story (spec §11.4.5, §11.6.3), on the service's thread: after each
//! link of the language server's that worked, the files as it linked them are linked for the
//! player (stage.zig), and the session is played again on them. A story with errors leaves the
//! last good one, and its first error is told. It does what fizzy leaves on the stand
//! (stand.zig), and lays the scene (scene.zig) there.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const Clerk = @import("clerk.zig").Clerk;
const Marks = @import("marks.zig").Marks;
const scene_module = @import("scene.zig");
const stage = @import("stage.zig");
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Link = stage.Link;
const Play = boundary.Play;
const PlayState = boundary.PlayState;
const Take = stage.Take;
const Writer = std.Io.Writer;
const play_again = kreate.console_replay.play_again;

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
    trouble: Trouble,
    /// Of the last scene.
    number: u64,
    replays_count: u32,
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
        player.trouble.clear();
        player.marks.clear();
        player.session.init();
        player.page.clear();
    }

    pub fn deinit(player: *Player) void {
        player.forget();
    }

    /// Does the next order, if there is one.
    pub fn take_order(player: *Player, clerk: *Clerk) bool {
        const play = clerk.stand.take() orelse return false;
        player.obey(clerk, play);
        player.show(clerk);
        return true;
    }

    /// Plays the session again if the story was linked, or says why it can't.
    pub fn follow(player: *Player, clerk: *Clerk) bool {
        if (!player.is_behind(clerk)) return false;
        player.show(clerk);
        return true;
    }

    /// Forgets the story, whose server is gone.
    pub fn lose_server(player: *Player, clerk: *Clerk) void {
        if (player.asked_len == 0) return;
        player.forget();
        player.show(clerk);
    }

    fn show(player: *Player, clerk: *Clerk) void {
        player.number += 1;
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
        const take = player.take orelse return;
        player.marks.clear();
        // The writer saw another scene than there is now.
        const is_late = play.seen != player.number;
        switch (play.order) {
            .open, .close => unreachable,
            .restart => player.restart(),
            .back_to => if (!is_late) player.go_back(play.number),
            .pick => if (!is_late) {
                var buffer: [16]u8 = undefined;
                const line = std.fmt.bufPrint(&buffer, "pick {d}", .{play.number}) catch
                    unreachable;
                _ = take.console.run_line(line) catch unreachable;
            },
            .command => player.type_line(words),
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
        const link = Link.link_files(files) catch |failure| return player.tell_failure(failure);
        const take = player.new_take(link) catch |failure| {
            link.close();
            return player.tell_failure(failure);
        };
        player.trouble.clear();
        if (player.take) |old| {
            player.marks.remember(&player.page, old.story_of());
            old.strike();
            player.link.?.close();
            player.link = link;
            player.take = take;
            player.page.clear();
            // There may have been no area to start in.
            if (player.session.played + player.session.waiting_count() == 0) return player.begin();
            play_again(take.console, 0, .all) catch unreachable;
            player.marks.is_fresh = true;
            player.replays_count +%= 1;
        } else {
            player.link = link;
            player.take = take;
            player.begin();
        }
    }

    fn new_take(player: *Player, link: *const Link) stage.Error!*Take {
        return Take.set_up(link, &.{
            .io = player.io,
            .path = player.story_path(),
            .session = &player.session,
            .page = &player.page,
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
        player.page.clear();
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
        // A change may have waited for a session that can be played again.
        if (player.session.full) player.link_seen = null;
        if (!player.renew()) return;
        player.session.init();
        player.begin();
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
        play_again(player.take.?.console, played - turns_count, .all) catch unreachable;
        assert(player.session.turns_count() <= turns_count);
    }

    /// Does a line of the console's. What it only says as text is told as remarks.
    fn type_line(player: *Player, line: []const u8) void {
        const console = player.take.?.console;
        const rows_before = player.page.rows_count;
        var text: Writer.Allocating = .init(std.heap.page_allocator);
        defer text.deinit();
        console.out = &text.writer;
        defer console.out = &player.nowhere.writer;
        _ = console.run_line(line) catch {
            return console.remark("there is no memory for what it says");
        };
        if (player.page.rows_count != rows_before) return;
        const said = std.mem.trimEnd(u8, text.written(), "\n");
        if (std.mem.eql(u8, said, "ok")) return;
        var lines = std.mem.splitScalar(u8, said, '\n');
        while (lines.next()) |said_line| {
            if (said_line.len > 0) console.remark(said_line);
        }
    }
};
