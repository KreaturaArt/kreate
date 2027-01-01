//! A console's session played again (spec §11.4.5): each of its commands is run on a fresh
//! story as if it were typed, after the `> ` it was typed at. One the story refuses is named,
//! and left out where it only sets something; a turn stops the playing, and waits.

const std = @import("std");
const assert = std.debug.assert;
const console_module = @import("console.zig");
const krtest_read = @import("krtest_read.zig");
const session_module = @import("session.zig");

const Console = console_module.Console;
const Session = session_module.Session;
const Next = session_module.Next;
const Writer = std.Io.Writer;

/// What is written of the commands that are played.
pub const Shown = enum {
    all,
    /// The last turn and what came after it: the rest was read before.
    last_turn,
};

/// Plays the session of `console`, whose story is fresh, but for the last `turns_fewer` turns.
pub fn play_again(console: *Console, turns_fewer: u32, shown: Shown) Writer.Error!void {
    const session = console.session.?;
    assert(!session.full);
    const out = console.out;
    defer console.out = out;
    session.rewind(turns_fewer);
    const shown_from = if (shown == .all) 0 else session.last_turn();
    var discarding: Writer.Discarding = .init(&.{});
    var count: u32 = 0;
    var start_buffer: [console_module.start_command_bytes_max]u8 = undefined;
    while (session.next_command(console.runner.story)) |as_noted| {
        assert(count < session_module.commands_max);
        var next = as_noted;
        if (session.begins_at_start and next.kind == .turn and session.turns_count() == 0) {
            // A story that has none any more stops at the area it had.
            const line = console_module.start_command(console.runner.story, &start_buffer);
            next.text = line orelse next.text;
        }
        const shows = count >= shown_from;
        count += 1;
        console.out = if (shows) out else &discarding.writer;
        try write_typed(&next, console.out);
        if (try play_command(console, &next)) {
            session.pass();
            continue;
        }
        if (!shows) try write_typed(&next, out);
        if (next.kind == .setting) {
            try out.writeAll("The story refuses it now: it is left out.\n");
            remark_command(console, "left out, as the story refuses it now: ", &next);
            session.pass();
            continue;
        }
        session.stop();
        remark_command(console, "the session stops before ", &next);
        try out.print("The session stops before it: {d} wait{s}. 'reload' tries again, " ++
            "and the next command that acts takes their place.\n", .{
            session.waiting_count(),
            if (session.waiting_count() == 1) "s" else "",
        });
        break;
    }
    // Nothing of it was written.
    if (count <= shown_from) try out.writeAll("ok\n");
}

/// Whether the story did it: then the console has noted it.
fn play_command(console: *Console, next: *const Next) Writer.Error!bool {
    const session = console.session.?;
    const played = session.played;
    if (next.kind == .pick) {
        const place = next.place orelse {
            try console.out.writeAll("no option of the menu is that one\n");
            return false;
        };
        var buffer: [16]u8 = undefined;
        const line = std.fmt.bufPrint(&buffer, "pick {d}", .{place + 1}) catch unreachable;
        _ = try console.run_line(line);
    } else {
        _ = try console.run_line(next.text);
    }
    assert(session.played >= played);
    return session.played > played;
}

/// Says something of a command to the one who reads the page.
fn remark_command(console: *Console, comptime about: []const u8, next: *const Next) void {
    if (console.page == null) return;
    var buffer: [krtest_read.line_bytes_max + about.len]u8 = undefined;
    var text: Writer = .fixed(&buffer);
    text.writeAll(about) catch unreachable;
    // A long one is cut.
    next.write(&text) catch {};
    console.remark(text.buffered());
}

fn write_typed(next: *const Next, out: *Writer) Writer.Error!void {
    try out.writeAll("> ");
    try next.write(out);
    try out.writeAll("\n");
}
