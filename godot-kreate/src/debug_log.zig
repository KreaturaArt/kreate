//! What a game that runs from the editor tells its debugger (spec §12.5.4): every event, the area
//! that answered it and why others didn't, how each run ended, and what was asked of the game. The
//! story tells its observer, which this is; Godot's debugger has it to the editor, whose tab
//! Kreate shows it (`addon/editor/debugger.gd`).
//!
//! A message `kreate:log` holds rows, each of them the kind, the text, a file of the project and a
//! line, or no file: `event` begins an event, `why` belongs to the event above it, `run`, `call`
//! and `story` stand alone.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const settings = @import("settings.zig");
const variants = @import("variants.zig");

const Array = godot.builtin.Array;
const EngineDebugger = godot.class.EngineDebugger;
const Linked = kreate.Linked;
const Notice = kreate.observer.Notice;
const Story = kreate.Story;
const String = godot.builtin.String;
const Variant = godot.builtin.Variant;
const Writer = std.Io.Writer;
const none = kreate.state.none;

const Answered = @FieldType(Notice, "answered");
const Kind = enum { event, why, run, call, story };

/// The bytes of a row's text, at most: a longer one is cut.
const text_bytes_max = 1024;

pub const DebugLog = struct {
    /// The rows of why areas and cues were passed over, until the event's own row is above them.
    whys: Array,
    /// The rows of the events that a run kept waiting, until that one's end is told.
    held: Array,
    /// The cues passed over in the area that is tried now.
    cues: Array,
    /// The game sends an event right now: any other that is answered has waited.
    sending: bool = false,

    pub fn init() DebugLog {
        return .{ .whys = .init(), .held = .init(), .cues = .init() };
    }

    // lint: allow recursion: it calls the arrays'.
    pub fn deinit(log: *DebugLog) void {
        log.whys.deinit();
        log.held.deinit();
        log.cues.deinit();
        log.* = undefined;
    }

    /// Follows `story`, if a debugger listens. A reload keeps it.
    pub fn follow(log: *DebugLog, story: *Story) void {
        if (!EngineDebugger.isActive()) return;
        story.observer = .{ .context = log, .observe = observe };
    }

    fn observe(context: *anyopaque, story: *Story, notice: Notice) void {
        const log: *DebugLog = @ptrCast(@alignCast(context));
        log.take(story, notice);
    }

    // lint: allow recursion: it calls the writer's.
    fn take(log: *DebugLog, story: *Story, notice: Notice) void {
        const linked = story.linked;
        var buffer: [text_bytes_max]u8 = undefined;
        var text: Writer = .fixed(&buffer);
        switch (notice) {
            .passed => |passed| log.keep_cue(linked, passed.cue, passed.why),
            .skipped => |skipped| {
                write_area(linked, &text, skipped.area);
                write_all(&text, " has nothing to show");
                log.keep_whys(row_of_area(linked, .why, text.buffered(), skipped.area));
            },
            .answered => |answered| log.answer(linked, answered),
            .send => |send| if (send.sent == .queued) {
                write_sent(story, &text, send.kind, send.actor, send.item);
                write_all(&text, " waits for the run to end");
                tell(&.{row_of(.event, text.buffered(), "", 0)});
            },
            .start => |start| {
                write_all(&text, "run started: ");
                write_area(linked, &text, start.area);
                tell(&.{row_of_area(linked, .run, text.buffered(), start.area)});
            },
            .step => |step| {
                switch (step.end) {
                    .menu, .waiting => return assert(log.held.size() == 0),
                    .finished => write_all(&text, "run ended: finished in "),
                    .ran_out => write_all(&text, "run ended: nothing left in "),
                }
                write_area(linked, &text, step.area);
                log.end(row_of_area(linked, .run, text.buffered(), step.area));
            },
            .failed => |failure| {
                text.print("run ended: {t} in ", .{failure}) catch {};
                if (story.fault) |fault| story.write_place(fault.place, &text) catch {};
                log.end(row_of(.run, text.buffered(), "", 0));
            },
            .stop => log.end(row_of(.run, "run ended: the game stopped it", "", 0)),
            .routine => |routine| {
                const declaration = linked.tables.routines[routine.routine].declaration.to_int();
                write_all(&text, "the game does ");
                write_path(linked, &text, declaration);
                write_arguments(story, &text, routine.arguments, routine.heap);
                tell(&.{row_at(linked, .call, text.buffered(), declaration)});
            },
            .@"resume" => tell(&.{row_of(.call, "resume", "", 0)}),
            .level => |level| {
                text.print("level {s}", .{level orelse "none"}) catch {};
                tell(&.{row_of(.story, text.buffered(), "", 0)});
            },
            .load => tell(&.{row_of(.story, "a save was loaded", "", 0)}),
            .reload => tell(&.{row_of(.story, "the story was linked again", "", 0)}),
            else => {},
        }
    }

    /// An event of the game's came to nothing, `why`, before any area was tried.
    pub fn refused(
        log: *const DebugLog,
        story: *const Story,
        kind: kreate.events.Kind,
        actor: ?[]const u8,
        item: ?[]const u8,
        why: []const u8,
    ) void {
        assert(!log.sending);
        if (story.observer == null) return;
        var buffer: [text_bytes_max]u8 = undefined;
        var text: Writer = .fixed(&buffer);
        write_sent(story, &text, kind, actor, item);
        write_all(&text, why);
        tell(&.{row_of(.event, text.buffered(), "", 0)});
    }

    fn keep_cue(log: *DebugLog, linked: *const Linked, cue: u32, why: kreate.run.WhyNot) void {
        const table: kreate.cue_table.Table = .{ .linked = linked };
        const declaration = linked.tables.cues[cue].declaration.to_int();
        var place = table.declaration_place(declaration);
        var buffer: [text_bytes_max]u8 = undefined;
        var text: Writer = .fixed(&buffer);
        write_path(linked, &text, declaration);
        switch (why) {
            // It never plays by itself: nobody expects it to.
            .side => return,
            .played_in_step => write_all(&text, " played in this step"),
            .needs => |condition| {
                place = table.condition(condition).place;
                text.print(" isn't playable: its 'needs' in line {d} doesn't hold", .{
                    place.line,
                }) catch {};
            },
            .nothing_to_show => write_all(&text, " has played, and has no option to offer"),
        }
        const path = linked.files[place.file].path;
        variants.append(&log.cues, row_of(.why, text.buffered(), path, place.line));
    }

    /// An area's row, and below it those of its cues.
    fn keep_whys(log: *DebugLog, row: Variant) void {
        variants.append(&log.whys, row);
        log.whys.appendArray(log.cues);
        log.cues.clear();
    }

    fn answer(log: *DebugLog, linked: *const Linked, answered: Answered) void {
        var buffer: [text_bytes_max]u8 = undefined;
        var text: Writer = .fixed(&buffer);
        const tree = &linked.tree;
        const event = answered.event;
        text.print("{t}(", .{event.kind}) catch {};
        if (event.actor != none) write_path(linked, &text, event.actor);
        if (event.actor != none and event.item != none) write_all(&text, ", ");
        if (event.item != none) {
            text.print(".{s}", .{tree.strings.get(tree.declarations[event.item].name)}) catch {};
        }
        write_all(&text, "): ");
        const row = if (answered.area) |area| row: {
            write_area(linked, &text, area);
            const barks = linked.tables.areas[area].flags.bark;
            write_all(&text, if (barks) " barks" else " answers");
            break :row row_of_area(linked, .event, text.buffered(), area);
        } else if (answered.line == none) row: {
            write_all(&text, "no line answers it here");
            break :row row_of(.event, text.buffered(), "", 0);
        } else row: {
            write_all(&text, "nothing answers it");
            const declaration = linked.tables.answers[answered.line].declaration.to_int();
            break :row row_at(linked, .event, text.buffered(), declaration);
        };
        // The cues before the one that plays, in the area that answers.
        log.whys.appendArray(log.cues);
        log.cues.clear();
        variants.append(&log.held, row);
        log.held.appendArray(log.whys);
        log.whys.clear();
        if (log.sending) log.release_held();
    }

    /// A run has ended, as `row` says: then come the events that waited for that.
    fn end(log: *DebugLog, row: Variant) void {
        tell(&.{row});
        log.release_held();
    }

    fn release_held(log: *DebugLog) void {
        if (log.held.size() == 0) return;
        send_rows(log.held);
        // The message has the array, whose rows it still is to write.
        log.held.deinit();
        log.held = .init();
    }
};

/// Sends `rows` in a message, and gives them up.
fn tell(rows: []const Variant) void {
    var list: Array = .init();
    defer list.deinit();
    for (rows) |row| variants.append(&list, row);
    send_rows(list);
}

fn send_rows(rows: Array) void {
    assert(rows.size() > 0);
    var name: String = .fromLatin1("kreate:log");
    defer name.deinit();
    EngineDebugger.sendMessage(name, rows);
}

/// `path` is in the story, or empty for a row without a place.
fn row_of(kind: Kind, text: []const u8, path: []const u8, line: u32) Variant {
    assert((path.len == 0) == (line == 0));
    var row: Array = .init();
    defer row.deinit();
    variants.append(&row, variants.variant_of_text(@tagName(kind)));
    // A text that was cut may end within a character.
    variants.append(&row, variants.variant_of_text(whole_text(text)));
    var folder_buffer: [variants.text_bytes_max]u8 = undefined;
    var buffer: [2 * variants.text_bytes_max]u8 = undefined;
    const folder = settings.story_folder(&folder_buffer);
    const file = std.fmt.bufPrint(&buffer, "{s}/{s}", .{ folder, path }) catch path;
    variants.append(&row, variants.variant_of_text(if (path.len == 0) "" else file));
    variants.append(&row, .init(i64, line));
    return .init(Array, row);
}

fn whole_text(text: []const u8) []const u8 {
    var length = text.len;
    for (0..3) |_| {
        if (std.unicode.utf8ValidateSlice(text[0..length]) or length == 0) break;
        length -= 1;
    }
    return text[0..length];
}

fn row_at(linked: *const Linked, kind: Kind, text: []const u8, declaration: u32) Variant {
    const found = linked.tree.declarations[declaration];
    return row_of(kind, text, linked.files[found.file].path, found.place.line);
}

fn row_of_area(linked: *const Linked, kind: Kind, text: []const u8, area: u32) Variant {
    return row_at(linked, kind, text, linked.tables.areas[area].declaration.to_int());
}

// A text that doesn't fit is cut.

fn write_all(text: *Writer, words: []const u8) void {
    text.writeAll(words) catch {};
}

fn write_path(linked: *const Linked, text: *Writer, declaration: u32) void {
    const path: kreate.places.Path = .of(&linked.tree, declaration);
    path.write(&linked.tree, text) catch {};
}

fn write_area(linked: *const Linked, text: *Writer, area: u32) void {
    write_path(linked, text, linked.tables.areas[area].declaration.to_int());
}

/// `use(fair.fenn, .herring)`, of an `actor` by its handle or its path.
fn write_sent(
    story: *const Story,
    text: *Writer,
    kind: kreate.events.Kind,
    actor: ?[]const u8,
    item: ?[]const u8,
) void {
    text.print("{t}(", .{kind}) catch {};
    if (actor) |name| if (kreate.events.find_actor(story, name)) |declaration| {
        write_path(story.linked, text, declaration);
    };
    if (actor != null and item != null) write_all(text, ", ");
    if (item) |name| text.print(".{s}", .{name}) catch {};
    write_all(text, ")");
}

fn write_arguments(
    story: *const Story,
    text: *Writer,
    arguments: []const kreate.Value,
    heap: *const kreate.Heap,
) void {
    write_all(text, "(");
    for (arguments, 0..) |argument, place| {
        if (place > 0) write_all(text, ", ");
        const value = variants.variant_of(story, heap, argument);
        defer value.deinit();
        var string = godot.general.varToStr(value);
        defer string.deinit();
        var buffer: [variants.text_bytes_max]u8 = undefined;
        write_all(text, variants.bytes_of(string, &buffer) orelse "…");
    }
    write_all(text, ")");
}
