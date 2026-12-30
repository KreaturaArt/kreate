//! The text templates of the story's data (spec §3.6.11, §13.2.7), each checked as the source
//! language has it: a form a template can't hold, a slot its struct lacks and a text over its
//! LIMIT are told at their place in the data file.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const kreate_data = @import("kreate_data");
const story_data = @import("story_data.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_documents = @import("story_documents.zig");
const story_import = @import("story_import.zig");
const story_tree = @import("story_tree.zig");
const text_template = @import("text_template.zig");

/// Checks each text template of each data file that read, against `source`, the language the
/// story is written in.
pub fn check(
    imported: *const story_import.Imported,
    tree: *const story_tree.Tree,
    documents: *const story_documents.Documents,
    source: core.Language,
    sink: *story_diagnostics.Sink,
) void {
    assert(documents.reads.len == tree.data_files.len);
    for (tree.data_files, documents.reads, 0..) |data_file, *maybe_read, index| {
        const read = if (maybe_read.*) |*it| it else continue;
        const file = imported.listing.files[data_file.document];
        for (read.found.list()) |name| {
            if (name.kind != .template) continue;
            const marker = read.schema.members[name.member].marker;
            const slots: text_template.Slots = .{
                .tree = tree,
                .documents = documents,
                .data_file = @intCast(index),
                .declaration = marker.slots,
            };
            // A slot whose enum has no map is told by story_data.zig.
            if (lacks_map(&slots)) continue;
            var buffer: [limits.text_value_bytes_max]u8 = undefined;
            const text = text_template.text_at(&read.document, name.node, &buffer).?;
            var fault: text_template.Fault = .{};
            const rules: text_template.Rules = .{ .language = source, .limit = marker.limit };
            text_template.check(&slots, &rules, text, &fault) catch {
                const node = read.document.node(name.node);
                const written = read.document.text(name.node);
                const offset = kreate_data.values.offset_in(node.tag, written, fault.offset);
                const place = story_data.place_of(file.bytes, node.start + offset);
                sink.add(file.path, .data, place, fault.message());
            };
        }
    }
}

fn lacks_map(slots: *const text_template.Slots) bool {
    const schema = slots.schema();
    const first = schema.declarations[slots.declaration].first_member;
    for (schema.members_of(slots.declaration), first..) |member, slot| {
        if (member.marker.kind == .item and slots.map_of(@intCast(slot)) == null) return true;
    }
    return false;
}
