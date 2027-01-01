//! The story that `kreate play` plays, which it can make anew (spec §11.4.5): fresh, of the
//! same link, or of the story's files as they are now. A link and what plays on it have an
//! arena each, freed when another takes their place, so a session of any length takes no more
//! memory than two stories.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const Shelf = @import("pack_shelf.zig").Shelf;
const story_module = @import("story.zig");

const Console = kreate.console.Console;
const Session = kreate.session.Session;
const Story = kreate.Story;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

/// The story's files, linked.
const Link = struct {
    arena: std.heap.ArenaAllocator,
    linking: kreate.Linking,

    /// Null when they don't link, and why is written to `context.err`.
    fn link_files(context: *const Context, path: []const u8) error{OutOfMemory}!?*Link {
        const link = try context.gpa.create(Link);
        link.arena = .init(context.gpa);
        var own = context.*;
        own.arena = link.arena.allocator();
        link.linking = story_module.read_and_link(&own, path) orelse {
            link.free_link();
            return null;
        };
        assert(link.linking.linked != null);
        return link;
    }

    fn free_link(link: *Link) void {
        const gpa = link.arena.child_allocator;
        link.arena.deinit();
        gpa.destroy(link);
    }
};

/// A fresh story of a link, and the console that plays it.
const Take = struct {
    arena: std.heap.ArenaAllocator,
    /// The command's, but for the arena.
    context: Context,
    console: *Console,

    fn set_up(stage: *const Stage, link: *const Link) !*Take {
        const gpa = stage.context.gpa;
        const take = try gpa.create(Take);
        take.arena = .init(gpa);
        errdefer take.strike();
        take.context = stage.context.*;
        take.context.arena = take.arena.allocator();
        take.console = try make_console(&take.context, stage.path, &link.linking, stage.session);
        return take;
    }

    fn strike(take: *Take) void {
        const gpa = take.arena.child_allocator;
        take.arena.deinit();
        gpa.destroy(take);
    }
};

pub const Stage = struct {
    context: *const Context,
    path: []const u8,
    session: *Session,
    link: *Link,
    take: *Take,

    /// A fresh story of the files at `path`, or null, and why is written to `context.err`. The
    /// session has begun.
    pub fn open(context: *const Context, path: []const u8, session: *Session) ?Stage {
        assert(path.len > 0);
        session.init();
        var stage: Stage = .{
            .context = context,
            .path = path,
            .session = session,
            .link = undefined,
            .take = undefined,
        };
        stage.link = stage.make_link() orelse return null;
        stage.take = stage.make_take(stage.link) orelse {
            stage.link.free_link();
            return null;
        };
        return stage;
    }

    pub fn close(stage: *Stage) void {
        stage.take.strike();
        stage.link.free_link();
        stage.* = undefined;
    }

    /// Makes the story anew, with `relinks` of its files as they are now. If it can't, it says
    /// so, returns false, and the story is as it was.
    pub fn renew(stage: *Stage, relinks: bool) bool {
        const link = if (relinks) stage.make_link() orelse return false else stage.link;
        const take = stage.make_take(link) orelse {
            if (relinks) link.free_link();
            return false;
        };
        stage.take.strike();
        if (relinks) stage.link.free_link();
        stage.link = link;
        stage.take = take;
        return true;
    }

    fn make_link(stage: *const Stage) ?*Link {
        return Link.link_files(stage.context, stage.path) catch |failure| {
            stage.report(failure);
            return null;
        };
    }

    fn make_take(stage: *const Stage, link: *const Link) ?*Take {
        return Take.set_up(stage, link) catch |failure| {
            stage.report(failure);
            return null;
        };
    }

    fn report(stage: *const Stage, failure: anyerror) void {
        const err = stage.context.err;
        err.print("kreate: can't play '{s}': {t}\n", .{ stage.path, failure }) catch {};
    }
};

/// A console on a fresh story of the files at `path`, in `context.arena`.
pub fn make_console(
    context: *const Context,
    path: []const u8,
    linking: *const kreate.Linking,
    session: ?*Session,
) !*Console {
    const arena = context.arena;
    const linked = linking.linked.?;
    const story_bytes: usize = @intCast(Story.memory_bytes(linked));
    const story = try arena.create(Story);
    const console = try arena.create(Console);
    const shelf = try arena.create(Shelf);
    shelf.* = try .init(context, path, linking);
    console.init(.{
        .story = story,
        .fields = try kreate.krtest_check.fields_of(arena, linking),
        .folder = .of(context.io, context.cwd, path, arena),
        // A save holds less than the story's memory.
        .saved = try arena.alloc(u8, story_bytes),
        .packs = shelf.source(),
        .linking = linking.*,
        .session = session,
        .out = context.out,
    });
    const story_memory = try arena.alignedAlloc(u8, alignment, story_bytes);
    story.* = try .init(linked, story_memory, console.runner.host());
    console.attach();
    return console;
}
