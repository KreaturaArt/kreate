//! Where each cue and option stands, worked out once at init from the linked story's tables:
//! the area a history counts the visits of (spec §6.5.3, §8.3.4), and a declaration's path
//! (§11.1), which seeds its stream (§8.13.2).
//!
//! An option's area is its cue's. One inside an `ask` belongs to the area of the cue whose
//! rows hold the `ask`, or of the option whose rows do, and asks nest at most
//! `limits.waiting_asks_max` deep, so that many passes over the options find every one.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const compiler = @import("compiler");

const Opcode = core.code.Opcode;
const Linked = compiler.story_linked.Linked;
const Tree = compiler.story_tree.Tree;
const CodeRange = compiler.unit.unit_tables.CodeRange;
const Range = compiler.unit.unit_tables.Range;
const StringId = compiler.unit.StringId;
const Carver = compiler.memory_carver.Carver;

pub const none = std.math.maxInt(u32);

pub const Places = struct {
    /// Each cue's area, by its record, or `none` for a character's side cue.
    cue_areas: []u32,
    /// Each option's area, by its record, or `none` for a side cue's.
    option_areas: []u32,

    pub fn carve(carver: *Carver, linked: *const Linked) Places {
        const tables = &linked.tables;
        const places: Places = .{
            .cue_areas = carver.take(u32, tables.cues.len),
            .option_areas = carver.take(u32, tables.options.len),
        };
        if (carver.counting) return places;
        @memset(places.cue_areas, none);
        @memset(places.option_areas, none);
        for (tables.areas, 0..) |area, record| {
            for (area.cues.start..area.cues.start + area.cues.count) |cue| {
                places.cue_areas[cue] = @intCast(record);
            }
        }
        for (tables.cues, places.cue_areas) |cue, area| {
            if (area == none) continue;
            places.offer_to(linked, cue.offers, area);
            places.asks_to(linked, cue.rows, area);
        }
        // Each pass reaches the options of one more level of asks.
        for (0..limits.waiting_asks_max) |_| {
            for (tables.options, places.option_areas) |option, area| {
                if (area == none) continue;
                places.asks_to(linked, option.rows, area);
            }
        }
        return places;
    }

    /// Each option among `offers` stands in `area`.
    fn offer_to(places: *const Places, linked: *const Linked, offers: Range, area: u32) void {
        assert(area != none);
        for (linked.tables.offers[offers.start..][0..offers.count]) |offer| {
            if (offer.kind_of() != .option) continue;
            places.option_areas[offer.index] = area;
        }
    }

    /// Each option of the asks in the code `rows` stands in `area`.
    fn asks_to(places: *const Places, linked: *const Linked, rows: CodeRange, area: u32) void {
        const tables = &linked.tables;
        const opcodes = tables.code_opcodes[rows.start..][0..rows.count];
        const operands = tables.code_operands[rows.start..][0..rows.count];
        for (opcodes, operands) |byte, operand| {
            if (byte != @backingInt(Opcode.ask)) continue;
            places.offer_to(linked, tables.asks[operand].offers, area);
        }
    }
};

/// The names a declaration's path is made of: its folders' from the root's down, then its
/// scopes', then its own.
pub const Path = struct {
    names: [path_names_max]StringId = undefined,
    count: u32 = 0,

    /// Folders as deep as they go, then an area, a cue and an option, or a character and its
    /// side cue's option.
    pub const path_names_max = limits.folder_depth_max + 4;
    /// The bytes of a path's text: its names, each at most a line token long, and the dots.
    pub const bytes_max = path_names_max * (limits.line_token_bytes_max + 1);

    pub fn of(tree: *const Tree, declaration: u32) Path {
        var path: Path = .{};
        var scopes: [4]u32 = undefined;
        var scopes_count: u32 = 0;
        var scope = declaration;
        while (scope != none) : (scope = tree.declarations[scope].scope) {
            assert(scopes_count < scopes.len);
            scopes[scopes_count] = scope;
            scopes_count += 1;
        }
        var folders: [limits.folder_depth_max + 1]u32 = undefined;
        var folders_count: u32 = 0;
        var folder = tree.declarations[declaration].folder;
        while (tree.folders[folder].parent != none) : (folder = tree.folders[folder].parent) {
            assert(folders_count < folders.len);
            folders[folders_count] = folder;
            folders_count += 1;
        }
        for (0..folders_count) |back| {
            const name = tree.folders[folders[folders_count - 1 - back]].name;
            path.names[path.count] = name;
            path.count += 1;
        }
        for (0..scopes_count) |back| {
            const name = tree.declarations[scopes[scopes_count - 1 - back]].name;
            path.names[path.count] = name;
            path.count += 1;
        }
        assert(path.count >= 1 and path.count <= path_names_max);
        return path;
    }

    /// The path as text, names joined by `.`: `market.square.quarrel`.
    pub fn write(path: *const Path, tree: *const Tree, writer: *std.Io.Writer) !void {
        assert(path.count >= 1);
        for (path.names[0..path.count], 0..) |name, index| {
            if (index > 0) try writer.writeAll(".");
            try writer.writeAll(tree.strings.get(name));
        }
    }
};
