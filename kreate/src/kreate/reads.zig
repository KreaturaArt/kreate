//! What the host reads by path (spec §11.1.4, §11.1.9): a variable, a history and its
//! counts, and data, by the names a script uses. A value's text or set has its words in a
//! heap the caller gives, as the state's own words change with its next step. A marked text
//! reads in the story's language (§10.5), and so does a value of a data file that the language
//! has of its own (§10.1.7). A variable that took one holds the source's, and a struct, a map
//! or an array is the story's.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const state_module = @import("state.zig");

const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Story = story_module.Story;
const StartingEnv = compiler.story_starting.Env;
const Error = story_module.Error;
const Target = core.code.Target;
const Entry = compiler.story_state_keys.Entry;
const Tree = compiler.story_tree.Tree;
const NameTarget = @FieldType(compiler.story_tree.Slot, "target");
const Names = std.mem.SplitIterator(u8, .scalar);

/// What the first of `names` name, looked up from the root: a data file or a declaration,
/// `names` then at the ones past it. Folders, areas and characters are stepped through. Null
/// if nothing is there, or a folder.
pub fn find_first(tree: *const Tree, names: *Names) ?NameTarget {
    var namespace = tree.folder_namespace(0);
    for (0..limits.folder_depth_max + 2) |_| {
        const name = names.next() orelse return null;
        const id = tree.find_string(name) orelse return null;
        const target = tree.find(namespace, id) orelse return null;
        switch (target.kind) {
            .data_file => return target,
            .folder => namespace = tree.folder_namespace(target.index),
            .declaration => {
                const kind = tree.declarations[target.index].kind;
                const holds_names = kind == .area or kind == .character;
                if (!holds_names or names.peek() == null) return target;
                namespace = tree.declaration_namespace(target.index);
            },
        }
    }
    return null;
}

/// The area, cue or option whose path is `path` (§8.11.1): what has a history.
pub fn find_history(story: *const Story, path: []const u8) ?Entry {
    var buffer: [compiler.story_state_keys.key_bytes_max]u8 = undefined;
    for (story.linked.state_order) |entry| {
        if (entry.kind_of() == .variable or entry.kind_of() == .site) continue;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A key fits `key_bytes_max`.
        story.write_state_key(entry, &writer) catch unreachable;
        if (std.mem.eql(u8, writer.buffered(), path)) return entry;
    }
    return null;
}

/// `Story.get_value`.
pub fn value_at(story: *const Story, path: []const u8, heap: *Heap) Error!?Value {
    const top = heap.top;
    const starting = story.starting.printing();
    const value = try value_in(story, &starting, path, heap) orelse return null;
    switch (value) {
        .data, .plural => {},
        else => return value,
    }
    // The host may set a variable to it, which holds the story's.
    heap.top = top;
    return value_in(story, &story.starting, path, heap);
}

fn value_in(
    story: *const Story,
    starting: *const StartingEnv,
    path: []const u8,
    heap: *Heap,
) Error!?Value {
    var names = std.mem.splitScalar(u8, path, '.');
    if (find_first(&story.linked.tree, &names)) |target| switch (target.kind) {
        .data_file => {
            const root = starting.data_file_value(target.index, heap) catch |failure|
                return absent(failure);
            return step_through(starting, root, &names, heap);
        },
        .declaration => if (is_variable(story, target.index)) {
            const record = story.starting.buffers.records[target.index];
            const held = try story.state.read(record, heap) orelse return null;
            const value = starting.printed(held) catch |failure| return absent(failure);
            return step_through(starting, value, &names, heap);
        },
        .folder => unreachable,
    };
    const entry = find_history(story, path) orelse return null;
    // Whatever has a history has its count.
    const times = story.state.history(.times, target_of(entry)) catch unreachable;
    return .{ .truth = times > 0 };
}

/// `Story.get_history`.
pub fn history_at(
    story: *const Story,
    path: []const u8,
    history: state_module.History,
) Error!?i32 {
    const entry = find_history(story, path) orelse return null;
    return try story.state.history(history, target_of(entry));
}

/// `Story.plural_of`.
pub fn plural_of(story: *const Story, number: Value, path: []const u8, heap: *Heap) Error!?Value {
    const forms = try value_at(story, path, heap) orelse return null;
    return switch (forms) {
        .plural => |plural| form: {
            const starting = story.starting.printing();
            break :form translated(try starting.plural_form(number, plural, heap));
        },
        else => error.TypeMismatch,
    };
}

fn is_variable(story: *const Story, declaration: u32) bool {
    return story.linked.tree.declarations[declaration].kind == .variable;
}

/// The value the rest of `names` step to from `start`: a field, an entry, or a field of an
/// item's entry. A path has a step per name, so as many as it is long, at most.
fn step_through(
    starting: *const StartingEnv,
    start: Value,
    names: *Names,
    heap: *Heap,
) Error!?Value {
    var value = start;
    while (names.next()) |name| {
        value = starting.step(value, name, heap) catch |failure| return absent(failure);
    }
    return translated(value);
}

/// A marked text's translation, if it has one, in the place of the text.
fn translated(value: Value) Value {
    return if (value == .text) .{ .text = value.text.translated() } else value;
}

/// Null for a path that isn't there, one that steps into a number, say, and a `null`.
fn absent(failure: Error) Error!?Value {
    return switch (failure) {
        error.DataMissing, error.DataNull, error.TypeMismatch => null,
        else => failure,
    };
}

fn target_of(entry: Entry) Target {
    const kind: Target.Kind = switch (entry.kind_of()) {
        .area => .area,
        .cue => .cue,
        .option => .option,
        .variable, .site => unreachable,
    };
    return .of(kind, entry.record);
}
