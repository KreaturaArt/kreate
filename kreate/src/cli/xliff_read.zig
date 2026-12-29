//! Reads a catalog from an XLIFF 2.0 file (spec §10.3.12), as `kreate export --format xliff`
//! writes it (catalog_xliff.zig) and a translation tool gives it back: units whose codes have
//! their data, with notes and states. What else a tool adds, other namespaces' elements among
//! it, is left out.
//!
//! The file is anyone's, and xmlread, which reads its XML, expands the entities that a DTD
//! declares without a limit. XLIFF has no DTD, so a file with one is refused before xmlread
//! sees it, as is one that isn't UTF-8. How deep its elements stand has a limit here.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const xml = @import("xml");

const Allocator = std.mem.Allocator;
const Remark = compiler.catalog_import.Remark;
const catalog_xliff = compiler.catalog_xliff;
const limits = core.limits;

pub const Error = compiler.po_read.Error;

/// XLIFF nests its groups and a text's codes; kreate's own files are 9 deep at most.
const depth_max = 64;

const Element = enum {
    xliff,
    file,
    group,
    unit,
    notes,
    note,
    originalData,
    data,
    segment,
    ignorable,
    source,
    target,
    ph,
    pc,
    sc,
    ec,
    cp,
    mrk,
    sm,
    em,
    /// None of XLIFF's own, or in one that is none.
    other,

    /// Whether it may stand in `parent`, null for the file itself.
    fn fits(element: Element, parent: ?Element) bool {
        const outer = parent orelse return element == .xliff;
        return switch (element) {
            .xliff => false,
            .file => outer == .xliff,
            .group, .unit => outer == .file or outer == .group,
            .notes => outer == .file or outer == .group or outer == .unit,
            .note => outer == .notes,
            .originalData, .segment, .ignorable => outer == .unit,
            .data => outer == .originalData,
            .source, .target => outer == .segment or outer == .ignorable,
            .cp => outer == .data or outer.has_codes(),
            .ph, .pc, .sc, .ec, .mrk, .sm, .em => outer.has_codes(),
            .other => true,
        };
    }

    fn has_codes(element: Element) bool {
        return switch (element) {
            .source, .target, .pc, .mrk => true,
            else => false,
        };
    }

    /// Whether the characters in it are a text's.
    fn has_text(element: Element) bool {
        return element.has_codes() or element == .note or element == .data;
    }
};

const Frame = struct {
    element: Element,
    /// What a `pc` ends with.
    code_end: []const u8 = "",
};

/// A unit as far as it was read.
const Unit = struct {
    line: u32,
    id: []const u8,
    /// The first thing that is wrong with it.
    fault: ?[]const u8 = null,
    data: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// The ID of the data being read.
    data_id: []const u8 = "",
    category: ?catalog_xliff.Category = null,
    about: []const u8 = "",
    comments: std.ArrayList([]const u8) = .empty,
    segments: u32 = 0,
    is_fuzzy: bool = false,
    source: []const u8 = "",
    target: []const u8 = "",
};

/// Reads `source`, the file at `path`, a catalog of `target`, to memory of `arena`; `gpa` is
/// for the parser's own.
pub fn read(
    gpa: Allocator,
    arena: Allocator,
    path: []const u8,
    source: []const u8,
    target: *const compiler.catalog.Target,
    diagnostic: *kreate_data.Diagnostic,
) Error!compiler.catalog_import.Returned {
    try compiler.po_read.check_bytes(path, source, diagnostic);
    if (std.mem.indexOf(u8, source, "<!DOCTYPE")) |offset| {
        diagnostic.set(path, source, @intCast(offset), "an XLIFF file has no DTD: kreate " ++
            "reads none", .{});
        return error.CatalogInvalid;
    }
    var bytes: std.Io.Reader = .fixed(source);
    var item_arena: std.heap.ArenaAllocator = .init(gpa);
    defer item_arena.deinit();
    var reader: Reader = .{
        .arena = arena,
        .path = path,
        .file = source,
        .catalog_target = target,
        .diagnostic = diagnostic,
        .parser = xml.pull.parser(gpa, &bytes),
    };
    defer reader.parser.deinit();
    reader.parser.enableDiagnostics(&reader.xml_diagnostics);
    // Each item takes bytes of the file.
    while (try reader.next_item(item_arena.allocator())) |*item| {
        try reader.read_item(item);
        _ = item_arena.reset(.retain_capacity);
    }
    assert(reader.frames.is_empty() and reader.unit == null);
    return .{
        .entries = reader.entries.items,
        .faults = reader.faults.items,
        .has_comments = reader.has_notes,
    };
}

const Reader = struct {
    arena: Allocator,
    path: []const u8,
    file: []const u8,
    catalog_target: *const compiler.catalog.Target,
    diagnostic: *kreate_data.Diagnostic,
    parser: xml.pull.Parser,
    xml_diagnostics: xml.Diagnostics = .init,
    /// Before the names of XLIFF's own elements, with its colon: `xlf:`.
    prefix: []const u8 = "",
    frames: core.BoundedStack(Frame, depth_max) = .{},
    unit: ?Unit = null,
    /// The text being read: a source, a target, a code's data or a note.
    text: std.ArrayList(u8) = .empty,
    has_notes: bool = false,
    entries: std.ArrayList(compiler.po.Entry) = .empty,
    faults: std.ArrayList(Remark) = .empty,

    /// The line the parser is at, from 1.
    fn line(reader: *const Reader) u32 {
        return @intCast(@min(reader.parser.cpr.line + 1, reader.file.len + 1));
    }

    fn fail(
        reader: *Reader,
        comptime format: []const u8,
        arguments: anytype,
    ) error{CatalogInvalid} {
        const cpr = &reader.parser.cpr;
        const offset = offset_of(reader.file, cpr.line, cpr.col);
        reader.diagnostic.set(reader.path, reader.file, offset, format, arguments);
        return error.CatalogInvalid;
    }

    /// Keeps the unit out of the catalog, for the first reason there is.
    fn refuse(reader: *Reader, comptime format: []const u8, arguments: anytype) Error!void {
        const unit = &reader.unit.?;
        if (unit.fault == null) {
            unit.fault = try std.fmt.allocPrint(reader.arena, format, arguments);
        }
    }

    fn next_item(reader: *Reader, arena: Allocator) Error!?xml.pull.XmlItem {
        return reader.parser.next(arena) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotWellFormed => {
                const found = &reader.xml_diagnostics;
                assert(found.line > 0 and found.column > 0);
                const offset = offset_of(reader.file, found.line - 1, found.column - 1);
                const text = "this isn't XML: {s}";
                reader.diagnostic.set(reader.path, reader.file, offset, text, .{found.message});
                return error.CatalogInvalid;
            },
            else => return reader.fail("this isn't XML: {t}", .{failure}),
        };
    }

    fn read_item(reader: *Reader, item: *const xml.pull.XmlItem) Error!void {
        switch (item.*) {
            .xml_decl => |declaration| {
                const encoding = declaration.encoding orelse return;
                for ([_][]const u8{ "UTF-8", "US-ASCII" }) |fine| {
                    if (std.ascii.eqlIgnoreCase(encoding, fine)) return;
                }
                return reader.fail("the file names the encoding '{s}': kreate reads UTF-8", .{
                    encoding,
                });
            },
            // Refused before the parser ran.
            .doctype => unreachable,
            .pi, .comment => {},
            .start_tag => |*tag| {
                try reader.start(tag);
                if (tag.empty) try reader.end();
            },
            .end_tag => try reader.end(),
            .cdata, .chardata, .char_ref => |characters| {
                const frame = reader.frames.top() orelse return;
                if (frame.element.has_text()) {
                    try reader.text.appendSlice(reader.arena, characters);
                }
            },
        }
    }

    fn start(reader: *Reader, tag: *const xml.pull.StartTag) Error!void {
        const parent: ?Element = if (reader.frames.top()) |frame| frame.element else null;
        if (parent == null) try reader.read_root(tag);
        const element: Element = if (parent == .other) .other else reader.element_of(tag);
        if (!element.fits(parent)) return reader.fail("'<{s}>' doesn't stand here", .{tag.name});
        var frame: Frame = .{ .element = element };
        switch (element) {
            .unit => reader.unit = .{
                .line = reader.line(),
                .id = try reader.arena.dupe(u8, line_id(tag)),
            },
            .notes => reader.has_notes = reader.has_notes or reader.unit != null,
            .note => reader.start_note(tag),
            .data => {
                const id = attribute(tag, "id") orelse "";
                reader.unit.?.data_id = try reader.arena.dupe(u8, id);
                reader.text.clearRetainingCapacity();
            },
            .segment, .ignorable => reader.start_segment(tag),
            .source, .target => reader.text.clearRetainingCapacity(),
            .ph, .sc, .ec => try reader.add_code(try reader.code_of(tag, "dataRef")),
            .pc => {
                try reader.add_code(try reader.code_of(tag, "dataRefStart"));
                frame.code_end = try reader.code_of(tag, "dataRefEnd");
            },
            .cp => try reader.add_character(tag),
            .xliff, .file, .group, .originalData, .mrk, .sm, .em, .other => {},
        }
        reader.frames.push(frame) catch {
            return reader.fail("the elements stand deeper than {d}", .{depth_max});
        };
    }

    fn end(reader: *Reader) Error!void {
        // The parser holds each end to its start.
        const frame = reader.frames.pop().?;
        switch (frame.element) {
            .source, .target, .data, .note => {
                const text = try reader.arena.dupe(u8, reader.text.items);
                reader.text.clearRetainingCapacity();
                const unit = if (reader.unit) |*unit| unit else return;
                switch (frame.element) {
                    .source => unit.source = text,
                    .target => unit.target = text,
                    .data => try unit.data.put(reader.arena, unit.data_id, text),
                    .note => try reader.end_note(unit, text),
                    else => unreachable,
                }
            },
            .pc => try reader.add_code(frame.code_end),
            .unit => try reader.end_unit(),
            else => {},
        }
    }

    /// The file's first element says what it is.
    fn read_root(reader: *Reader, tag: *const xml.pull.StartTag) Error!void {
        assert(reader.frames.is_empty());
        const name_start = if (std.mem.indexOfScalar(u8, tag.name, ':')) |colon| colon + 1 else 0;
        if (!std.mem.eql(u8, tag.name[name_start..], "xliff")) {
            return reader.fail("this is no XLIFF file: it starts with '<{s}>'", .{tag.name});
        }
        const version = attribute(tag, "version") orelse "";
        if (!std.mem.startsWith(u8, version, "2.")) {
            return reader.fail("XLIFF of version '{s}': kreate reads 2.0", .{version});
        }
        if (!is_own_namespace(tag, tag.name[0..name_start])) {
            return reader.fail("the namespace of '<{s}>' isn't '{s}'", .{
                tag.name, catalog_xliff.namespace,
            });
        }
        reader.prefix = try reader.arena.dupe(u8, tag.name[0..name_start]);
        const code = attribute(tag, "trgLang") orelse return;
        if (compiler.catalog_import.is_same_language(code, reader.catalog_target.code)) return;
        return reader.fail("a catalog of '{s}', not of '{s}'", .{
            code, reader.catalog_target.code,
        });
    }

    fn element_of(reader: *const Reader, tag: *const xml.pull.StartTag) Element {
        if (!std.mem.startsWith(u8, tag.name, reader.prefix)) return .other;
        // An element of another language may set its namespace itself.
        if (reader.prefix.len == 0 and attribute(tag, "xmlns") != null and
            !is_own_namespace(tag, "")) return .other;
        const name = tag.name[reader.prefix.len..];
        return std.meta.stringToEnum(Element, name) orelse .other;
    }

    /// A note of the unit; one of the file or of a group is nobody's.
    fn start_note(reader: *Reader, tag: *const xml.pull.StartTag) void {
        reader.text.clearRetainingCapacity();
        const unit = if (reader.unit) |*unit| unit else return;
        const name = attribute(tag, "category");
        unit.category = if (name) |found|
            std.meta.stringToEnum(catalog_xliff.Category, found)
        else
            .translator;
    }

    fn end_note(reader: *Reader, unit: *Unit, text: []const u8) Error!void {
        switch (unit.category orelse return) {
            .about => unit.about = text,
            .translator => try add_lines(reader.arena, text, &unit.comments),
            .file, .previous => {},
        }
    }

    fn start_segment(reader: *Reader, tag: *const xml.pull.StartTag) void {
        const unit = &reader.unit.?;
        unit.segments += 1;
        const state = attribute(tag, "state") orelse "initial";
        const sub_state = attribute(tag, "subState") orelse "";
        // A tool that has it translated sets another state.
        unit.is_fuzzy = std.mem.eql(u8, state, "initial") and
            std.mem.eql(u8, sub_state, catalog_xliff.fuzzy_state);
    }

    /// The code as kreate writes it, of the element's data. A tool's own code has none.
    fn code_of(
        reader: *Reader,
        tag: *const xml.pull.StartTag,
        reference: []const u8,
    ) Error![]const u8 {
        const name = tag.name[reader.prefix.len..];
        const id = attribute(tag, reference) orelse {
            try reader.refuse("its code '<{s}>' has no '{s}'", .{ name, reference });
            return "";
        };
        return reader.unit.?.data.get(id) orelse {
            const format = "its code '<{s}>' names the data '{s}', which its unit doesn't have";
            try reader.refuse(format, .{ name, id });
            return "";
        };
    }

    fn add_code(reader: *Reader, code: []const u8) Error!void {
        try reader.text.appendSlice(reader.arena, code);
    }

    /// A character that XML can't have.
    fn add_character(reader: *Reader, tag: *const xml.pull.StartTag) Error!void {
        const digits = attribute(tag, "hex") orelse "";
        const code_point = std.fmt.parseInt(u21, digits, 16) catch std.math.maxInt(u21);
        var buffer: [4]u8 = undefined;
        const length = std.unicode.utf8Encode(code_point, &buffer) catch {
            return reader.refuse("'{s}' is no character's number", .{digits});
        };
        try reader.text.appendSlice(reader.arena, buffer[0..length]);
    }

    fn end_unit(reader: *Reader) Error!void {
        const unit = reader.unit.?;
        const count = reader.entries.items.len + reader.faults.items.len;
        if (count == limits.translation_units_max) {
            return reader.fail("a catalog holds at most {d} entries", .{
                limits.translation_units_max,
            });
        }
        if (unit.id.len == 0) try reader.refuse("no line ID", .{});
        if (unit.segments != 1) {
            try reader.refuse("the unit has {d} segments, and a text is one", .{unit.segments});
        }
        const given: compiler.catalog_plural.Given = .{
            .context = unit.id,
            .source = unit.source,
            .translation = unit.target,
        };
        const language = reader.catalog_target.language;
        const fault = reader.unit.?.fault orelse fault: {
            const texts = try compiler.catalog_plural.read(reader.arena, &given, language);
            const good = switch (texts) {
                .fault => |fault| break :fault fault,
                .good => |good| good,
            };
            var about: std.ArrayList([]const u8) = .empty;
            try add_lines(reader.arena, unit.about, &about);
            try reader.entries.append(reader.arena, .{
                .comments = unit.comments.items,
                .extracted = about.items,
                .flags = if (unit.is_fuzzy) &.{compiler.po.fuzzy} else &.{},
                .source = good.source,
                .forms = good.forms,
                .line = unit.line,
            });
            reader.unit = null;
            return;
        };
        reader.unit = null;
        try reader.faults.append(reader.arena, .{
            .line = unit.line,
            .context = unit.id,
            .message = fault,
        });
    }
};

/// The line ID of the unit `tag`, whose name has it when it can't be an XML ID.
fn line_id(tag: *const xml.pull.StartTag) []const u8 {
    const id = attribute(tag, "id") orelse return "";
    if (!std.mem.startsWith(u8, id, catalog_xliff.id_prefix)) return id;
    return attribute(tag, "name") orelse id;
}

fn attribute(tag: *const xml.pull.StartTag, name: []const u8) ?[]const u8 {
    for (tag.attributes) |*own| if (std.mem.eql(u8, own.name, name)) return own.value;
    return null;
}

/// Whether `tag` says that the names with `prefix` are XLIFF's.
fn is_own_namespace(tag: *const xml.pull.StartTag, prefix: []const u8) bool {
    for (tag.attributes) |*own| {
        if (!std.mem.startsWith(u8, own.name, "xmlns")) continue;
        const named = own.name["xmlns".len..];
        const is_it = if (prefix.len == 0)
            named.len == 0
        else
            named.len == prefix.len and named[0] == ':' and
                std.mem.eql(u8, named[1..], prefix[0 .. prefix.len - 1]);
        if (is_it) return std.mem.eql(u8, own.value, catalog_xliff.namespace);
    }
    return false;
}

/// The lines of a note, as a catalog has its comments.
fn add_lines(
    arena: Allocator,
    text: []const u8,
    lines: *std.ArrayList([]const u8),
) Allocator.Error!void {
    if (text.len == 0) return;
    var parts = std.mem.splitScalar(u8, text, '\n');
    while (parts.next()) |part| try lines.append(arena, std.mem.trimEnd(u8, part, " \t\r"));
}

/// Where in `source` the line and the column are, both from 0, the column in code points.
fn offset_of(source: []const u8, line: usize, column: usize) u32 {
    var offset: usize = 0;
    for (0..line) |_| {
        offset = std.mem.indexOfScalarPos(u8, source, offset, '\n') orelse return end_of(source);
        offset += 1;
    }
    for (0..column) |_| {
        if (offset >= source.len) return end_of(source);
        offset += std.unicode.utf8ByteSequenceLength(source[offset]) catch 1;
    }
    assert(offset <= source.len);
    return @intCast(offset);
}

fn end_of(source: []const u8) u32 {
    return @intCast(source.len);
}
