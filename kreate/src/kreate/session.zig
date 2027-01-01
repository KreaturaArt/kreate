//! A session that can be played again (spec §11.4.5): the commands that acted on a story since
//! it was fresh, in their order. A tool that made the story anew, of its files as they are now,
//! takes the commands one by one from `next_command`, does each, and says what came of it:
//! `note` as for any command that acts, `leave_out`, or `stop` where the story has no place for
//! it any more. What wasn't played waits behind the played ones, until a new command takes its
//! place or the session is played again.
//!
//! A pick is kept with what the option was known by, and `find_option` finds it in the menu of
//! a changed story. Each playing notes the picks anew, so a title mended in two steps is found
//! twice. All of it is in the session's own fixed buffers.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const krtest_read = @import("krtest_read.zig");
const krtest_write = @import("krtest_write.zig");
const story_module = @import("story.zig");

const Action = krtest_read.Action;
const Story = story_module.Story;

pub const commands_max = limits.session_commands_max;
/// The commands' texts and the picks' titles.
pub const bytes_max = 1024 * 1024;
/// The titles of the menus that were picked from, a hash each.
const titles_max = 64 * 1024;

pub const Kind = enum {
    pick,
    /// Moves a run too: `start`, `send` or `resume`.
    turn,
    /// Sets something: a story that refuses it plays on without it.
    setting,

    /// Whether it is one of the turns `back` counts.
    pub fn is_turn(kind: Kind) bool {
        return kind != .setting;
    }

    pub fn of(action: Action) Kind {
        assert(action.acts());
        return switch (action) {
            .pick_title, .pick_number => .pick,
            .start, .send, .@"resume" => .turn,
            else => .setting,
        };
    }
};

const Range = struct { start: u32 = 0, count: u32 = 0 };

const Command = struct {
    kind: Kind,
    /// The command as it is typed, or a pick's title.
    text: Range,
    /// The rest is a pick's: its option's key (`Offered.key`), whether that is made of the
    /// option's name, its place in the menu, and the hashes of the menu's titles.
    key: u64 = 0,
    named: bool = false,
    place: u32 = 0,
    titles: Range = .{},
};

const Tape = struct {
    commands: [commands_max]Command,
    commands_count: u32,
    bytes: [bytes_max]u8,
    bytes_count: u32,
    titles: [titles_max]u64,
    titles_count: u32,

    fn clear(tape: *Tape) void {
        tape.commands_count = 0;
        tape.bytes_count = 0;
        tape.titles_count = 0;
    }

    /// Leaves out the commands from `count` on.
    fn cut(tape: *Tape, count: u32) void {
        assert(count <= tape.commands_count);
        if (count == tape.commands_count) return;
        const first = tape.commands[count];
        tape.commands_count = count;
        tape.bytes_count = first.text.start;
        tape.titles_count = first.titles.start;
    }

    fn text_of(tape: *const Tape, command: *const Command) []const u8 {
        return tape.bytes[command.text.start..][0..command.text.count];
    }

    fn titles_of(tape: *const Tape, command: *const Command) []const u64 {
        return tape.titles[command.titles.start..][0..command.titles.count];
    }

    /// Whether a command of `text_bytes` and `titles_count` more fits.
    fn fits(tape: *const Tape, text_bytes: usize, titles_count: usize) bool {
        return tape.commands_count < tape.commands.len and
            text_bytes <= tape.bytes.len - tape.bytes_count and
            titles_count <= tape.titles.len - tape.titles_count;
    }

    /// `command`, whose text is `text`, with the room for its titles, or null if it's full.
    fn add(tape: *Tape, command: Command, text: []const u8, titles_count: u32) ?[]u64 {
        if (!tape.fits(text.len, titles_count)) return null;
        const added = &tape.commands[tape.commands_count];
        added.* = command;
        added.text = .{ .start = tape.bytes_count, .count = @intCast(text.len) };
        added.titles = .{ .start = tape.titles_count, .count = titles_count };
        @memcpy(tape.bytes[tape.bytes_count..][0..text.len], text);
        tape.commands_count += 1;
        tape.bytes_count += @intCast(text.len);
        tape.titles_count += titles_count;
        return tape.titles[added.titles.start..][0..titles_count];
    }
};

/// A command to play again.
pub const Next = struct {
    kind: Kind,
    /// Where its option is in the menu that waits, or null: it isn't there, or it's no pick.
    place: ?u32,
    /// The command as it is typed, or a pick's title.
    text: []const u8,

    /// Writes it as a story test would have it: `pick "Buy a lantern"`.
    pub fn write(next: *const Next, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (next.kind != .pick) return writer.writeAll(next.text);
        try writer.writeAll("pick ");
        try krtest_write.write_text(writer, next.text);
    }
};

/// The option that a pick is about to take, by its place in the menu, or null when the menu
/// has none. It holds until the story's next step.
pub fn picked_of(story: *const Story, action: Action) ?u32 {
    const offered = story.offered();
    switch (action) {
        .pick_number => |number| {
            assert(number >= 1);
            return if (number <= offered.len) number - 1 else null;
        },
        .pick_title => |title| {
            for (0..offered.len) |place| {
                if (std.mem.eql(u8, title, title_of(story, place))) return @intCast(place);
            }
            return null;
        },
        else => return null,
    }
}

/// It is large: a tool makes one in place, and empties it with `init`.
pub const Session = struct {
    tapes: [2]Tape,
    /// The tape of the session, the other one being what it was before it is played again.
    current: u1,
    /// The commands of the tape that the story has done: the ones after them wait.
    played: u32,
    /// The commands of the other tape that are yet to be played again, `next` up to `end`.
    next: u32,
    end: u32,
    /// It had more commands than it holds, and can't be played again.
    full: bool,
    /// Its first turn starts the story where a reader does (§8.2.1), wherever that is when it
    /// is played again. The tool says so after that turn.
    begins_at_start: bool,

    pub fn init(session: *Session) void {
        for (&session.tapes) |*tape| tape.clear();
        session.current = 0;
        session.played = 0;
        session.next = 0;
        session.end = 0;
        session.full = false;
        session.begins_at_start = false;
    }

    /// Notes a command that acted on `story`, `text` as it is typed, before the steps it starts
    /// are played. For a pick, `place` is `picked_of` it.
    pub fn note(
        session: *Session,
        story: *const Story,
        action: Action,
        text: []const u8,
        place: ?u32,
    ) void {
        const kind: Kind = .of(action);
        assert((kind == .pick) == (place != null));
        if (session.full) return;
        // Another first turn than the one it had.
        const is_replay = session.plays();
        if (kind.is_turn() and !is_replay and session.turns_count() == 0) {
            session.begins_at_start = false;
        }
        const tape = &session.tapes[session.current];
        // It takes the place of what waits.
        tape.cut(session.played);
        const noted = if (place) |of_menu|
            add_pick(tape, story, of_menu)
        else
            tape.add(.{ .kind = kind, .text = .{} }, text, 0) != null;
        if (!noted) {
            session.full = true;
            return;
        }
        session.played += 1;
        assert(session.played == tape.commands_count);
    }

    /// How many turns the story has done.
    pub fn turns_count(session: *const Session) u32 {
        const tape = &session.tapes[session.current];
        var count: u32 = 0;
        for (tape.commands[0..session.played]) |command| {
            count += @intFromBool(command.kind.is_turn());
        }
        return count;
    }

    /// How many commands wait behind the played ones.
    pub fn waiting_count(session: *const Session) u32 {
        return session.tapes[session.current].commands_count - session.played;
    }

    /// Begins to play the session on a fresh story: what waits too, or, with `turns_fewer`,
    /// what was played but for that many turns and what came after the first of them.
    pub fn rewind(session: *Session, turns_fewer: u32) void {
        assert(!session.full);
        assert(turns_fewer <= session.turns_count());
        assert(!session.plays());
        const before = &session.tapes[session.current];
        session.next = 0;
        session.end = before.commands_count;
        if (turns_fewer > 0) {
            session.end = session.played;
            var left: u32 = turns_fewer;
            while (left > 0) {
                session.end -= 1;
                left -= @intFromBool(before.commands[session.end].kind.is_turn());
            }
        }
        session.current ^= 1;
        session.tapes[session.current].clear();
        session.played = 0;
    }

    /// Whether it is played again, and commands are left.
    pub fn plays(session: *const Session) bool {
        assert(session.next <= session.end);
        return session.next < session.end;
    }

    /// How many commands are to be played again before the last turn among them, or before the
    /// end without one.
    pub fn last_turn(session: *const Session) u32 {
        assert(session.next <= session.end);
        const before = &session.tapes[session.current ^ 1];
        var place = session.end;
        while (place > session.next) {
            place -= 1;
            if (before.commands[place].kind.is_turn()) return place - session.next;
        }
        return session.end - session.next;
    }

    /// The next command to play again, on `story` as it stands, or null after the last.
    pub fn next_command(session: *Session, story: *const Story) ?Next {
        if (!session.plays()) return null;
        const before = &session.tapes[session.current ^ 1];
        const command = &before.commands[session.next];
        return .{
            .kind = command.kind,
            .place = if (command.kind == .pick) find_option(before, command, story) else null,
            .text = before.text_of(command),
        };
    }

    /// Goes on after the next command, which was noted anew or is left out.
    pub fn pass(session: *Session) void {
        assert(session.plays());
        session.next += 1;
    }

    /// Ends the playing before the next command: it waits, and those after it.
    pub fn stop(session: *Session) void {
        assert(session.plays());
        const before = &session.tapes[session.current ^ 1];
        const tape = &session.tapes[session.current];
        for (before.commands[session.next..session.end]) |*command| {
            const titles = before.titles_of(command);
            const into = tape.add(command.*, before.text_of(command), command.titles.count) orelse {
                // The titles found anew took more room than the old ones.
                session.full = true;
                break;
            };
            @memcpy(into, titles);
        }
        session.next = session.end;
        assert(!session.plays());
    }
};

/// Notes the option at `place` of the menu that waits, with what it can be known by.
fn add_pick(tape: *Tape, story: *const Story, place: u32) bool {
    const offered = story.offered();
    const option = offered[place];
    const record = &story.linked.tables.options[option.option];
    const titles = tape.add(.{
        .kind = .pick,
        .text = .{},
        .key = option.key,
        .named = !record.declaration.is_none(),
        .place = place,
    }, title_of(story, place), @intCast(offered.len)) orelse return false;
    for (titles, 0..) |*hash, other| hash.* = hash_of(title_of(story, other));
    return true;
}

/// The place of the option of the pick `command` in the menu that waits (§11.4.5): one with a
/// name is known by its key, or else by its title; one without by its title, or else by its
/// key, or else it is the one in its place whose title is new, in a menu as long as it was.
fn find_option(tape: *const Tape, command: *const Command, story: *const Story) ?u32 {
    assert(command.kind == .pick);
    const title = tape.text_of(command);
    const by_key = story.find_offered(command.key);
    if (command.named) return by_key orelse find_title(story, title);
    if (find_title(story, title) orelse by_key) |place| return place;
    const titles = tape.titles_of(command);
    if (titles.len != story.offered().len) return null;
    assert(command.place < titles.len);
    const hash = hash_of(title_of(story, command.place));
    // It was offered beside the one picked, and has moved here.
    if (std.mem.indexOfScalar(u64, titles, hash) != null) return null;
    return command.place;
}

/// The place of the option of this title, if no other has it.
fn find_title(story: *const Story, title: []const u8) ?u32 {
    var found: ?u32 = null;
    for (0..story.offered().len) |place| {
        if (!std.mem.eql(u8, title, title_of(story, place))) continue;
        if (found != null) return null;
        found = @intCast(place);
    }
    return found;
}

fn title_of(story: *const Story, place: usize) []const u8 {
    const menu = &story.run.menu;
    return menu.text_of(menu.lines[story.offered()[place].title].text);
}

fn hash_of(title: []const u8) u64 {
    return std.hash.Wyhash.hash(0, title);
}
