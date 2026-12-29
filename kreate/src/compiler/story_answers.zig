//! The checks of spec §13.2.5 that need the whole story (M3.2.1, M3.2.2): on `on` lines,
//! the key each event takes (§8.7.1, §4.11), the characters a folder's line may name, one
//! line per event and key, each area once, bark areas apart from others, and the story's
//! count of lines (§13.1); and one actor per handle. The kinds of a line's areas and key are
//! story_forms.zig's, a line's count of areas, a bark cue's rows and a handle's bytes the
//! unit's, and the count of actors the tree's.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const story_forms = @import("story_forms.zig");

const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Place = story_diagnostics.Place;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const Resolution = story_resolve.Resolution;
const Event = story_resolve.Event;
const Facts = story_forms.Facts;
const Answer = unit_module.unit_tables.Answer;
const ReferenceIndex = unit_module.ReferenceIndex;
const Unit = unit_module.Unit;
const none = story_tree.none;

const Checking = struct {
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const Facts,
    sink: *Sink,
};

/// One `on` line, its references resolved.
const Line = struct {
    unit: u32,
    answer: Answer,
    /// Its declaration in the tree.
    declaration: u32,
    event: Event,
    /// The key's path or item, and the item after a path, each `unresolved` when absent.
    key: Resolution,
    key_item: Resolution,
    /// Whether the key is written as a path, `(gate)`, rather than as an item, `(.x)`.
    key_path: bool,
};

/// An actor's handle, and its declaration in the tree.
const Handle = struct { bytes: []const u8, declaration: u32 };

/// The bytes of memory `check` needs for `imported`'s `on` lines and actors.
pub fn memory_bytes(imported: *const Imported) u64 {
    var carver: Carver = .counting_only;
    const counts = counts_of(imported);
    _ = carver.take(Line, counts.lines);
    _ = carver.take(Handle, counts.actors);
    return @max(carver.used, 1);
}

const Counts = struct { lines: u32 = 0, actors: u32 = 0 };

fn counts_of(imported: *const Imported) Counts {
    var counts: Counts = .{};
    for (0..imported.units.len) |unit_index| {
        const tables = imported.unit(@intCast(unit_index)).tables;
        counts.lines += @intCast(tables.answers.len);
        counts.actors += @intCast(tables.actors.len);
    }
    return counts;
}

/// Checks every `on` line of `imported`'s units, as `resolved` resolved them in `tree`, in
/// `memory`, `memory_bytes` long; the areas' bark flags are in `facts`.
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []const Facts,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) void {
    assert(facts.len == tree.declarations.len);
    assert(memory.len >= memory_bytes(imported));
    const checking: *const Checking = &.{
        .imported = imported,
        .tree = tree,
        .resolved = resolved,
        .facts = facts,
        .sink = sink,
    };
    var carver: Carver = .init(memory);
    const counts = counts_of(imported);
    const lines = carver.take(Line, counts.lines);
    const handles = carver.take(Handle, counts.actors);
    check_handles(checking, handles);
    var count: u32 = 0;
    for (0..imported.units.len) |unit_index| {
        const unit = imported.unit(@intCast(unit_index));
        for (0..unit.tables.answers.len) |record| {
            const line = line_of(checking, &unit, @intCast(unit_index), @intCast(record)) orelse
                continue;
            lines[count] = line;
            count += 1;
            if (count == limits.on_lines_max + 1) {
                const message = "more than 2048 'on' lines in the story";
                const place = tree.declarations[line.declaration].place;
                const file = tree.declarations[line.declaration].file;
                sink.add(imported.listing.files[file].path, .limit, place, message);
            }
            check_key(checking, line);
            check_character(checking, line);
            check_areas(checking, &unit, line);
            check_duplicate(checking, lines[0 .. count - 1], line);
        }
    }
}

/// One actor per handle (§13.2.5): a prop's or a character's, in the whole story.
fn check_handles(checking: *const Checking, handles: []Handle) void {
    const tree = checking.tree;
    var count: u32 = 0;
    for (0..checking.imported.units.len) |unit_index| {
        const unit = checking.imported.unit(@intCast(unit_index));
        for (unit.tables.actors) |actor| {
            const local = actor.declaration.to_int();
            const handle: Handle = .{
                .bytes = unit.strings.get(actor.handle),
                .declaration = tree.story_declaration(@intCast(unit_index), local),
            };
            assert(count < handles.len);
            handles[count] = handle;
            count += 1;
            for (handles[0 .. count - 1]) |other| {
                if (!std.mem.eql(u8, other.bytes, handle.bytes)) continue;
                report_handle(checking, handle, other);
                break;
            }
        }
    }
    assert(count == handles.len);
}

/// `the handle 'Wren' is another actor's too (story.krt:3)`, at `handle`'s declaration.
fn report_handle(checking: *const Checking, handle: Handle, other: Handle) void {
    const tree = checking.tree;
    const own = tree.declarations[handle.declaration];
    const first = tree.declarations[other.declaration];
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A handle of 64 bytes, a path, cut, and a few words fit.
    writer.writeAll("the handle ") catch unreachable;
    unit_names.write_quoted(&writer, "", handle.bytes) catch unreachable;
    writer.writeAll(" is another actor's too (") catch unreachable;
    story_tree.write_path(&writer, checking.imported.listing.files[first.file].path) catch
        unreachable;
    writer.print(":{d})", .{first.place.line}) catch unreachable;
    const path = checking.imported.listing.files[own.file].path;
    checking.sink.add(path, .answer, own.place, writer.buffered());
}

/// The line of `record` among `unit`'s answers, or null if its event or key didn't resolve.
fn line_of(checking: *const Checking, units: *const Unit, unit: u32, record: u32) ?Line {
    const answer = units.tables.answers[record];
    const event = resolution(checking, unit, answer.event);
    if (event.kind != .event) return null;
    var line: Line = .{
        .unit = unit,
        .answer = answer,
        .declaration = checking.tree.story_declaration(unit, answer.declaration.to_int()),
        .event = @fromBackingInt(@intCast(event.index)),
        .key = .unresolved,
        .key_item = .unresolved,
        .key_path = false,
    };
    assert(checking.tree.declarations[line.declaration].kind == .answer);
    if (!answer.key.is_none()) {
        line.key = resolution(checking, unit, answer.key);
        if (line.key.kind == .unresolved) return null;
        line.key_path = units.references[answer.key.to_int()].form_of() == .answer_key;
    }
    if (!answer.key_item.is_none()) {
        line.key_item = resolution(checking, unit, answer.key_item);
        if (line.key_item.kind == .unresolved) return null;
    }
    return line;
}

fn resolution(checking: *const Checking, unit: u32, reference: ReferenceIndex) Resolution {
    assert(!reference.is_none());
    return checking.resolved.resolution(unit, reference.to_int());
}

/// The kind of the declaration `found` names, or null for a folder or a data file.
fn kind_of(checking: *const Checking, found: Resolution) ?unit_module.DeclarationKind {
    if (found.kind != .declaration) return null;
    return checking.tree.declarations[found.index].kind;
}

/// Whether `line` stands in a character, whose actor is its subject (§4.11.1).
fn in_character(checking: *const Checking, line: Line) bool {
    const scope = checking.tree.declarations[line.declaration].scope;
    assert(scope == none or checking.tree.declarations[scope].kind == .character);
    return scope != none;
}

/// The key each event takes (§8.7.1): an actor of the right kind at folder scope, none in a
/// character but `use`'s item, and an item for `happen`.
fn check_key(checking: *const Checking, line: Line) void {
    const name = @tagName(line.event);
    const has_key = line.key.kind != .unresolved;
    if (line.event == .happen) {
        if (in_character(checking, line)) {
            return report_event(checking, line, "'{s}' takes an item, not an actor: write it in " ++
                "a folder", name);
        }
        if (has_key and line.key_path) {
            const message = "'{s}' takes an item: 'on happen(.fireworks)'";
            return report_event(checking, line, message, name);
        }
        return;
    }
    if (in_character(checking, line)) {
        if (line.event == .enter) {
            return report_event(checking, line, "'{s}' takes a prop, not a character", name);
        }
        if (has_key and line.key_path) {
            return report_event(checking, line, "'{s}' in a character names no actor: it is the " ++
                "character's", name);
        }
        if (has_key and line.event != .use) {
            return report_event(checking, line, "'{s}' takes no item", name);
        }
        return;
    }
    if (!has_key or !line.key_path) {
        return report_event(checking, line, "'{s}' at folder scope takes an actor: " ++
            "'on {s}(gate)'", name);
    }
    if (line.key_item.kind != .unresolved and line.event != .use) {
        return report_event(checking, line, "'{s}' takes no item after its actor", name);
    }
    const kind = kind_of(checking, line.key);
    if (line.event == .near and kind == .prop) {
        return report_event(checking, line, "'{s}' takes a character, not a prop", name);
    }
    if (line.event == .enter and kind == .character) {
        return report_event(checking, line, "'{s}' takes a prop, not a character", name);
    }
}

/// A folder's line names a character of another level only, and the root's none (§4.11.2).
fn check_character(checking: *const Checking, line: Line) void {
    if (in_character(checking, line) or !line.key_path) return;
    if (kind_of(checking, line.key) != .character) return;
    const tree = checking.tree;
    const character = tree.declarations[line.key.index];
    const folder = tree.declarations[line.declaration].folder;
    const character_name = tree.strings.get(character.name);
    if (folder == 0) {
        const head = "a line at the root can't name a character: write it in ";
        return report_name(checking, line, head, character_name, "");
    }
    if (character.folder == folder) {
        const tail = " is this folder's character: write the line in it";
        return report_name(checking, line, "", character_name, tail);
    }
}

/// Each area once in a line, and only bark areas or only others (§4.11.3–4).
fn check_areas(checking: *const Checking, unit: *const Unit, line: Line) void {
    const areas = unit.tables.answer_areas[line.answer.areas.start..][0..line.answer.areas.count];
    assert(areas.len <= limits.areas_per_on_line_max);
    var barks: u32 = 0;
    var others: u32 = 0;
    for (areas, 0..) |area, index| {
        const found = resolution(checking, line.unit, area);
        if (kind_of(checking, found) != .area) continue;
        if (checking.facts[found.index].bark) barks += 1 else others += 1;
        for (areas[0..index]) |before| {
            const earlier = resolution(checking, line.unit, before);
            if (earlier.kind != found.kind or earlier.index != found.index) continue;
            const reference = unit.references[area.to_int()];
            const position = unit.position(reference.position);
            const name = checking.tree.strings.get(checking.tree.declarations[found.index].name);
            const place: Place = .{ .line = position.line, .column = position.column };
            report_at(checking, line, place, "the area ", name, " is in this line twice");
            break;
        }
    }
    if (barks > 0 and others > 0) {
        report(checking, line, "a line names only bark areas or only other areas");
    }
}

/// One line per event and key in a level, in a character, or for a prop in the story
/// (§4.11.3): `line` against the lines `before` it, as only one would ever answer.
fn check_duplicate(checking: *const Checking, before: []const Line, line: Line) void {
    const tree = checking.tree;
    const own = tree.declarations[line.declaration];
    for (before) |other| {
        const declaration = tree.declarations[other.declaration];
        if (declaration.scope != own.scope or other.event != line.event) continue;
        if (!same(other.key, line.key) or !same(other.key_item, line.key_item)) continue;
        // A prop's lines apply whatever level is loaded (§8.9.3).
        const levels_apart = tree.level_of(declaration.folder) != tree.level_of(own.folder);
        if (levels_apart and kind_of(checking, line.key) != .prop) continue;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        const path = checking.imported.listing.files[declaration.file].path;
        // A path, cut, and a few words fit.
        writer.writeAll("one line per event and key: this one repeats (") catch unreachable;
        story_tree.write_path(&writer, path) catch unreachable;
        writer.print(":{d})", .{declaration.place.line}) catch unreachable;
        return add(checking, line, own.place, writer.buffered());
    }
}

fn same(a: Resolution, b: Resolution) bool {
    return a.kind == b.kind and a.index == b.index;
}

fn report(checking: *const Checking, line: Line, message: []const u8) void {
    add(checking, line, checking.tree.declarations[line.declaration].place, message);
}

fn report_event(
    checking: *const Checking,
    line: Line,
    comptime format: []const u8,
    name: []const u8,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const count = comptime std.mem.count(u8, format, "{s}");
    const arguments = if (count == 2) .{ name, name } else .{name};
    // An event's name and a few words fit.
    writer.print(format, arguments) catch unreachable;
    report(checking, line, writer.buffered());
}

fn report_name(
    checking: *const Checking,
    line: Line,
    head: []const u8,
    name: []const u8,
    tail: []const u8,
) void {
    report_at(checking, line, checking.tree.declarations[line.declaration].place, head, name, tail);
}

/// `head 'name' tail` at `place`.
fn report_at(
    checking: *const Checking,
    line: Line,
    place: Place,
    head: []const u8,
    name: []const u8,
    tail: []const u8,
) void {
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A name, cut, and a few words fit.
    writer.writeAll(head) catch unreachable;
    unit_names.write_quoted(&writer, "", name) catch unreachable;
    writer.writeAll(tail) catch unreachable;
    add(checking, line, place, writer.buffered());
}

fn add(checking: *const Checking, line: Line, place: Place, message: []const u8) void {
    const file = checking.tree.declarations[line.declaration].file;
    const path = checking.imported.listing.files[file].path;
    checking.sink.add(path, .answer, place, message);
}
