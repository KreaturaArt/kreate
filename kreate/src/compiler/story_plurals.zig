//! The plural texts of the story's data (spec §3.6.7, §13.2.7): the forms of a field marked
//! `kreate: plural` are one for each plural category of the source language, in CLDR's order,
//! so a count that doesn't match is a form too many or one that is missing. A document that
//! replaces a data file at run isn't held to it: the last form stands for a missing one.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_data = @import("story_data.zig");
const story_documents = @import("story_documents.zig");
const story_files = @import("story_files.zig");

const Sink = story_diagnostics.Sink;
const Language = core.languages.Language;
const Category = core.languages.Category;
const Read = story_data.Read;

/// Checks each plural text in each data file that read, against `source`, the language the
/// story is written in.
pub fn check(
    imported: *const story_import.Imported,
    tree: *const story_tree.Tree,
    documents: *const story_documents.Documents,
    source: Language,
    sink: *Sink,
) void {
    assert(documents.reads.len == tree.data_files.len);
    for (tree.data_files, documents.reads) |data_file, *maybe_read| {
        const read = if (maybe_read.*) |*it| it else continue;
        check_read(imported.listing.files[data_file.document], read, source, sink);
    }
}

/// Checks each plural text of `read`, `file`'s: a data file's or a tool file's.
pub fn check_read(file: story_files.File, read: *const Read, source: Language, sink: *Sink) void {
    assert(file.kind == .document);
    for (read.found.list()) |name| {
        if (name.kind != .plural) continue;
        const found = read.document.node(name.node);
        assert(found.tag == .array);
        if (found.child_count == source.forms_count()) continue;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        // Two numbers, at most six categories and a few words fit.
        const message = std.fmt.bufPrint(&buffer, "{f}", .{
            Fault{ .forms = found.child_count, .source = source },
        }) catch unreachable;
        const place = story_data.place_of(file.bytes, found.start);
        sink.add(file.path, .data, place, message);
    }
}

/// `3 plural forms, and the source language has 2: one, other`.
const Fault = struct {
    forms: u32,
    source: Language,

    pub fn format(fault: Fault, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const expected = fault.source.forms_count();
        assert(fault.forms != expected);
        const plural = if (fault.forms == 1) "" else "s";
        const head = "{d} plural form{s}, and the source language has {d}: ";
        try writer.print(head, .{ fault.forms, plural, expected });
        var categories = fault.source.categories().iterator();
        var written: u32 = 0;
        while (categories.next()) |category| : (written += 1) {
            if (written > 0) try writer.writeAll(", ");
            try writer.writeAll(@tagName(@as(Category, category)));
        }
        assert(written == expected);
    }
};
