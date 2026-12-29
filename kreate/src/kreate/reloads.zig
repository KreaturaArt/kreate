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
const story_module = @import("story.zig");
const loads = @import("loads.zig");

const Carver = compiler.memory_carver.Carver;
const Linked = compiler.story_linked.Linked;
const Story = story_module.Story;
const none = std.math.maxInt(u32);

pub const Reloaded = struct {
    /// What the new story no longer has a place for (§8.11.5), as many as the caller's
    /// buffer holds, and how many there were.
    dropped: []const loads.Dropped,
    dropped_count: u32,
    /// The data files whose document or schema changed or is new, by their documents' paths
    /// in the story: `cards.ziggy`. A core that decodes one itself decodes it again.
    changed_data: []const []const u8,
};

pub const Error = error{
    /// A pick or a `resume` waits for its step: reload after it.
    StepPending,
} || story_module.Error;

/// The bytes of memory a reload of `story` onto `linked` needs: the new story's, and the
/// save it is loaded from, whose keys and names `Reloaded.dropped` shows.
// lint: allow recursion: it calls `Story.memory_bytes`, not itself.
pub fn memory_bytes(story: *const Story, linked: *const Linked) error{StepPending}!u64 {
    var carver: Carver = .counting_only;
    _ = carver.take_aligned_bytes(Story.memory_bytes(linked));
    _ = carver.take([]const u8, linked.tree.data_files.len);
    _ = carver.take(u8, try story.save_bytes());
    return carver.used;
}

/// Puts the story of `linked` in `story`'s place, in `memory`, `memory_bytes` long, with its
/// state and its level. A use that waits is over first: until then it is refused with
/// `UseWaiting` (§11.3.7). The host is asked again which externs it binds, by the new
/// story's records.
pub fn reload(
    story: *Story,
    linked: *const Linked,
    memory: []align(story_module.alignment_max) u8,
    dropped: []loads.Dropped,
) Error!Reloaded {
    if (story.run.stepping) return error.EventInStep;
    if (story.run.use_waiting and !story.run.resumed) return error.UseWaiting;
    assert(memory.len >= try memory_bytes(story, linked));
    var carver: Carver = .init(memory);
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
    next.level = level_of(story, linked);
    next.story_tags_due = story.story_tags_due;
    const loaded = next.load_state(saved, dropped) catch |failure| switch (failure) {
        // The story just wrote it.
        error.SaveInvalid, error.SaveVersion => unreachable,
        else => |other| return other,
    };
    const result: Reloaded = .{
        .dropped = loaded.dropped,
        .dropped_count = loaded.dropped_count,
        .changed_data = changed_data(story.linked, linked, changed),
    };
    story.* = next;
    assert(story.linked == linked);
    return result;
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

/// The documents' paths of `after`'s data files that `before` lacks or has with other bytes,
/// in `paths`.
fn changed_data(
    before: *const Linked,
    after: *const Linked,
    paths: [][]const u8,
) []const []const u8 {
    assert(paths.len == after.tree.data_files.len);
    var count: u32 = 0;
    for (after.tree.data_files, 0..) |data_file, index| {
        const path = after.files[data_file.document].path;
        const unchanged = for (before.tree.data_files, 0..) |other, other_index| {
            if (!std.mem.eql(u8, before.files[other.document].path, path)) continue;
            break same_bytes(before, @intCast(other_index), after, @intCast(index));
        } else false;
        if (unchanged) continue;
        paths[count] = path;
        count += 1;
    }
    return paths[0..count];
}

fn same_bytes(before: *const Linked, before_index: u32, after: *const Linked, index: u32) bool {
    // A linked story's data files all read.
    const left = &before.documents.reads[before_index].?;
    const right = &after.documents.reads[index].?;
    return std.mem.eql(u8, left.document.source, right.document.source) and
        std.mem.eql(u8, left.schema.source, right.schema.source);
}
