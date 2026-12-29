//! The keys of the story's state (spec §8.1, §8.11.1): each variable, area, cue, option and
//! variation site is saved under a key of its own, its path or one made from its owner's,
//! and a save's entries are sorted by their keys' bytes. Keys never name files, so moving a
//! declaration to another file of its folder, or reordering declarations, changes none.
//!
//! - A variable, an area, a cue or a named option: its path, `market.square.quarrel`. An
//!   area's random stream and its shuffled round go with its entry.
//! - An unnamed option with a title: its cue's path, then `.~` and its title's line ID
//!   (§10.2). A title without one has a stand-in: 16 hex digits of `std.hash.Wyhash`, seed 0,
//!   over the cue's path, a zero byte, and the title as written. A second option of the cue
//!   with the same title adds `, 2`, a third `, 3`, whichever of them have an ID.
//! - A fallback: its cue's path, then `, fallback N`, N its place among the cue's fallbacks.
//! - A variation site: its holder's path, then `, vary N`, N its place among the holder's
//!   sites (the maintainer's decision of 2026-12-28); a story tag's has no holder, and its
//!   key is only `, vary N`.
//!
//! An option's cue is the cue whose menu holds it, or whose rows' `ask`s do, an `ask` in an
//! option's rows belonging to that option's cue (§10.2.4).

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const unit_module = @import("unit.zig");
const memory_carver = @import("memory_carver.zig");
const line_lock = @import("line_lock.zig");
const story_tree = @import("story_tree.zig");

const unit_tables = unit_module.unit_tables;
const Opcode = core.code.Opcode;
const StringId = unit_module.StringId;
const Tables = unit_tables.Tables;
const CodeRange = unit_tables.CodeRange;
const Range = unit_tables.Range;
const Carver = memory_carver.Carver;
const Tree = story_tree.Tree;
const none = story_tree.none;
const no_id = @import("story_line_ids.zig").no_id;

/// What a state entry is of.
pub const Kind = enum(u32) { variable, area, cue, option, site };

/// A piece of the story's state: its kind and its record in that kind's table.
pub const Entry = extern struct {
    kind: u32,
    record: u32,

    pub fn of(kind: Kind, record: u32) Entry {
        return .{ .kind = @backingInt(kind), .record = record };
    }

    pub fn kind_of(entry: Entry) Kind {
        const kind = std.enums.fromInt(Kind, entry.kind);
        assert(kind != null);
        return kind.?;
    }
};

/// The state entries of a story of `tables`: one per variable, area, cue, option and site.
pub fn entries_count(tables: *const Tables) u32 {
    const count = tables.variables.len + tables.areas.len + tables.cues.len +
        tables.options.len + tables.variation_sites.len;
    assert(count <= std.math.maxInt(u32));
    return @intCast(count);
}

/// The bytes of a key, at most: a path, and the longest suffix.
pub const key_bytes_max = Path.bytes_max + 32;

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
    pub fn write(
        path: *const Path,
        tree: *const Tree,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        assert(path.count >= 1);
        for (path.names[0..path.count], 0..) |name, index| {
            if (index > 0) try writer.writeAll(".");
            try writer.writeAll(tree.strings.get(name));
        }
    }
};

/// What a key needs beyond the tables: each option's cue and its place, and each site's.
pub const Owners = struct {
    /// Each option's cue.
    option_cues: []u32,
    /// A fallback's place among its cue's fallbacks, an unnamed titled option's among its
    /// cue's with the same title, from 1; 0 for a named option.
    option_places: []u32,
    /// Each site's place among its holder's sites, from 1.
    site_places: []u32,
    /// Scratch: the fallbacks counted per cue, the sites per holder declaration and those
    /// without one.
    cue_counts: []u32,
    holder_counts: []u32,

    /// The counts an `Owners` is sized by.
    pub const Counts = struct { options: u32, sites: u32, cues: u32, declarations: u32 };

    pub fn counts_of(tables: *const Tables, declarations: u32) Counts {
        return .{
            .options = @intCast(tables.options.len),
            .sites = @intCast(tables.variation_sites.len),
            .cues = @intCast(tables.cues.len),
            .declarations = declarations,
        };
    }

    pub fn carve(carver: *Carver, counts: Counts) Owners {
        const owners: Owners = .{
            .option_cues = carver.take(u32, counts.options),
            .option_places = carver.take(u32, counts.options),
            .site_places = carver.take(u32, counts.sites),
            .cue_counts = carver.take(u32, counts.cues),
            .holder_counts = carver.take(u32, counts.declarations + 1),
        };
        assert(carver.counting or owners.holder_counts.len == counts.declarations + 1);
        return owners;
    }

    /// Works the owners out from `tables`.
    pub fn find(owners: *const Owners, tables: *const Tables) void {
        assert(owners.option_cues.len == tables.options.len);
        assert(owners.site_places.len == tables.variation_sites.len);
        owners.find_cues(tables);
        @memset(owners.cue_counts, 0);
        const cues = owners.option_cues;
        for (tables.options, cues, owners.option_places, 0..) |option, cue, *place, record| {
            assert(cue != none);
            place.* = 0;
            if (!option.declaration.is_none()) continue;
            if (!option.flags.title) {
                owners.cue_counts[cue] += 1;
                place.* = owners.cue_counts[cue];
                continue;
            }
            // Equal titles have equal strings: the options before with this one's cue and
            // title count.
            place.* = 1;
            for (tables.options[0..record], cues[0..record]) |before, before_cue| {
                if (before_cue != cue or !before.declaration.is_none()) continue;
                if (!before.flags.title) continue;
                place.* += @intFromBool(before.title_source == option.title_source);
            }
        }
        @memset(owners.holder_counts, 0);
        const unheld = owners.holder_counts.len - 1;
        for (tables.variation_sites, owners.site_places) |site, *place| {
            const holder = if (site.holder.is_none()) unheld else site.holder.to_int();
            owners.holder_counts[holder] += 1;
            place.* = owners.holder_counts[holder];
        }
    }

    /// Each option's cue: a cue's menu's and its `ask`s', then, one level of asks a pass,
    /// those of the asks in options' rows.
    fn find_cues(owners: *const Owners, tables: *const Tables) void {
        @memset(owners.option_cues, none);
        for (tables.cues, 0..) |cue, record| {
            owners.offer_to(tables, cue.offers, @intCast(record));
            owners.asks_to(tables, cue.rows, @intCast(record));
        }
        for (0..limits.waiting_asks_max) |_| {
            for (tables.options, owners.option_cues) |option, cue| {
                if (cue == none) continue;
                owners.asks_to(tables, option.rows, cue);
            }
        }
    }

    fn offer_to(owners: *const Owners, tables: *const Tables, offers: Range, cue: u32) void {
        for (tables.offers[offers.start..][0..offers.count]) |offer| {
            if (offer.kind_of() != .option) continue;
            owners.option_cues[offer.index] = cue;
        }
    }

    fn asks_to(owners: *const Owners, tables: *const Tables, rows: CodeRange, cue: u32) void {
        const opcodes = tables.code_opcodes[rows.start..][0..rows.count];
        const operands = tables.code_operands[rows.start..][0..rows.count];
        for (opcodes, operands) |byte, operand| {
            if (byte != @backingInt(Opcode.ask)) continue;
            owners.offer_to(tables, tables.asks[operand].offers, cue);
        }
    }
};

/// The stand-in for an unnamed option's title's line ID: Wyhash, seed 0, over its cue's
/// path, a zero byte, and the title as written.
pub fn title_stand_in(cue_path: []const u8, title_source: []const u8) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    hasher.update(cue_path);
    hasher.update(&.{0});
    hasher.update(title_source);
    return hasher.final();
}

/// The number a game may keep for the option at `path` (`Offered.key`, §11.1.1).
pub fn hash_of(path: []const u8) u64 {
    assert(path.len > 0);
    return std.hash.Wyhash.hash(0, path);
}

/// What the keys are written from.
pub const Keys = struct {
    tree: *const Tree,
    tables: *const Tables,
    owners: *const Owners,
    /// Each message's line ID (`Linked.line_ids`), or empty.
    line_ids: []const u32,

    /// Writes `entry`'s key.
    pub fn write_key(
        keys: *const Keys,
        entry: Entry,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        const record = entry.record;
        const tree = keys.tree;
        const tables = keys.tables;
        switch (entry.kind_of()) {
            .variable => try write_path(tree, tables.variables[record].declaration, writer),
            .area => try write_path(tree, tables.areas[record].declaration, writer),
            .cue => try write_path(tree, tables.cues[record].declaration, writer),
            .option => try keys.write_option(record, writer),
            .site => {
                const holder = tables.variation_sites[record].holder;
                if (!holder.is_none()) try write_path(tree, holder, writer);
                try writer.print(", vary {d}", .{keys.owners.site_places[record]});
            },
        }
    }

    fn write_option(
        keys: *const Keys,
        record: u32,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        const option = keys.tables.options[record];
        if (!option.declaration.is_none()) {
            return write_path(keys.tree, option.declaration, writer);
        }
        const cue = keys.tables.cues[keys.owners.option_cues[record]];
        if (!option.flags.title) {
            try write_path(keys.tree, cue.declaration, writer);
            return writer.print(", fallback {d}", .{keys.owners.option_places[record]});
        }
        const id = if (keys.line_ids.len == 0) no_id else keys.line_ids[option.title];
        if (id == no_id) return keys.write_stand_in(record, writer);
        try write_path(keys.tree, cue.declaration, writer);
        try writer.print(title_mark ++ "{s}", .{line_lock.Id.from_number(id).text()});
    }

    /// The key that the unnamed option of record `record`, one with a title, has while its
    /// title has no line ID: a save from then still loads.
    pub fn write_stand_in(
        keys: *const Keys,
        record: u32,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        const option = keys.tables.options[record];
        assert(option.declaration.is_none() and option.flags.title);
        const cue = keys.tables.cues[keys.owners.option_cues[record]];
        const place = keys.owners.option_places[record];
        assert(place >= 1);
        var buffer: [Path.bytes_max]u8 = undefined;
        var path_writer: std.Io.Writer = .fixed(&buffer);
        write_path(keys.tree, cue.declaration, &path_writer) catch unreachable;
        const cue_path = path_writer.buffered();
        const stand_in = title_stand_in(cue_path, keys.tree.strings.get(option.title_source));
        try writer.print("{s}" ++ title_mark ++ "{x:0>16}", .{ cue_path, stand_in });
        if (place > 1) try writer.print(", {d}", .{place});
    }
};

/// What stands between a cue's path and its unnamed option's line ID, or the stand-in for it.
pub const title_mark = ".~";

fn write_path(
    tree: *const Tree,
    declaration: unit_module.DeclarationIndex,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    const path: Path = .of(tree, declaration.to_int());
    return path.write(tree, writer);
}

/// Whether `left`'s key sorts before `right`'s, by their bytes.
fn entry_less(keys: *const Keys, left: Entry, right: Entry) bool {
    var left_buffer: [key_bytes_max]u8 = undefined;
    var right_buffer: [key_bytes_max]u8 = undefined;
    var left_writer: std.Io.Writer = .fixed(&left_buffer);
    var right_writer: std.Io.Writer = .fixed(&right_buffer);
    keys.write_key(left, &left_writer) catch unreachable;
    keys.write_key(right, &right_writer) catch unreachable;
    return std.mem.order(u8, left_writer.buffered(), right_writer.buffered()) == .lt;
}

/// Every state entry of the story, in `entries`, sorted by their keys' bytes.
pub fn sort_entries(keys: *const Keys, entries: []Entry) void {
    const tables = keys.tables;
    assert(entries.len == entries_count(tables));
    var at: u32 = 0;
    const counts = [_]struct { Kind, u32 }{
        .{ .variable, @intCast(tables.variables.len) },
        .{ .area, @intCast(tables.areas.len) },
        .{ .cue, @intCast(tables.cues.len) },
        .{ .option, @intCast(tables.options.len) },
        .{ .site, @intCast(tables.variation_sites.len) },
    };
    for (counts) |count| {
        for (0..count[1]) |record| {
            entries[at] = .of(count[0], @intCast(record));
            at += 1;
        }
    }
    assert(at == entries.len);
    std.mem.sort(Entry, entries, keys, entry_less);
}
