//! The link (spec §3, §13.2): an imported story's units made one story, in one block of the
//! caller's memory, `memory_bytes(imported)` long. Each step takes its buffers from the
//! block, in order, and nothing allocates:
//!
//! 1. the tree of folders and declarations (story_tree.zig), and the names resolved in it
//!    (story_resolve.zig);
//! 2. the checks of each reference's form, of routine uses, of `on` lines, and of what a
//!    starting value may reach (story_forms.zig, story_routines.zig, story_answers.zig,
//!    story_reach.zig);
//! 3. the data files read again (story_documents.zig), and the paths into them and for the
//!    host followed (story_paths.zig, story_references.zig); the tool files read and
//!    checked (story_tools.zig), and data's plural texts, by the manifest's source language
//!    (story_plurals.zig);
//! 4. the types worked out (story_types.zig), then the steps through a variable, the keys of
//!    `@field`, the typed arguments and the uses of plural texts checked, and the areas that
//!    answer an event with data (story_paths.zig, story_keys.zig, story_event_data.zig);
//! 5. the lock file of line IDs read, if the story has one (story_line_ids.zig);
//! 6. the linked story merged, its lines given their IDs, and patched (story_linked.zig),
//!    when no step reported a diagnostic.
//!
//! Every step runs, so one link reports all it finds.

const std = @import("std");
const assert = std.debug.assert;
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");
const story_routines = @import("story_routines.zig");
const story_answers = @import("story_answers.zig");
const story_reach = @import("story_reach.zig");
const story_documents = @import("story_documents.zig");
const story_event_data = @import("story_event_data.zig");
const story_text_templates = @import("story_text_templates.zig");
const story_tools = @import("story_tools.zig");
const story_paths = @import("story_paths.zig");
const story_references = @import("story_references.zig");
const story_types = @import("story_types.zig");
const story_plurals = @import("story_plurals.zig");
const story_keys = @import("story_keys.zig");
const story_line_ids = @import("story_line_ids.zig");
const story_linked = @import("story_linked.zig");

const Carver = memory_carver.Carver;
const Imported = story_import.Imported;
const PathEnd = story_paths.PathEnd;

/// What the link worked out, in its memory: each step's result, and the story.
pub const Linking = struct {
    tree: story_tree.Tree,
    resolved: story_resolve.Resolved,
    facts: []const story_forms.Facts,
    documents: story_documents.Documents,
    ends: []const PathEnd,
    types: []const story_types.Type,
    tools: story_tools.Tools,
    /// The story, when no step reported a diagnostic.
    story: ?story_linked.Linked,
};

/// Each step's memory: at most, from `imported` alone, or exactly, from what the steps
/// before it gave.
const Sizes = struct {
    tree: u64,
    resolve: u64,
    forms: u64,
    routines: u64,
    answers: u64,
    reach: u64,
    documents: u64,
    tools: u64,
    resolutions: u32,
    types: u64,
    keys: u64,
    event_data: u64,
    line_ids: u64,
    linked: u64,
    patch: u64,

    /// The most any link of `imported` needs, before its tree is built.
    fn at_most(imported: *const Imported) Sizes {
        const declarations = story_tree.declarations_max(imported);
        const resolutions = resolutions_of(imported);
        return .{
            .tree = story_tree.memory_bytes(imported),
            .resolve = story_resolve.memory_bytes(imported),
            .forms = story_forms.memory_bytes(declarations),
            .routines = story_routines.memory_bytes(declarations, resolutions),
            .answers = story_answers.memory_bytes(imported),
            .reach = story_reach.memory_bytes(imported, declarations),
            .documents = story_documents.memory_bytes_max(imported),
            .tools = story_tools.memory_bytes(imported),
            .resolutions = resolutions,
            .types = story_types.memory_bytes(imported, declarations),
            .keys = story_keys.memory_bytes(imported),
            .event_data = story_event_data.memory_bytes(imported),
            .line_ids = story_line_ids.memory_bytes(imported),
            .linked = story_linked.memory_bytes(imported),
            .patch = story_linked.patch_memory_bytes(imported, declarations),
        };
    }

    /// Carves each step's memory, in the order the steps take it.
    /// What the parts after the tree need, now that it is built.
    fn after(most: Sizes, imported: *const Imported, tree: *const story_tree.Tree) Sizes {
        const declarations: u32 = @intCast(tree.declarations.len);
        var sizes = most;
        sizes.tree = 0;
        sizes.forms = story_forms.memory_bytes(declarations);
        sizes.routines = story_routines.memory_bytes(declarations, most.resolutions);
        sizes.reach = story_reach.memory_bytes(imported, declarations);
        sizes.documents = story_documents.memory_bytes(imported, tree);
        sizes.types = story_types.memory_bytes(imported, declarations);
        sizes.patch = story_linked.patch_memory_bytes(imported, declarations);
        assert(sizes.documents <= most.documents);
        return sizes;
    }

    fn carve(sizes: Sizes, carver: *Carver) Memory {
        return .{
            .tree = carver.take_aligned_bytes(sizes.tree),
            .resolve = carver.take_aligned_bytes(sizes.resolve),
            .forms = carver.take_aligned_bytes(sizes.forms),
            .routines = carver.take_aligned_bytes(sizes.routines),
            .answers = carver.take_aligned_bytes(sizes.answers),
            .reach = carver.take_aligned_bytes(sizes.reach),
            .documents = carver.take_aligned_bytes(sizes.documents),
            .tools = carver.take_aligned_bytes(sizes.tools),
            .ends = carver.take(PathEnd, sizes.resolutions),
            .types = carver.take_aligned_bytes(sizes.types),
            .keys = carver.take_aligned_bytes(sizes.keys),
            .event_data = carver.take_aligned_bytes(sizes.event_data),
            .line_ids = carver.take_aligned_bytes(sizes.line_ids),
            .linked = carver.take_aligned_bytes(sizes.linked),
            .patch = carver.take_aligned_bytes(sizes.patch),
        };
    }
};

const Bytes = []align(memory_carver.alignment_max) u8;

const Memory = struct {
    tree: Bytes,
    resolve: Bytes,
    forms: Bytes,
    routines: Bytes,
    answers: Bytes,
    reach: Bytes,
    documents: Bytes,
    tools: Bytes,
    ends: []PathEnd,
    types: Bytes,
    keys: Bytes,
    event_data: Bytes,
    line_ids: Bytes,
    linked: Bytes,
    patch: Bytes,
};

fn resolutions_of(imported: *const Imported) u32 {
    var references: u32 = 0;
    for (0..imported.units.len) |index| {
        references += @intCast(imported.unit(@intCast(index)).references.len);
    }
    assert(references <= std.math.maxInt(u32));
    return references;
}

/// The bytes of memory `link` needs for `imported`.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    _ = Sizes.at_most(imported).carve(&carver);
    assert(carver.used > 0);
    return carver.used;
}

/// Links `imported`, which didn't fail, in `memory`, `memory_bytes(imported)` long, and
/// reports to its sink. The result lives in `memory`.
pub fn link(imported: *Imported, memory: Bytes) Linking {
    assert(!imported.failed());
    assert(memory.len >= memory_bytes(imported));
    const sink = &imported.sink;
    const total_before = sink.total();
    const at_most: Sizes = .at_most(imported);
    var carver: Carver = .init(memory);
    // The tree's memory is the same at most and exactly: the rest follows from the tree.
    const tree_memory = carver.take_aligned_bytes(at_most.tree);
    const tree = story_tree.build(imported, tree_memory, sink);
    const parts = at_most.after(imported, &tree).carve(&carver);
    const resolved = story_resolve.resolve(imported, &tree, parts.resolve, sink);
    const facts = story_forms.check(imported, &tree, &resolved, parts.forms, sink);
    story_routines.check(imported, &tree, &resolved, parts.routines, sink);
    story_answers.check(imported, &tree, &resolved, facts, parts.answers, sink);
    story_reach.check(imported, &tree, &resolved, parts.reach, sink);
    const documents = story_documents.read(imported, &tree, parts.documents);
    story_paths.check(imported, &tree, &resolved, facts, &documents, parts.ends, sink);
    story_references.check(imported, &tree, &documents, sink);
    const tools = story_tools.check(imported, &tree, &resolved, parts.tools, sink);
    if (tools.source) |source| {
        story_plurals.check(imported, &tree, &documents, source, sink);
        story_text_templates.check(imported, &tree, &documents, source, sink);
    }
    const types = story_types.work_out(
        imported,
        &tree,
        &resolved,
        facts,
        &documents,
        parts.ends,
        parts.types,
    );
    const ends = parts.ends;
    story_paths.check_variables(imported, &tree, &resolved, facts, &documents, types, ends, sink);
    const reader: story_types.Reader = .{
        .imported = imported,
        .tree = &tree,
        .resolved = &resolved,
        .documents = &documents,
        .ends = parts.ends,
        .types = types,
    };
    story_keys.check(imported, &reader, facts, parts.keys, sink);
    story_event_data.check(imported, &tree, &resolved, types, parts.event_data, sink);
    const lock = story_line_ids.read(imported, parts.line_ids, sink);
    var result: Linking = .{
        .tree = tree,
        .resolved = resolved,
        .facts = facts,
        .documents = documents,
        .ends = parts.ends,
        .types = types,
        .tools = tools,
        .story = null,
    };
    if (sink.total() > total_before) return result;
    var story = story_linked.merge(imported, &tree, parts.linked);
    if (lock) |*found| {
        const tag_schema = if (documents.tag_schema) |*schema| schema else null;
        story.line_ids =
            story_line_ids.assign(imported, &story, found, tag_schema, parts.line_ids);
    }
    const typing: story_linked.Typing = .{ .types = types, .facts = facts };
    story_linked.patch(&story, imported, &resolved, parts.ends, typing, &tools, parts.patch);
    story.documents = documents;
    result.story = story;
    return result;
}
