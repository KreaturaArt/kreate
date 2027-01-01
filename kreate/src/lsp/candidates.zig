//! The names that may stand at a place of a script (completions.zig), from the last story that
//! linked: those seen from the place (spec §3.4), or in what the path before it names. Only
//! what fits there is one (§3.3), and what holds something that does, as a folder does.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const lsp = @import("lsp");
const candidates_in_data = @import("candidates_in_data.zig");
const Story = @import("names.zig").Story;

const expected_module = compiler.expected;
const story_resolve = compiler.story_resolve;
const story_tree = compiler.story_tree;
const Allocator = std.mem.Allocator;
const Expected = expected_module.Expected;
const Kind = lsp.types.completion.Item.Kind;
const Names = expected_module.Names;
const Target = story_tree.Target;
const Tokenizer = compiler.tokenizer.Tokenizer;

const none = story_tree.none;

/// What a candidate means, for its documentation, which is asked for later.
pub const Meaning = union(enum) {
    none,
    declaration: u32,
    folder: u32,
    data_file: u32,
    /// A field or an entry of data, as `story_paths.Cursor` has it.
    value: struct { data_file: u32, type: u32, node: u32, member: u32 },
    /// A field or a case of the schema `file`, in the listing.
    member: struct { file: u32, index: u32 },
};

pub const Candidate = struct {
    /// As a script writes it.
    label: []const u8,
    /// What a script gets, where that isn't the label: a snippet's lines.
    text: ?[]const u8 = null,
    kind: Kind,
    detail: ?[]const u8 = null,
    /// Those with a lower one come first.
    rank: Rank,
    meaning: Meaning = .none,
    /// What it means, where no story says it.
    documentation: ?lsp.types.MarkupContent = null,
};

/// How near a candidate is.
pub const Rank = enum(u8) {
    /// A keyword of a line, where nothing but a row's names may stand beside it.
    line_word,
    /// In what the path names, or in the block around the place.
    inside,
    /// In the folders around it, from the inside out.
    folder,
    outer_folder,
    word,
    builtin,
    item,
    /// A field that a document may leave out.
    optional,
    snippet,
};

pub const Candidates = struct {
    story: *const Story,
    names: Names,
    /// For a path of the host's (§3.6.8), the only kind that it may end at. It is written as it
    /// is named, in a string.
    host_kind: ?compiler.unit.DeclarationKind = null,
    list: std.ArrayList(Candidate) = .empty,

    pub fn add(candidates: *Candidates, candidate: Candidate) Allocator.Error!void {
        assert(candidate.label.len > 0);
        try candidates.list.append(candidates.story.arena, candidate);
    }

    /// Adds what may stand where no path goes before it, in the script `file`, in the
    /// declaration named `scope_name` there.
    pub fn add_visible(
        candidates: *Candidates,
        file: u32,
        scope_name: ?[]const u8,
    ) Allocator.Error!void {
        const tree = &candidates.story.linking.tree;
        const scope = candidates.find_scope(file, scope_name);
        for (tree.declarations, 0..) |declaration, position| {
            const index: u32 = @intCast(position);
            const rank: Rank = if (declaration.scope != none) inside: {
                if (declaration.scope != scope) continue;
                break :inside .inside;
            } else candidates.rank_of(file, declaration.folder) orelse continue;
            try candidates.add_target(.{ .kind = .declaration, .index = index }, rank);
        }
        for (tree.folders[1..], 1..) |folder, position| {
            const rank = candidates.rank_of(file, folder.parent) orelse continue;
            try candidates.add_target(.{ .kind = .folder, .index = @intCast(position) }, rank);
        }
        for (tree.data_files, 0..) |data_file, position| {
            const rank = candidates.rank_of(file, data_file.folder) orelse continue;
            try candidates.add_target(.{ .kind = .data_file, .index = @intCast(position) }, rank);
        }
    }

    /// The declaration of the script `file` that is named `scope_name` and has names in it.
    fn find_scope(candidates: *const Candidates, file: u32, scope_name: ?[]const u8) u32 {
        const tree = &candidates.story.linking.tree;
        const id = tree.find_string(scope_name orelse return none) orelse return none;
        for (tree.declarations, 0..) |declaration, index| {
            if (declaration.file != file or declaration.name != id) continue;
            switch (declaration.kind) {
                .area, .character, .function, .routine => return @intCast(index),
                else => {},
            }
        }
        return none;
    }

    /// The rank of `folder`'s names in the script `file`, or null where they aren't seen.
    fn rank_of(candidates: *const Candidates, file: u32, folder: u32) ?Rank {
        const tree = &candidates.story.linking.tree;
        const own = tree.file_folders[file];
        if (own == folder) return .folder;
        return if (candidates.is_within(own, folder)) .outer_folder else null;
    }

    fn is_within(candidates: *const Candidates, folder: u32, outer: u32) bool {
        const folders = candidates.story.linking.tree.folders;
        var current = folder;
        for (0..folders.len) |_| {
            if (current == outer) return true;
            current = folders[current].parent;
            if (current == none) return false;
        }
        unreachable;
    }

    /// What `path` names, seen from the script `file` and the declaration named `scope_name` in
    /// it, or null if it goes on into data or names nothing.
    pub fn target_of(
        candidates: *const Candidates,
        file: u32,
        scope_name: ?[]const u8,
        path: []const u8,
    ) ?Target {
        const tree = &candidates.story.linking.tree;
        var steps: Steps = .init(path);
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        const first = tree.find_string(steps.next(&buffer) orelse return null) orelse return null;
        const scope = candidates.find_scope(file, scope_name);
        const folder = tree.file_folders[file];
        var target = story_resolve.find_visible(tree, folder, scope, first) orelse return null;
        for (0..path.len) |_| {
            const name = steps.next(&buffer) orelse return target;
            const namespace = story_resolve.namespace_inside(tree, target) orelse return null;
            const id = tree.find_string(name) orelse return null;
            target = tree.find(namespace, id) orelse return null;
        }
        unreachable;
    }

    /// Adds what may stand after `path`, seen from the script `file` and the declaration named
    /// `scope_name` in it. The names a `go` sets are those after its own path.
    pub fn add_inside(
        candidates: *Candidates,
        file: u32,
        scope_name: ?[]const u8,
        path: []const u8,
    ) Allocator.Error!void {
        assert(path.len > 0 and path[0] != '.');
        const story = candidates.story;
        const tree = &story.linking.tree;
        var steps: Steps = .init(path);
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        const first = tree.find_string(steps.next(&buffer) orelse return) orelse return;
        const scope = candidates.find_scope(file, scope_name);
        const folder = tree.file_folders[file];
        var target = story_resolve.find_visible(tree, folder, scope, first) orelse return;
        for (0..path.len) |_| {
            if (story_resolve.holds_value(tree, target)) break;
            const name = steps.next(&buffer) orelse return candidates.add_names_in(target);
            const namespace = story_resolve.namespace_inside(tree, target) orelse return;
            target = tree.find(namespace, tree.find_string(name) orelse return) orelse return;
        }
        try candidates_in_data.add_fields(candidates, target, &steps, &buffer);
    }

    /// Adds what may stand after `path`, seen from the story's root, or at its start.
    pub fn add_from_root(candidates: *Candidates, path: []const u8) Allocator.Error!void {
        assert(candidates.host_kind != null);
        const tree = &candidates.story.linking.tree;
        const root: Target = .{ .kind = .folder, .index = 0 };
        const outer = if (path.len == 0)
            root
        else
            story_resolve.find_path(tree, path) orelse return;
        try candidates.add_names_in(outer);
    }

    fn add_names_in(candidates: *Candidates, outer: Target) Allocator.Error!void {
        const tree = &candidates.story.linking.tree;
        const is_folder = outer.kind == .folder;
        const is_area = !is_folder and tree.declarations[outer.index].kind == .area;
        // A `go` sets what the area it goes to has.
        if (candidates.names == .setting and !is_area) return;
        for (tree.declarations, 0..) |declaration, index| {
            const is_in = if (is_folder)
                declaration.scope == none and declaration.folder == outer.index
            else
                declaration.scope == outer.index;
            if (!is_in) continue;
            try candidates.add_target(.{ .kind = .declaration, .index = @intCast(index) }, .inside);
        }
        if (!is_folder) return;
        for (tree.folders, 0..) |folder, index| {
            if (folder.parent != outer.index) continue;
            try candidates.add_target(.{ .kind = .folder, .index = @intCast(index) }, .inside);
        }
        for (tree.data_files, 0..) |data_file, index| {
            if (data_file.folder != outer.index) continue;
            try candidates.add_target(.{ .kind = .data_file, .index = @intCast(index) }, .inside);
        }
    }

    /// Adds `target` if it may stand there, or something in it may.
    fn add_target(candidates: *Candidates, target: Target, rank: Rank) Allocator.Error!void {
        if (!candidates.fits(target) and !candidates.leads_on(target)) return;
        const story = candidates.story;
        const tree = &story.linking.tree;
        const name = switch (target.kind) {
            .declaration => tree.declarations[target.index].name,
            .folder => tree.folders[target.index].name,
            .data_file => tree.data_files[target.index].name,
        };
        const written = tree.strings.get(name);
        const is_quoted = candidates.host_kind != null;
        try candidates.add(.{
            .label = if (is_quoted) written else try write_name(story.arena, written),
            .kind = kind_of(tree, target),
            .detail = story_resolve.noun_of(tree, target),
            .rank = rank,
            .meaning = switch (target.kind) {
                .declaration => .{ .declaration = target.index },
                .folder => .{ .folder = target.index },
                .data_file => .{ .data_file = target.index },
            },
        });
    }

    /// Whether a path that ends at `target` may stand there (story_forms.zig).
    fn fits(candidates: *const Candidates, target: Target) bool {
        const linking = candidates.story.linking;
        const names = candidates.names;
        if (candidates.host_kind) |kind| {
            if (target.kind != .declaration) return false;
            return linking.tree.declarations[target.index].kind == kind;
        }
        switch (target.kind) {
            .folder => return names == .folder or names == .any,
            .data_file => {
                const is_read = linking.documents.reads[target.index] != null;
                return is_read and (names == .value or names == .any);
            },
            .declaration => {},
        }
        const kind = linking.tree.declarations[target.index].kind;
        switch (kind) {
            // Items have their own namespace, and the others no name.
            .@"enum", .item, .actor, .answer => return false,
            else => {},
        }
        return switch (names) {
            .value => switch (kind) {
                .variable, .parameter, .function, .cue, .option, .area => true,
                else => false,
            },
            .row => kind == .variable or kind == .routine or kind == .character,
            .area => kind == .area,
            .side_cue => kind == .cue and linking.facts[target.index].side,
            .actor => kind == .character or kind == .prop,
            .setting => kind == .variable,
            .history => kind == .area or kind == .cue or kind == .option,
            .any => true,
            .none, .event, .tone, .parameter_type, .folder => false,
        };
    }

    /// Whether something in `target` may stand there, with its path.
    fn leads_on(candidates: *const Candidates, target: Target) bool {
        const tree = &candidates.story.linking.tree;
        const names = candidates.names;
        // A `go` sets variables of its area by their names alone.
        if (names == .setting) return false;
        if (target.kind != .folder and story_resolve.namespace_inside(tree, target) == null) {
            return false;
        }
        for (tree.declarations, 0..) |declaration, index| {
            const is_in = if (target.kind == .folder)
                candidates.is_within(declaration.folder, target.index)
            else
                declaration.scope == target.index;
            const inner: Target = .{ .kind = .declaration, .index = @intCast(index) };
            if (is_in and candidates.fits(inner)) return true;
        }
        if (target.kind != .folder) return false;
        for (tree.data_files, 0..) |data_file, index| {
            if (!candidates.is_within(data_file.folder, target.index)) continue;
            if (candidates.fits(.{ .kind = .data_file, .index = @intCast(index) })) return true;
        }
        return false;
    }

    /// Adds the story's items, and its enums, each with its `.` where `prefix` is one.
    pub fn add_items(
        candidates: *Candidates,
        prefix: []const u8,
        enum_index: ?u32,
    ) Allocator.Error!void {
        assert(prefix.len <= 1);
        const story = candidates.story;
        const tree = &story.linking.tree;
        for (tree.declarations, 0..) |declaration, index| {
            const is_item = declaration.kind == .item;
            if (!is_item and declaration.kind != .@"enum") continue;
            if (enum_index) |outer| if (declaration.scope != outer) continue;
            // A parameter's type is an enum.
            if (is_item and candidates.names == .parameter_type) continue;
            const name = try write_name(story.arena, tree.strings.get(declaration.name));
            const owner = if (is_item)
                tree.strings.get(tree.declarations[declaration.scope].name)
            else
                "enum";
            try candidates.add(.{
                .label = try std.mem.concat(story.arena, u8, &.{ prefix, name }),
                .kind = if (is_item) .EnumMember else .Enum,
                .detail = owner,
                .rank = .item,
                .meaning = .{ .declaration = @intCast(index) },
            });
        }
    }

    /// Adds what may stand after `path`, which starts with an item's or an enum's `.`.
    pub fn add_in_item(candidates: *Candidates, path: []const u8) Allocator.Error!void {
        assert(path.len > 0 and path[0] == '.');
        const tree = &candidates.story.linking.tree;
        var steps: Steps = .init(path);
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        const first = tree.find_string(steps.next(&buffer) orelse return) orelse return;
        var target = tree.find(.items, first) orelse return;
        if (tree.declarations[target.index].kind == .@"enum") {
            const enum_index = target.index;
            const name = steps.next(&buffer) orelse return candidates.add_items("", enum_index);
            const second = tree.find_string(name) orelse return;
            target = tree.find(.items, second) orelse return;
            if (tree.declarations[target.index].scope != enum_index) return;
        }
        try candidates_in_data.add_fields(candidates, target, &steps, &buffer);
    }
};

/// The names of a path, one after the other.
pub const Steps = struct {
    path: []const u8,
    tokens: Tokenizer,

    fn init(path: []const u8) Steps {
        assert(path.len > 0);
        return .{ .path = path, .tokens = .init_at(path, 0) };
    }

    /// The next name, or null after the last one, or at what is none. It may
    /// stand in `buffer`.
    pub fn next(steps: *Steps, buffer: []u8) ?[]const u8 {
        const token = steps.tokens.next();
        if (token.tag != .identifier and token.tag != .dot_name) return null;
        return compiler.unit_declare.name_of(steps.path[token.start..token.end], buffer);
    }
};

/// A name as a script writes it: `fair`, or `@"end"` for a word that means something else.
pub fn write_name(arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
    var tokens: Tokenizer = .init_at(name, 0);
    const token = tokens.next();
    const is_truth = std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "false");
    if (token.tag == .identifier and token.end == name.len and !is_truth) return name;
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    write_quoted(writer, name) catch return error.OutOfMemory;
    return text.written();
}

fn write_quoted(writer: *std.Io.Writer, name: []const u8) std.Io.Writer.Error!void {
    try writer.writeAll("@\"");
    for (name) |byte| {
        if (byte == '"' or byte == '\\') try writer.writeByte('\\');
        try writer.writeByte(byte);
    }
    try writer.writeByte('"');
}

fn kind_of(tree: *const story_tree.Tree, target: Target) Kind {
    return switch (target.kind) {
        .folder => .Module,
        .data_file => .Struct,
        .declaration => switch (tree.declarations[target.index].kind) {
            .variable, .parameter => .Variable,
            .@"enum" => .Enum,
            .item => .EnumMember,
            .function => .Function,
            .routine => .Method,
            .area => .Class,
            .character, .prop, .actor => .Constant,
            .cue, .option, .answer => .Event,
        },
    };
}
