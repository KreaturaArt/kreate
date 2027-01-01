//! The lock file, `l10n/lines.ziggy` (spec §3.7.4, §10.2): which ID each translation unit and
//! each declaration the engine sees has. `kreate lines` writes it (line_match.zig works out
//! what), and the link and the catalogs read it.
//!
//! An ID is five digits of Crockford's base 32, worked out from its owner and its text, so
//! two branches that add the same line give it the same ID. The file has one entry a line,
//! sorted, so two branches that add lines merge.
//!
//! `read` is the tools': it allocates from an arena its caller frees. The link reads the file
//! in memory of its own (story_line_ids.zig), by the same `parse` and `Rules`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const story_templates = @import("story_templates.zig");
const translation_declarations = @import("translation_declarations.zig");

const Diagnostic = kreate_data.Diagnostic;
const Document = kreate_data.document.Document;
const Node = kreate_data.document.Node;
const Writer = std.Io.Writer;
const write_string = kreate_data.values.write_string;
pub const Kind = translation_declarations.Kind;

pub const path = story_templates.lines.path;
pub const schema_path = path ++ "-schema";
pub const schema = story_templates.lines.schema;

/// `K7Q2M`.
pub const Id = struct {
    digits: [digits_count]u8,

    pub const digits_count = 5;
    /// Crockford's: no I, L, O or U.
    const alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    /// How many IDs there are.
    pub const count = std.math.pow(u32, alphabet.len, digits_count);

    /// The ID that `spelled` spells, or null.
    pub fn of(spelled: []const u8) ?Id {
        if (spelled.len != digits_count) return null;
        for (spelled) |digit| {
            if (std.mem.indexOfScalar(u8, alphabet, digit) == null) return null;
        }
        return .{ .digits = spelled[0..digits_count].* };
    }

    /// The `attempt`th ID of a text, or of a handle, in `owner`: the next one is for an ID
    /// that is taken.
    pub fn from_text(owner: []const u8, forms: []const []const u8, attempt: u32) Id {
        assert(forms.len > 0);
        var hasher: std.hash.Wyhash = .init(attempt);
        hasher.update(owner);
        for (forms) |form| {
            hasher.update(&.{0});
            hasher.update(form);
        }
        var rest = hasher.final();
        var id: Id = undefined;
        for (&id.digits) |*digit| {
            digit.* = alphabet[@intCast(rest % alphabet.len)];
            rest /= alphabet.len;
        }
        assert(Id.of(&id.digits) != null);
        return id;
    }

    /// The ID as a number, below `count`: how a linked story keeps it.
    pub fn number(id: Id) u32 {
        var result: u32 = 0;
        for (id.digits) |digit| {
            const value: u32 = @intCast(std.mem.indexOfScalar(u8, alphabet, digit).?);
            result = result * @as(u32, alphabet.len) + value;
        }
        assert(result < count);
        return result;
    }

    pub fn from_number(id_number: u32) Id {
        assert(id_number < count);
        var rest = id_number;
        var id: Id = undefined;
        for (0..digits_count) |back| {
            id.digits[digits_count - 1 - back] = alphabet[rest % alphabet.len];
            rest /= alphabet.len;
        }
        assert(rest == 0);
        return id;
    }

    pub fn text(id: *const Id) []const u8 {
        return &id.digits;
    }

    pub fn eql(left: Id, right: Id) bool {
        return std.mem.eql(u8, &left.digits, &right.digits);
    }

    pub fn less(left: Id, right: Id) bool {
        return std.mem.lessThan(u8, &left.digits, &right.digits);
    }
};

pub const State = enum { ok, retired };

pub const Line = struct {
    id: Id,
    owner: []const u8,
    /// Its place in its owner, from 1; 0 once retired.
    place: u32,
    /// Its text's (translation_units.fingerprint_of); 0 once retired.
    fingerprint: u32,
    state: State,
    /// Those of older texts whose translations still count (`--minor`), the oldest first.
    older: []const u32 = &.{},
    moved_from: ?[]const u8 = null,

    /// By owner, an owner's live lines by their place, then the retired ones by their ID.
    pub fn less(_: void, left: Line, right: Line) bool {
        const owners = std.mem.order(u8, left.owner, right.owner);
        if (owners != .eq) return owners == .lt;
        if (left.state != right.state) return left.state == .ok;
        if (left.place != right.place) return left.place < right.place;
        return left.id.less(right.id);
    }
};

pub const Declaration = struct {
    id: Id,
    path: []const u8,
    kind: Kind,
    handle: []const u8,
    state: State,

    /// By path, a live one before the retired ones.
    pub fn less(_: void, left: Declaration, right: Declaration) bool {
        const paths = std.mem.order(u8, left.path, right.path);
        if (paths != .eq) return paths == .lt;
        if (left.state != right.state) return left.state == .ok;
        return left.id.less(right.id);
    }
};

/// An entry of a data file that some language has data over (spec §10.1.7): `table.nouns.lantern`.
pub const Source = struct {
    path: []const u8,
    /// Its values' (grammar_units.zig).
    fingerprint: u32,

    pub fn less(_: void, left: Source, right: Source) bool {
        return std.mem.lessThan(u8, left.path, right.path);
    }
};

/// The one of `sources`, which are sorted, that is at `source_path`.
pub fn find_source(sources: []const Source, source_path: []const u8) ?*const Source {
    var first: usize = 0;
    var end = sources.len;
    while (first < end) {
        const middle = first + (end - first) / 2;
        switch (std.mem.order(u8, sources[middle].path, source_path)) {
            .eq => return &sources[middle],
            .lt => first = middle + 1,
            .gt => end = middle,
        }
    }
    assert(first == end);
    return null;
}

pub const Lock = struct {
    lines: []const Line = &.{},
    declarations: []const Declaration = &.{},
    sources: []const Source = &.{},
};

/// What the lock file keeps of a unit's text, to tell whether it changed (spec §10.2.1): the
/// low 32 bits of its Wyhash with seed 0, a zero byte between two forms.
pub fn fingerprint_of(forms: []const []const u8) u32 {
    assert(forms.len > 0);
    var hasher: std.hash.Wyhash = .init(0);
    for (forms, 0..) |form, index| {
        if (index > 0) hasher.update(&.{0});
        hasher.update(form);
    }
    return @truncate(hasher.final());
}

pub const Error = Allocator.Error || error{
    /// It breaks its schema or a rule of its own: the diagnostic says where and why.
    LockInvalid,
};

/// The file as its schema has it.
const Written = struct {
    lines: []const WrittenLine,
    declarations: []const WrittenDeclaration,
    sources: []const WrittenSource,

    const WrittenLine = struct {
        id: []const u8,
        owner: []const u8,
        place: ?u32,
        fingerprint: ?[]const u8,
        state: State,
        older: []const []const u8,
        moved_from: ?[]const u8,
    };

    const WrittenDeclaration = struct {
        id: []const u8,
        path: []const u8,
        kind: Kind,
        handle: []const u8,
        state: State,
    };

    const WrittenSource = struct { path: []const u8, fingerprint: []const u8 };
};

/// How much of a lock file its bytes allow, to size what reads it.
pub const Counts = struct { nodes: u32, lines: u32 };

/// At least the nodes and the lines of `source`.
pub fn counts_max(source: []const u8) Counts {
    assert(source.len <= std.math.maxInt(u32) - 2);
    var counts: Counts = .{ .nodes = 2, .lines = 0 };
    for (source) |byte| {
        // Each node but the root follows one of these, and each line is a struct.
        counts.nodes += switch (byte) {
            '{', '[', '(', ',', '=', ':' => 1,
            else => 0,
        };
        counts.lines += @intFromBool(byte == '{');
    }
    assert(counts.lines <= counts.nodes);
    return counts;
}

/// The lock file `source`, one without a merge conflict (`conflict_line`), as a document that
/// fits the template. `nodes` is `counts_max` long.
pub fn parse(
    source: []const u8,
    nodes: []Node,
    diagnostic: *Diagnostic,
) error{LockInvalid}!Document {
    assert(nodes.len >= counts_max(source).nodes);
    const bounds: kreate_data.document.Bounds = .{
        .bytes_max = limits.lock_file_bytes_max,
        .entries_per_container_max = limits.lock_entries_max,
    };
    const parsed = kreate_data.document.parse_within(bounds, source, nodes, path, diagnostic);
    const document = parsed catch |failure| switch (failure) {
        error.DocumentInvalid => return error.LockInvalid,
        error.NodeBufferFull => unreachable,
    };
    var tables: Tables = undefined;
    const parsed_schema = tables.parse_schema(diagnostic);
    kreate_data.check(&document, &parsed_schema, path, diagnostic) catch
        return error.LockInvalid;
    return document;
}

/// The tables of the lock file's own schema.
const Tables = struct {
    declarations: [16]kreate_data.schema.Declaration,
    members: [48]kreate_data.schema.Member,
    types: [64]kreate_data.schema.Type,

    fn parse_schema(tables: *Tables, diagnostic: *Diagnostic) kreate_data.schema.Schema {
        var parsed = kreate_data.schema.parse(schema, .{
            .declarations = &tables.declarations,
            .members = &tables.members,
            .types = &tables.types,
        }, schema_path, true, diagnostic) catch unreachable;
        // A merge that lost a table must not read as a lock file without lines.
        parsed.lists_optional = false;
        return parsed;
    }
};

/// Reads the lock file `source`, one without a merge conflict (`conflict_sides`).
pub fn read(arena: Allocator, source: []const u8, diagnostic: *Diagnostic) Error!Lock {
    const nodes = try arena.alloc(Node, counts_max(source).nodes);
    const document = try parse(source, nodes, diagnostic);
    var tables: Tables = undefined;
    const parsed_schema = tables.parse_schema(diagnostic);
    const output_bytes = kreate_data.output_bytes_max(Written, &document);
    const written = kreate_data.decode_checked(Written, .{
        .document_path = path,
        .document = &document,
        .schema_path = schema_path,
        .schema = &parsed_schema,
    }, try arena.alloc(u8, @intCast(output_bytes)), diagnostic) catch |failure| switch (failure) {
        // A place below 0.
        error.DocumentInvalid => return error.LockInvalid,
        else => unreachable,
    };
    const rules: Rules = .{ .source = source, .diagnostic = diagnostic };
    return .{
        .lines = try read_lines(arena, &rules, written.lines),
        .declarations = try read_declarations(arena, &rules, written.declarations),
        .sources = try read_sources(arena, &rules, written.sources),
    };
}

fn read_lines(
    arena: Allocator,
    rules: *const Rules,
    written: []const Written.WrittenLine,
) Error![]const Line {
    const list = try arena.alloc(Line, written.len);
    for (list, written) |*line, *from| {
        const live = try rules.live(from.id, from.state, from.place, from.fingerprint);
        const older = try arena.alloc(u32, from.older.len);
        for (older, from.older) |*fingerprint, text| {
            fingerprint.* = try rules.fingerprint(from.id, text);
        }
        line.* = .{
            .id = try rules.id_of(from.id),
            .owner = from.owner,
            .place = if (live) |found| found.place else 0,
            .fingerprint = if (live) |found| found.fingerprint else 0,
            .state = from.state,
            .older = older,
            .moved_from = from.moved_from,
        };
    }
    return list;
}

fn read_declarations(
    arena: Allocator,
    rules: *const Rules,
    written: []const Written.WrittenDeclaration,
) Error![]const Declaration {
    const list = try arena.alloc(Declaration, written.len);
    for (list, written) |*declaration, *from| {
        declaration.* = .{
            .id = try rules.id_of(from.id),
            .path = from.path,
            .kind = from.kind,
            .handle = from.handle,
            .state = from.state,
        };
    }
    return list;
}

fn read_sources(
    arena: Allocator,
    rules: *const Rules,
    written: []const Written.WrittenSource,
) Error![]const Source {
    const list = try arena.alloc(Source, written.len);
    for (list, written) |*source, *from| {
        source.* = .{
            .path = from.path,
            .fingerprint = try rules.fingerprint(from.path, from.fingerprint),
        };
    }
    // git may have merged two versions.
    std.mem.sort(Source, list, {}, Source.less);
    return list;
}

/// What a schema can't say of an entry, checked, and its fields read.
pub const Rules = struct {
    source: []const u8,
    diagnostic: *Diagnostic,

    pub const Live = struct { place: u32, fingerprint: u32 };

    pub fn id_of(rules: *const Rules, spelled: []const u8) error{LockInvalid}!Id {
        return Id.of(spelled) orelse rules.fail(spelled, "is no line ID");
    }

    /// The place and the fingerprint of the line `id`, or null for a retired one.
    pub fn live(
        rules: *const Rules,
        id: []const u8,
        state: State,
        place: ?u32,
        fingerprint_text: ?[]const u8,
    ) error{LockInvalid}!?Live {
        const is_live = state == .ok;
        if ((place != null) != is_live or (fingerprint_text != null) != is_live) {
            return rules.fail(id, "has a place and a fingerprint, or is retired");
        }
        if (!is_live) return null;
        if (place.? == 0) return rules.fail(id, "has place 0: they count from 1");
        return .{
            .place = place.?,
            .fingerprint = try rules.fingerprint(id, fingerprint_text.?),
        };
    }

    fn fingerprint(
        rules: *const Rules,
        id: []const u8,
        text: []const u8,
    ) error{LockInvalid}!u32 {
        const is_hex = text.len == 8 and for (text) |digit| {
            if (!std.ascii.isHex(digit)) break false;
        } else true;
        if (!is_hex) return rules.fail(id, "has a fingerprint that isn't eight hex digits");
        return std.fmt.parseInt(u32, text, 16) catch unreachable;
    }

    /// `'K7Q2M' has place 0`, where the file first spells the ID.
    pub fn fail(rules: *const Rules, id: []const u8, what: []const u8) error{LockInvalid} {
        assert(what.len > 0);
        const offset = std.mem.indexOf(u8, rules.source, id) orelse 0;
        const shown = id[0..@min(id.len, 2 * Id.digits_count)];
        rules.diagnostic.set(path, rules.source, @intCast(offset), "'{s}' {s}", .{ shown, what });
        return error.LockInvalid;
    }
};

/// Writes `lock`, whose entries are sorted, as the file.
pub fn write(lock: *const Lock, writer: *Writer) Writer.Error!void {
    assert(std.sort.isSorted(Line, lock.lines, {}, Line.less));
    assert(std.sort.isSorted(Declaration, lock.declarations, {}, Declaration.less));
    assert(std.sort.isSorted(Source, lock.sources, {}, Source.less));
    try writer.writeAll(
        \\// The story's line IDs (spec §10.2), written by `kreate lines`: never edit them.
        \\.lines = [
    );
    // An empty list is `[]`, as `ziggy fmt` has it.
    if (lock.lines.len > 0) try writer.writeByte('\n');
    for (lock.lines) |*line| try write_line(line, writer);
    try writer.writeAll("],\n.declarations = [");
    if (lock.declarations.len > 0) try writer.writeByte('\n');
    for (lock.declarations) |*declaration| {
        try writer.print("    .{{ .id = \"{s}\", .path = ", .{declaration.id.text()});
        try write_string(declaration.path, writer);
        try writer.print(", .kind = .{t}, .handle = ", .{declaration.kind});
        try write_string(declaration.handle, writer);
        try writer.print(", .state = .{t} }},\n", .{declaration.state});
    }
    try writer.writeAll("],\n.sources = [");
    if (lock.sources.len > 0) try writer.writeByte('\n');
    for (lock.sources) |*source| {
        try writer.writeAll("    .{ .path = ");
        try write_string(source.path, writer);
        try writer.print(", .fingerprint = \"{x:0>8}\" }},\n", .{source.fingerprint});
    }
    try writer.writeAll("],\n");
}

fn write_line(line: *const Line, writer: *Writer) Writer.Error!void {
    assert((line.place > 0) == (line.state == .ok));
    try writer.print("    .{{ .id = \"{s}\", .owner = ", .{line.id.text()});
    try write_string(line.owner, writer);
    if (line.state == .ok) {
        try writer.print(", .place = {d}, .fingerprint = \"{x:0>8}\"", .{
            line.place,
            line.fingerprint,
        });
    } else {
        try writer.writeAll(", .place = null, .fingerprint = null");
    }
    try writer.print(", .state = .{t}, .older = [", .{line.state});
    for (line.older, 0..) |fingerprint, index| {
        if (index > 0) try writer.writeAll(", ");
        try writer.print("\"{x:0>8}\"", .{fingerprint});
    }
    try writer.writeAll("], .moved_from = ");
    if (line.moved_from) |owner| {
        try write_string(owner, writer);
    } else {
        try writer.writeAll("null");
    }
    try writer.writeAll(" },\n");
}

pub const ConflictError = Allocator.Error || error{
    /// A conflict's marker is missing, or out of place.
    ConflictBroken,
};

const Section = enum { both, ours, base, theirs };

/// The two sides of a file git left conflicts in: each as its branch had it, where git
/// merged the rest. Null for a file without one.
pub fn conflict_sides(arena: Allocator, source: []const u8) ConflictError!?[2][]const u8 {
    if (conflict_line(source) == null) return null;
    var ours: std.ArrayList(u8) = try .initCapacity(arena, source.len);
    var theirs: std.ArrayList(u8) = try .initCapacity(arena, source.len);
    var section: Section = .both;
    var rest = source;
    while (rest.len > 0) {
        const end = std.mem.indexOfScalar(u8, rest, '\n');
        const line = rest[0..if (end) |found| found + 1 else rest.len];
        rest = rest[line.len..];
        const next: ?Section = marker: {
            if (is_marker(line, '<')) break :marker .ours;
            if (is_marker(line, '|')) break :marker .base;
            if (is_marker(line, '=')) break :marker .theirs;
            if (is_marker(line, '>')) break :marker .both;
            break :marker null;
        };
        if (next) |found| {
            const follows = switch (found) {
                .ours => section == .both,
                .base => section == .ours,
                .theirs => section == .ours or section == .base,
                .both => section == .theirs,
            };
            if (!follows) return error.ConflictBroken;
            section = found;
            continue;
        }
        if (section == .both or section == .ours) ours.appendSliceAssumeCapacity(line);
        if (section == .both or section == .theirs) theirs.appendSliceAssumeCapacity(line);
    }
    if (section != .both) return error.ConflictBroken;
    return .{ ours.items, theirs.items };
}

/// The first line, from 1, of a conflict that git left in `source`, or null: an entry's line
/// never starts so.
pub fn conflict_line(source: []const u8) ?u32 {
    var lines = std.mem.splitScalar(u8, source, '\n');
    var number: u32 = 1;
    while (lines.next()) |line| : (number += 1) {
        if (is_marker(line, '<') or is_marker(line, '>')) return number;
    }
    return null;
}

/// Git's marker: seven of `byte`, then a space and a name, or the line's end.
fn is_marker(line: []const u8, byte: u8) bool {
    const marker_bytes = 7;
    if (line.len < marker_bytes) return false;
    for (line[0..marker_bytes]) |found| if (found != byte) return false;
    if (line.len == marker_bytes) return true;
    return switch (line[marker_bytes]) {
        ' ', '\n', '\r' => true,
        else => false,
    };
}
