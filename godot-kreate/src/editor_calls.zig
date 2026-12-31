//! What the plugin's scripts in the editor ask of it: the dock (spec §12.5.2) and the inspector's
//! box (§12.5.3). They have the look, and the scene; the story is here.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const actor_line = @import("actor_line.zig");
const members = @import("members.zig");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const Facts = @import("story_facts.zig").Facts;
const KreateEditorPlugin = @import("editor_plugin.zig").KreateEditorPlugin;

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const ProjectSettings = godot.class.ProjectSettings;
const String = godot.builtin.String;

pub fn register(class: anytype) void {
    const T = KreateEditorPlugin;
    members.add_method(class, T, "get_story_folder", .{});
    members.add_method(class, T, "get_story_errors", .{});
    members.add_method(class, T, "get_story_actors", .{ .elements = "Dictionary" });
    members.add_method(class, T, "get_story_answers", .{ .elements = "Dictionary" });
    members.add_method(class, T, "get_story_notes", .{ .elements = "Dictionary" });
    members.add_method(class, T, "propose_actor", .{ .names = &.{ "character", "node_name" } });
    members.add_method(class, T, "begin_trial", .{});
    members.add_method(class, T, "run_trial", .{ .names = &.{"command"} });
    members.add_signal(class, T, "story_linked", struct {}, "");
}

/// The story's folder in the project, `res://story`.
pub fn get_story_folder(plugin: *KreateEditorPlugin) String {
    const story = plugin.story orelse return .init();
    return variants.string_of(story.watch.folder);
}

/// The errors of the story as its files are now, a line each, `fair/fair.krt:3:5: …`. Empty when
/// it has none.
pub fn get_story_errors(plugin: *KreateEditorPlugin) String {
    const story = plugin.story orelse return .init();
    return variants.string_of(story.errors);
}

/// The facts of the last story without an error, or null.
fn facts_of(plugin: *KreateEditorPlugin) ?Facts {
    const story = plugin.story orelse return null;
    const good = story.good orelse return null;
    return .{ .linked = good.linking.linked.?, .folder = story.watch.folder };
}

pub fn get_story_actors(plugin: *KreateEditorPlugin) Array {
    const facts = facts_of(plugin) orelse return variants.array_of_tag(.dictionary);
    return facts.actors(plugin.allocator) catch @panic("out of memory");
}

pub fn get_story_answers(plugin: *KreateEditorPlugin) Array {
    const facts = facts_of(plugin) orelse return variants.array_of_tag(.dictionary);
    return facts.answers();
}

pub fn get_story_notes(plugin: *KreateEditorPlugin) Array {
    const facts = facts_of(plugin) orelse return variants.array_of_tag(.dictionary);
    return facts.notes(plugin.allocator) catch @panic("out of memory");
}

/// What gives the character at the path `character` an actor for the node called `node_name`:
/// `handle`, and the `file` with its text `before` and `after`. Or `error`, why it can't be.
pub fn propose_actor(
    plugin: *KreateEditorPlugin,
    character: String,
    node_name: String,
) Dictionary {
    var answer: Dictionary = .init();
    const story = plugin.story orelse return answer;
    const good = story.good orelse return refused(&answer, "there is no story");
    if (story.failing) return refused(&answer, "the story has errors: mend them first");
    var path_buffer: [variants.text_bytes_max]u8 = undefined;
    var name_buffer: [variants.text_bytes_max]u8 = undefined;
    const path = variants.bytes_of(character, &path_buffer) orelse "";
    const name = variants.bytes_of(node_name, &name_buffer) orelse "";
    var handle_buffer: actor_line.HandleBuffer = undefined;
    const handle = actor_line.handle_of(name, &handle_buffer);
    if (handle.len == 0) {
        return refused(&answer, "the node's name has no letter or digit for a handle");
    }
    var arena: std.heap.ArenaAllocator = .init(plugin.allocator);
    defer arena.deinit();
    var errors_buffer: [reports.text_bytes_max]u8 = undefined;
    var errors: std.Io.Writer = .fixed(&errors_buffer);
    const proposed = actor_line.propose(arena.allocator(), good, path, handle, &errors);
    const change = proposed catch |failure|
        switch (failure) {
            error.OutOfMemory => @panic("out of memory"),
            error.NotOffstage => return refused(&answer, "no character without an actor"),
            error.NotLinked => return refused(&answer, errors.buffered()),
        };
    var file_buffer: [2 * variants.text_bytes_max]u8 = undefined;
    const file = std.fmt.bufPrint(&file_buffer, "{s}/{s}", .{
        story.watch.folder, good.files[change.file].path,
    }) catch unreachable;
    variants.put(&answer, "handle", variants.variant_of_text(handle));
    variants.put(&answer, "file", variants.variant_of_text(file));
    variants.put(&answer, "before", variants.variant_of_text(change.before));
    variants.put(&answer, "after", variants.variant_of_text(change.after));
    return answer;
}

fn refused(answer: *Dictionary, why: []const u8) Dictionary {
    assert(why.len > 0);
    variants.put(answer, "error", variants.variant_of_text(why));
    return answer.*;
}

/// Starts a story to try events on, in place of the one before. False without a story.
// lint: allow recursion: it calls the story's.
pub fn begin_trial(plugin: *KreateEditorPlugin) bool {
    const story = plugin.story orelse return false;
    var folder = variants.string_of(story.watch.folder);
    defer folder.deinit();
    var whole = ProjectSettings.globalizePath(folder);
    defer whole.deinit();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const place = variants.bytes_of(whole, &buffer) orelse return false;
    return story.begin_trial(place) != null;
}

/// What came of a console's `command` in the story that is tried: `send talk(fair.fenn)`, `1`.
/// Empty when none is: a save of the story ends it.
pub fn run_trial(plugin: *KreateEditorPlugin, command: String) String {
    const story = plugin.story orelse return .init();
    const trial = story.trial orelse return .init();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const line = variants.bytes_of(command, &buffer) orelse {
        return variants.string_of("the command is too long\n");
    };
    return variants.string_of(trial.run(line));
}
