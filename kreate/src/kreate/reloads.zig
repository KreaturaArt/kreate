//! Hot reload (spec §11.3.7), for a dev build: a newly linked story takes the place of the
//! one that plays, between two steps, during a run too. It is a save of the old story and a
//! load into the new one (§8.11), so what it keeps and drops depends on the state and the
//! new story alone, and a replay that records it plays the same again.
//!
//! The new story is made in a second block of memory. Until it is loaded the old one is
//! whole, so a reload that fails leaves it playing; after, nothing points into the old
//! block or the old linked story, and the host reuses both for the next reload.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const story_module = @import("story.zig");
const loads = @import("loads.zig");
const replacements = @import("replacements.zig");

const Carver = compiler.memory_carver.Carver;
const Linked = compiler.story_linked.Linked;
const path_of = compiler.replaced_texts.path_of;
const Story = story_module.Story;
const Read = compiler.story_data.Read;
const StoryName = kreate_data.StoryName;
const none = std.math.maxInt(u32);

pub const Reloaded = struct {
    /// What the new story no longer has a place for (§8.11.5), as many as the caller's
    /// buffer holds, and how many there were.
    dropped: []const loads.Dropped,
    dropped_count: u32,
    /// The data files whose document, as the story reads it, or schema changed or is new, by
    /// their documents' paths in the story: `cards.ziggy`. A core that decodes one itself
    /// decodes it again.
    changed_data: []const []const u8,
    /// The data files whose replacement (§3.6.9) no longer fits the new schema or story, or
    /// has no file there: the shipped document stands again.
    dropped_data: []const []const u8,
    /// Whether the story printed in another language than the source's: its pack was the old
    /// story's, so it prints in the source language until the host gives it a pack of the new
    /// one (`Story.set_language`).
    dropped_language: bool,
};

pub const Error = error{
    /// A pick or a `resume` waits for its step: reload after it.
    StepPending,
} || story_module.Error;

/// The bytes of memory a reload of `story` onto `linked` needs: the new story's, the save it
/// is loaded from, whose keys and names `Reloaded.dropped` shows, and what its data
/// replacements name anew.
// lint: allow recursion: it calls `Story.memory_bytes`, not itself.
pub fn memory_bytes(story: *const Story, linked: *const Linked) error{StepPending}!u64 {
    var carver: Carver = .counting_only;
    _ = Buffers.carve(&carver, story, linked);
    _ = carver.take_aligned_bytes(Story.memory_bytes(linked));
    _ = carver.take([]const u8, linked.tree.data_files.len);
    _ = carver.take(u8, try story.save_bytes());
    return carver.used;
}

/// Puts the story of `linked` in `story`'s place, in `memory`, `memory_bytes` long, with its
/// state, its level and its data replacements, whose memory stays theirs. A use that waits
/// is over first: until then it is refused with `UseWaiting` (§11.3.7). The host is asked
/// again which externs it binds, by the new story's records.
pub fn reload(
    story: *Story,
    linked: *const Linked,
    memory: []align(story_module.alignment_max) u8,
    dropped: []loads.Dropped,
) Error!Reloaded {
    assert(memory.len >= try memory_bytes(story, linked));
    var carver: Carver = .init(memory);
    const carried = carry(story, linked, &carver);
    return put(story, linked, &carried, &carver, dropped);
}

const Buffers = struct {
    documents: []?Read,
    dropped: [][]const u8,
    path_bytes: []u8,
    names: []StoryName,

    fn carve(carver: *Carver, story: *const Story, linked: *const Linked) Buffers {
        var replaced: u32 = 0;
        var path_bytes: u64 = 0;
        var nodes: u64 = 0;
        for (story.documents, 0..) |*read, data_file| {
            if (!replacements.is_replaced(story, @intCast(data_file))) continue;
            replaced += 1;
            path_bytes += path_of(story.linked, @intCast(data_file)).len;
            nodes += read.*.?.document.nodes.len;
        }
        return .{
            .documents = carver.take(?Read, linked.documents.reads.len),
            .dropped = carver.take([]const u8, replaced),
            .path_bytes = carver.take(u8, path_bytes),
            .names = carver.take(StoryName, nodes),
        };
    }
};

/// The data files' documents of a story that is to be reloaded: a replacement stays over the
/// new file if it fits its schema and the new story.
pub const Carried = struct {
    /// In the new story's order.
    documents: []const ?Read,
    dropped: []const []const u8,
};

/// Checks `story`'s replacements against `linked`, in memory of `carver`, the first that a
/// reload takes. A document's bytes and nodes stay where the host has them.
pub fn carry(story: *const Story, linked: *const Linked, carver: *Carver) Carried {
    const buffers: Buffers = .carve(carver, story, linked);
    @memcpy(buffers.documents, linked.documents.reads);
    var dropped_count: u32 = 0;
    var bytes_count: u32 = 0;
    var names_count: u32 = 0;
    for (story.documents, 0..) |*maybe_read, data_file| {
        if (!replacements.is_replaced(story, @intCast(data_file))) continue;
        const document = &maybe_read.*.?.document;
        const path = path_of(story.linked, @intCast(data_file));
        const names = buffers.names[names_count..][0..document.nodes.len];
        names_count += @intCast(names.len);
        if (find_document(linked, path)) |index| {
            // The host learns that it is dropped; `set_data` again says why.
            var diagnostic: kreate_data.Diagnostic = .{};
            if (compiler.story_replacement.check_document(
                linked,
                index,
                document,
                names,
                &diagnostic,
            )) |fitting| {
                buffers.documents[index] = fitting;
                continue;
            } else |failure| switch (failure) {
                error.DataInvalid => {},
            }
        }
        // The old linked story, which has the path, is the host's to reuse after.
        const copy = buffers.path_bytes[bytes_count..][0..path.len];
        @memcpy(copy, path);
        bytes_count += @intCast(path.len);
        buffers.dropped[dropped_count] = copy;
        dropped_count += 1;
    }
    return .{ .documents = buffers.documents, .dropped = buffers.dropped[0..dropped_count] };
}

/// Puts the story of `linked`, with the documents `carried`, in `story`'s place, in the rest
/// of `carver`'s memory.
pub fn put(
    story: *Story,
    linked: *const Linked,
    carried: *const Carried,
    carver: *Carver,
    dropped: []loads.Dropped,
) Error!Reloaded {
    if (story.run.stepping) return error.EventInStep;
    if (story.run.use_waiting and !story.run.resumed) return error.UseWaiting;
    const story_memory = carver.take_aligned_bytes(Story.memory_bytes(linked));
    const changed = carver.take([]const u8, linked.tree.data_files.len);
    const saved = carver.take(u8, try story.save_bytes());
    var writer: std.Io.Writer = .fixed(saved);
    story.save_state(&writer) catch |failure| switch (failure) {
        error.StepPending => return error.StepPending,
        // `saved` is as long as the save.
        error.WriteFailed => unreachable,
    };
    var next: Story = try .init(linked, story_memory, story.host);
    @memcpy(next.documents, carried.documents);
    carry_packs(story, &next);
    next.starting.replaced = replacements.any_replaced(&next);
    next.level = level_of(story, linked);
    next.story_tags_due = story.story_tags_due;
    // The load starts every value anew, on the replaced data.
    const loaded = next.load_state(saved, dropped) catch |failure| switch (failure) {
        // The story just wrote it.
        error.SaveInvalid, error.SaveVersion => unreachable,
        else => |other| return other,
    };
    const result: Reloaded = .{
        .dropped = loaded.dropped,
        .dropped_count = loaded.dropped_count,
        .changed_data = changed_data(story, &next, changed),
        .dropped_data = carried.dropped,
        .dropped_language = story.language() != null,
    };
    story.tell(.reload);
    next.observer = story.observer;
    story.* = next;
    assert(story.linked == linked);
    return result;
}

/// The translations of each document that a replacement goes on with.
fn carry_packs(story: *const Story, next: *Story) void {
    for (story.data_packs, 0..) |packs, data_file| {
        if (packs.len == 0) continue;
        const own = &story.documents[data_file].?;
        const path = path_of(story.linked, @intCast(data_file));
        const index = find_document(next.linked, path) orelse continue;
        const carried = &next.documents[index].?;
        if (carried.document.nodes.ptr == own.document.nodes.ptr) next.data_packs[index] = packs;
    }
}

/// The data file whose document's path is `path`.
fn find_document(linked: *const Linked, path: []const u8) ?u32 {
    for (0..linked.tree.data_files.len) |data_file| {
        const index: u32 = @intCast(data_file);
        if (std.mem.eql(u8, path_of(linked, index), path)) return index;
    }
    return null;
}

/// The loaded level's folder in `linked`, by its name, or none if it is gone.
fn level_of(story: *const Story, linked: *const Linked) u32 {
    if (story.level == none) return none;
    const before = &story.linked.tree;
    const tree = &linked.tree;
    const name = before.strings.get(before.folders[story.level].name);
    const id = tree.find_string(name) orelse return none;
    const target = tree.find(tree.folder_namespace(0), id) orelse return none;
    return if (target.kind == .folder) target.index else none;
}

/// The documents' paths of `after`'s data files that `before` lacks or reads other bytes of,
/// in `paths`.
fn changed_data(before: *const Story, after: *const Story, paths: [][]const u8) []const []const u8 {
    assert(paths.len == after.documents.len);
    var count: u32 = 0;
    for (after.documents, 0..) |*read, index| {
        const path = path_of(after.linked, @intCast(index));
        if (find_document(before.linked, path)) |other| {
            if (same_bytes(&before.documents[other].?, &read.*.?)) continue;
        }
        paths[count] = path;
        count += 1;
    }
    return paths[0..count];
}

fn same_bytes(left: *const Read, right: *const Read) bool {
    return std.mem.eql(u8, left.document.source, right.document.source) and
        std.mem.eql(u8, left.schema.source, right.schema.source);
}
