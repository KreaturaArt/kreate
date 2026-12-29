//! Resets (spec §8.12): `@reset(folder, …)` and a host's `reset(paths)` set back what lasts
//! an attempt, everything declared under the folders named, their subfolders included.
//!
//! A folder's or character's variable gets its starting value, worked out again; an area's
//! holds none, as before its first visit (§4.2.1). The histories of cues, options and
//! areas go back to empty, and a shuffled area's round and a variation site's counter and
//! order to their start. The pick number, the streams, the event queue and the level stay.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const state_module = @import("state.zig");
const story_module = @import("story.zig");
const run_module = @import("run.zig");

const Value = runtime.values.Value;
const Target = core.code.Target;
const Tree = compiler.story_tree.Tree;
const Story = story_module.Story;
const Error = run_module.Error;
const none = state_module.none;

/// The folders of a reset: at most `limits.folders_per_reset_max`, none the root.
pub const Folders = struct {
    folders: [limits.folders_per_reset_max]u32 = undefined,
    count: u32 = 0,

    fn holds(folders: *const Folders, tree: *const Tree, folder: u32) bool {
        for (folders.folders[0..folders.count]) |named| {
            if (is_under(tree, folder, named)) return true;
        }
        return false;
    }
};

/// `@reset(folder, …)` (§8.12.1): its arguments, the folders' references.
pub fn reset_given(story: *Story, given: []const Value) Error!void {
    assert(given.len <= limits.folders_per_reset_max);
    var folders: Folders = .{};
    for (given) |value| {
        if (value != .reference) return error.TypeMismatch;
        const target: Target = @bitCast(value.reference.target);
        if (target.kind != .folder or target.index == 0) return error.TypeMismatch;
        folders.folders[folders.count] = target.index;
        folders.count += 1;
    }
    return reset(story, &folders);
}

/// `reset(paths)` (§8.12.4, §11.1.10) while the story idles: each path a folder's, its
/// names the folders' from the root down, `fair` or `fair.stalls`.
pub fn reset_paths(story: *Story, paths: []const []const u8) Error!void {
    if (story.state.running) return error.RunActive;
    if (paths.len > limits.folders_per_reset_max) return error.ResetLimit;
    var folders: Folders = .{};
    for (paths) |path| {
        folders.folders[folders.count] = try find_folder(&story.linked.tree, path);
        folders.count += 1;
    }
    return reset(story, &folders);
}

/// Sets back everything under `folders` (§8.12.1). The current area's folder can't be one
/// of them during a run (§8.12.3).
fn reset(story: *Story, folders: *const Folders) Error!void {
    const state = &story.state;
    const linked = story.linked;
    const tree = &linked.tree;
    if (state.running) {
        const declaration = linked.tables.areas[state.area].declaration.to_int();
        if (folders.holds(tree, tree.declarations[declaration].folder)) {
            return error.ResetCurrentArea;
        }
    }
    try reset_variables(story, folders);
    for (linked.tables.cues, state.cues) |cue, *history| {
        if (folders.holds(tree, tree.declarations[cue.declaration.to_int()].folder)) {
            history.* = .{};
        }
    }
    for (story.places.option_folders, state.options) |folder, *history| {
        if (folders.holds(tree, folder)) history.* = .{};
    }
    for (linked.tables.areas, 0..) |area, record| {
        if (!folders.holds(tree, tree.declarations[area.declaration.to_int()].folder)) continue;
        state.areas[record] = .{};
        state.round_turns[record] = area.cues.count;
        state.round_lasts[record] = none;
    }
    forget_visits(story, folders);
    for (story.places.site_folders, state.sites) |folder, *site| {
        if (folders.holds(tree, folder)) site.* = .{};
    }
}

/// A character's side cue outside `folders` that last joined an area under them, and its
/// options, keep their counts, but that visit is no more: the area's visits start again from
/// 1, and a new one isn't the one that the cue played in.
fn forget_visits(story: *Story, folders: *const Folders) void {
    const tree = &story.linked.tree;
    const areas = story.linked.tables.areas;
    const state = &story.state;
    for (state.cues, story.places.cue_areas) |*history, own_area| {
        if (own_area != none or history.visit.area == none) continue;
        const declaration = areas[history.visit.area].declaration.to_int();
        if (folders.holds(tree, tree.declarations[declaration].folder)) history.forget_visit();
    }
    for (state.options, story.places.option_areas) |*history, own_area| {
        if (own_area != none or history.visit.area == none) continue;
        const declaration = areas[history.visit.area].declaration.to_int();
        if (folders.holds(tree, tree.declarations[declaration].folder)) history.forget_visit();
    }
}

/// Every variable under `folders` set back: an area's to none, any other's to its starting
/// value.
fn reset_variables(story: *Story, folders: *const Folders) Error!void {
    const tree = &story.linked.tree;
    for (story.linked.tables.variables, 0..) |variable, record| {
        const declaration = tree.declarations[variable.declaration.to_int()];
        if (!folders.holds(tree, declaration.folder)) continue;
        if (declaration.scope != none and tree.declarations[declaration.scope].kind == .area) {
            story.state.held[record] = false;
            continue;
        }
        try story.start_value(@intCast(record));
    }
}

/// Whether `folder` is `ancestor` or inside it.
fn is_under(tree: *const Tree, folder: u32, ancestor: u32) bool {
    assert(ancestor != 0);
    var current = folder;
    for (0..limits.folder_depth_max + 1) |_| {
        if (current == ancestor) return true;
        if (current == 0) return false;
        current = tree.folders[current].parent;
    }
    unreachable;
}

/// The folder at `path`, its names the folders' from the root down: never the root.
fn find_folder(tree: *const Tree, path: []const u8) Error!u32 {
    var folder: u32 = 0;
    var names = std.mem.splitScalar(u8, path, '.');
    for (0..limits.folder_depth_max + 1) |_| {
        const name = names.next() orelse break;
        const id = tree.find_string(name) orelse return error.UnknownPath;
        const target = tree.find(tree.folder_namespace(folder), id) orelse
            return error.UnknownPath;
        if (target.kind != .folder) return error.UnknownPath;
        folder = target.index;
    } else return error.UnknownPath;
    if (folder == 0) return error.UnknownPath;
    return folder;
}
